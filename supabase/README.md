# The server side

Lecto works entirely on one phone until somebody joins a class. These are the
scripts behind that one feature, plus the anonymous telemetry.

Run them in the SQL editor, in this order. Each is written to be safe to run
twice.

## The class

| # | Script | What it does |
|---|--------|--------------|
| 1 | `class_system.sql` | The tables: profiles, admins, CR requests, classes, subjects, the weekly timetable, enrolments, shared lectures, announcements, push tokens. **Drops the old `sections`/`members` tables** and everything in them. |
| 2 | `class_rules.sql` | Row-level security. A student sees their own subjects and nothing else; a CR runs their own class; the admin sees everything; nobody can enumerate the app. |
| 3 | `class_api.sql` | The seven calls the app makes, each re-checking who is asking. The app is never trusted, only listened to. |
| 4 | `admin_api.sql` | `admin_overview()` and `decide_cr()`, both refused to anybody not in `admins`. |
| 5 | `class_feed.sql` | `my_feed()` — everything published to my subjects since I last looked — and the push trigger for an urgent announcement. |
| 6 | `fix_profile_links.sql` | Foreign keys from enrolments and CRs to profiles, so a name can be read alongside them, and the profile policy a CR needs. |

Then make yourself the admin. The admin panel is a web page, so it signs in
with a real email rather than the app's anonymous identity:

1. Dashboard → **Authentication** → **Users** → **Add user**, with your email.
2. Copy that user's UID.
3. ```sql
   insert into public.admins (user_id, note)
   values ('<the-uid>', 'your name')
   on conflict (user_id) do nothing;
   ```

## Push

`push_config.sql` points the database at the Edge Function. It is the only
script that carries a secret, so **it ships as a template with the real values
taken out** — fill them in and run it, but do not commit it filled in.

```
supabase secrets set LECTO_PUSH_SECRET='<a long random string>'
supabase secrets set FIREBASE_SERVICE_ACCOUNT="$(cat service-account.json)"
supabase functions deploy notify-class --no-verify-jwt
```

The function (`functions/notify-class/index.ts`) sends only to students
approved for the subject the announcement was posted to. A student taking four
courses with one section and two with another is never told about a course
they do not take.

## Telemetry

`schema.sql` then `ingest_function.sql`. Separate from the class in every
sense: counts and screen names only, nothing a person wrote, and gated behind
consent in the app.

## Housekeeping

`clear_test_data.sql` empties a class of everything a test put in it while
leaving the class, its CR and its join code alone.
