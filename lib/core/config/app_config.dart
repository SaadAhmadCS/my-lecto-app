/// Build-time configuration, injected with `--dart-define-from-file`.
///
/// Nothing here is a secret worth hiding: the Supabase anon key and the
/// PostHog project key are public by design and are protected by row-level
/// security on the server, not by being hard to find in an APK. Anything
/// that must stay secret (the Supabase service role key) never goes near
/// this file or the app.
///
/// A build with no config — which is every `flutter test` and every plain
/// `flutter run` — reports [canSend] false, so the app behaves exactly as it
/// did before any of this existed.
class AppConfig {
  const AppConfig._();

  /// 'dev' or 'public'. Dev builds never send, whatever the config says.
  static const environment = String.fromEnvironment(
    'LECTO_ENV',
    defaultValue: 'dev',
  );

  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static const posthogKey = String.fromEnvironment('POSTHOG_KEY');
  static const posthogHost = String.fromEnvironment(
    'POSTHOG_HOST',
    defaultValue: 'https://eu.i.posthog.com',
  );

  static const sentryDsn = String.fromEnvironment('SENTRY_DSN');

  /// Where the in-app update check looks for the newest version.
  static const updateManifestUrl = String.fromEnvironment(
    'UPDATE_MANIFEST_URL',
  );

  /// Where the privacy policy lives. The consent screen links to it, so a
  /// build that collects anything must have one.
  static const privacyUrl = String.fromEnvironment('PRIVACY_URL');

  static const siteUrl = String.fromEnvironment('SITE_URL');

  static const supportEmail = String.fromEnvironment(
    'SUPPORT_EMAIL',
    defaultValue: 'contactlectosupport@gmail.com',
  );

  static bool get isPublic => environment == 'public';

  /// Whether this build is even capable of sending anything.
  ///
  /// Consent is a separate question, asked of the person; this only says the
  /// build was compiled with somewhere to send to.
  static bool get canSend =>
      isPublic && supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  static bool get hasProductAnalytics => isPublic && posthogKey.isNotEmpty;

  static bool get hasCrashReporting => isPublic && sentryDsn.isNotEmpty;
}
