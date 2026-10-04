// The only way to the APK.
//
// The file no longer sits on the website where anybody can take it. It lives
// in a private Supabase Storage bucket, and this is the one thing that can
// open the door: give it a token the download form issued, and it signs a
// link that works for a couple of minutes. Give it anything else and it says
// no without explaining itself.
//
// Deploy:
//   supabase functions deploy download --no-verify-jwt
//
// --no-verify-jwt is deliberate and safe here. The person asking has not got
// the app yet and has nothing to sign in with; the token is the credential,
// and it is checked below against a row this function alone can read.
//
// What it cannot do: stop a student downloading the APK and sending the file
// to forty people. Nothing can. It stops the file being taken anonymously,
// which is a different and smaller promise, and the only one worth making.

import { createClient } from 'jsr:@supabase/supabase-js@2'

const BUCKET = 'releases'
const OBJECT = 'lecto.apk'
const SIGNED_FOR = 120          // seconds; long enough to start a download

const no = (status: number, why: string) =>
  new Response(JSON.stringify({ ok: false, why }), {
    status,
    headers: { 'Content-Type': 'application/json', ...cors },
  })

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: cors })

  const url = new URL(request.url)
  // A link in a browser's address bar, or a fetch from the form. Both work,
  // because a student who gets this far should not meet a blank page.
  const token = url.searchParams.get('t')
    ?? (request.method === 'POST'
      ? await request.json().then((b) => b?.token).catch(() => null)
      : null)

  if (!token || typeof token !== 'string') return no(400, 'no token')

  const admin = createClient(
    Deno.env.get('SUPABASE_URL')!,
    // The service role, which never leaves this function. It is what lets the
    // token be checked and the bucket stay private.
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
    { auth: { persistSession: false } },
  )

  const { data: claim, error: claimError } = await admin.rpc('claim_download', {
    p_token: token,
  })
  if (claimError) {
    console.error('claim_download failed', claimError.message)
    return no(500, 'could not check that')
  }
  if (!claim?.ok) return no(403, 'that link is not valid any more')

  const { data: signed, error: signError } = await admin
    .storage.from(BUCKET).createSignedUrl(OBJECT, SIGNED_FOR, {
      download: 'lecto.apk',
    })
  if (signError || !signed?.signedUrl) {
    console.error('signing failed', signError?.message)
    return no(500, 'the file could not be fetched')
  }

  // A browser following a link wants to be sent to the file. A script asking
  // for the url wants the url. The form uses the second so it can show its
  // own progress rather than a page that vanishes.
  if (url.searchParams.get('as') === 'json') {
    return new Response(JSON.stringify({ ok: true, url: signed.signedUrl }), {
      headers: { 'Content-Type': 'application/json', ...cors },
    })
  }
  return new Response(null, {
    status: 302,
    headers: { Location: signed.signedUrl, 'Cache-Control': 'no-store', ...cors },
  })
})
