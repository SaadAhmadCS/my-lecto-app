// Sends a push to everyone enrolled in a subject.
//
// Called by the `class_posts_notify` trigger in class_feed.sql, only for a
// post the CR marked urgent.
//
// Deploy:
//   supabase functions deploy notify-class --no-verify-jwt
//   supabase secrets set LECTO_PUSH_SECRET=<a long random string>
//   supabase secrets set FIREBASE_SERVICE_ACCOUNT="$(cat service-account.json)"
//
// Then point the database at it (SQL editor):
//   alter database postgres set app.push_function_url =
//     'https://<project>.supabase.co/functions/v1/notify-class';
//   alter database postgres set app.push_secret = '<the same random string>';

import { createClient } from 'jsr:@supabase/supabase-js@2'

// FCM's HTTP v1 API wants an OAuth token, which means signing a JWT with the
// service account key. Short-lived, so it is minted per invocation rather
// than cached — a class sends a handful of these a week.
async function accessToken(sa: Record<string, string>): Promise<string> {
  const now = Math.floor(Date.now() / 1000)
  const claim = {
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  }
  const b64 = (o: unknown) =>
    btoa(JSON.stringify(o)).replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_')
  const unsigned = `${b64({ alg: 'RS256', typ: 'JWT' })}.${b64(claim)}`

  const pem = sa.private_key.replace(/\n/g, '\n')
    .replace(/-----[A-Z ]+-----/g, '').replace(/\s/g, '')
  const key = await crypto.subtle.importKey(
    'pkcs8',
    Uint8Array.from(atob(pem), (c) => c.charCodeAt(0)),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  )
  const sig = new Uint8Array(
    await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(unsigned)),
  )
  const jwt = `${unsigned}.${btoa(String.fromCharCode(...sig))
    .replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_')}`

  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: jwt,
    }),
  })
  const json = await res.json()
  if (!json.access_token) throw new Error(`no access token: ${JSON.stringify(json)}`)
  return json.access_token
}

Deno.serve(async (req) => {
  // The trigger is the only thing meant to call this, and it is reachable
  // without a JWT, so it carries a shared secret instead.
  if (req.headers.get('x-lecto-secret') !== Deno.env.get('LECTO_PUSH_SECRET')) {
    return new Response('no', { status: 401 })
  }

  const { subject_id, title, body } = await req.json()
  if (!subject_id || !title) return new Response('bad request', { status: 400 })

  const sa = JSON.parse(Deno.env.get('FIREBASE_SERVICE_ACCOUNT')!)
  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    // The service role key stays here, on the server, and never in the app.
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  )

  // Everybody approved for this subject, and nobody else. A student taking
  // four courses with one section and two with another should never be told
  // about a course they do not take.
  const { data: enrolled } = await supabase
    .from('enrollments')
    .select('user_id')
    .eq('subject_id', subject_id)
    .eq('status', 'approved')

  const ids: string[] = (enrolled ?? []).map((r: { user_id: string }) => r.user_id)
  if (ids.length === 0) return Response.json({ sent: 0 })

  const { data: rows } = await supabase
    .from('device_tokens')
    .select('token')
    .in('user_id', ids)

  const tokens: string[] = (rows ?? []).map((r: { token: string }) => r.token)
  if (tokens.length === 0) return Response.json({ sent: 0 })

  const oauth = await accessToken(sa)
  const dead: string[] = []
  let sent = 0

  /** Send to one phone. Returns its token if the token is dead. */
  async function send(token: string): Promise<string | null> {
    const res = await fetch(
      `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
      {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${oauth}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          message: {
            token,
            notification: { title, body: body ?? '' },
            data: { kind: 'class' },
            android: {
              priority: 'high',
              notification: { channel_id: 'lecto_class' },
            },
          },
        }),
      },
    )
    if (res.ok) { sent++; return null }
    // 404 or 403 means the app was uninstalled or the token was reissued.
    // Left alone these accumulate and every send gets slower forever.
    if (res.status === 404 || res.status === 403) return token
    return null
  }

  // Ten at a time rather than one after another. A class of fifty sent in
  // sequence is fifty round trips to Google end to end — fifteen seconds for
  // a message whose whole point is that it arrives now, and long enough that
  // a bigger class would start running into the function's own time limit.
  // Ten keeps it a couple of seconds without opening fifty sockets at once.
  const BATCH = 10
  for (let i = 0; i < tokens.length; i += BATCH) {
    const results = await Promise.all(tokens.slice(i, i + BATCH).map(send))
    for (const token of results) if (token) dead.push(token)
  }

  if (dead.length > 0) {
    await supabase.from('device_tokens').delete().in('token', dead)
  }
  return Response.json({ sent, pruned: dead.length })
})
