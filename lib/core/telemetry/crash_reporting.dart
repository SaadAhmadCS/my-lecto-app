import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../config/app_config.dart';
import '../config/app_version.dart';
import 'data_consent.dart';
import 'telemetry.dart';

/// Crash reports, under the same promise as everything else.
///
/// A crash report is a stack trace, not a lecture — but it is still data
/// leaving somebody's phone, so it is behind the same consent as the counts.
/// Sentry is not even started without it.
///
/// Most of the code here is turning things *off*. An untouched Sentry SDK is
/// generous by default: it attaches the device's IP address, follows every
/// `print` as a breadcrumb, and tracks sessions the moment it starts. For an
/// app whose promise is that lectures stay on the phone, the breadcrumbs are
/// the dangerous one — this codebase debugPrints while parsing notes, and a
/// crash ten seconds later would carry those lines with it.
class CrashReporting {
  const CrashReporting._();

  static bool _started = false;

  static bool get isOn => _started;

  /// Start Sentry, if this build has a DSN and the person said yes.
  ///
  /// Turning consent on mid-session does not start it until the next launch,
  /// which is the honest trade for never having the SDK running — and quietly
  /// opening a session — before anybody agreed to it.
  static Future<void> start({required Future<void> Function() runApp}) async {
    if (!AppConfig.hasCrashReporting || !DataConsentStore.cached.usage) {
      await runApp();
      return;
    }

    try {
      // Which build a crash came from. It said 1.0.0 for every build, so a
      // crash fixed months ago looked exactly like a new one.
      await AppVersion.load();
      await SentryFlutter.init((options) {
        options.dsn = AppConfig.sentryDsn;
        // Silent in the field, talkative while developing — otherwise the
        // only way to know whether a report actually left the phone is to go
        // and look at the dashboard and guess.
        options.debug = kDebugMode;
        options.environment = AppConfig.environment;
        options.release = AppVersion.release;

        // Never attach the IP address, the device name or anything else
        // Sentry considers "default" personal information.
        options.sendDefaultPii = false;

        // A session ping on every launch is a heartbeat saying who is using
        // the app. The counts already answer that, with consent, in one place.
        options.enableAutoSessionTracking = false;

        // No performance tracing: it is a quota cost for a question nobody
        // is asking of a local-first app.
        options.tracesSampleRate = 0;

        // The important one. Anything the app prints could be a fragment of
        // somebody's notes, and print breadcrumbs would ship the last hundred
        // of them attached to a crash.
        options.enablePrintBreadcrumbs = false;

        // beforeBreadcrumb only sees Dart breadcrumbs. The native Android
        // SDK adds its own behind it, and on inspection those were carrying
        // battery level, network type, signal strength and bandwidth — device
        // telemetry nobody was told about and none of it worth having.
        options.enableAutoNativeBreadcrumbs = false;

        // Widget labels on these screens are lecture titles.
        options.enableUserInteractionBreadcrumbs = false;
        options.enableUserInteractionTracing = false;

        // A screenshot of a notes screen is the lecture. Both default to
        // false; set explicitly so that turning one on is a decision somebody
        // makes on purpose rather than a default that moved.
        options.attachScreenshot = false;

        options.enableAutoPerformanceTracing = false;

        options.beforeBreadcrumb = _scrubBreadcrumb;
        options.beforeSend = _scrubEvent;
      });
      // Sentry mints its own installation id and sends it as user.id, which
      // would be a second identifier for someone the privacy page tells about
      // exactly one. Clearing it does not work — the native SDK puts it back
      // on every event — so it is replaced with the id the app already has
      // and already discloses. One identifier, and a crash can be lined up
      // with what that phone was doing.
      final installId = await Telemetry.i.installId();
      if (installId != null) {
        await Sentry.configureScope(
          (scope) => scope.setUser(SentryUser(id: installId)),
        );
      }

      _started = true;
    } catch (e) {
      debugPrint('CrashReporting: could not start ($e)');
    }

    await runApp();
  }

  /// Report an error caught by [AppErrorHandler].
  static void capture(Object error, StackTrace? stack, {String? context}) {
    if (!_started) return;
    try {
      Sentry.captureException(
        error,
        stackTrace: stack,
        withScope: (scope) {
          if (context != null) scope.setTag('where', context);
        },
      );
    } catch (e) {
      debugPrint('CrashReporting: could not report ($e)');
    }
  }

  /// A last check before anything is sent.
  ///
  /// Consent can be withdrawn while the app is running, and without this
  /// Sentry would keep reporting for the rest of the session.
  ///
  /// It cannot scrub fields as well as it would like to: SentryEvent's fields
  /// are final and its copyWith keeps the old value when passed null, so
  /// there is no way to blank one from here. What keeps the IP address and
  /// the user off an event is [SentryOptions.sendDefaultPii] being false, set
  /// in [start]; this is the consent gate, not a second scrubber.
  ///
  /// One residual risk worth naming: an exception's own message is sent as
  /// written. A platform error is harmless, but an error thrown mid-parse
  /// could in principle quote what it was parsing. Nothing in this codebase
  /// does that today, and anything added later that might should be caught
  /// and re-thrown with a code instead.
  static SentryEvent? _scrubEvent(SentryEvent event, Hint hint) {
    if (!DataConsentStore.cached.usage) return null;

    // A note on what is NOT stripped here. The native SDK stamps a stable
    // device.id into the device context. It arrives in the part of the model
    // Dart does not type, and there is no supported way to remove it:
    // copyWith cannot touch it, and swapping the context for a plain map was
    // tried and made the SDK drop the event on the floor — silently, which is
    // far worse than the identifier.
    //
    // So it stays, and the privacy page says so. It is a random per-install
    // id that Sentry generates in the app's own sandbox, not a hardware one
    // (sendDefaultPii is false), and user.id is set to the app's own id so
    // the two systems line up instead of inventing a third.
    return event;
  }

  /// Breadcrumbs are kept only where they cannot carry content.
  ///
  /// A navigation crumb says which screen; that is useful and safe. An HTTP
  /// crumb carries URLs, and a user-interaction crumb carries widget labels —
  /// which on this app's screens are lecture titles.
  static Breadcrumb? _scrubBreadcrumb(Breadcrumb? crumb, Hint hint) {
    if (crumb == null) return null;
    if (crumb.category != 'navigation') return null;

    // Even a navigation crumb carries the route, and a route carries a
    // recording id. Keep the fact that a screen changed, not which one.
    return Breadcrumb(
      category: 'navigation',
      level: crumb.level,
      timestamp: crumb.timestamp,
      type: crumb.type,
    );
  }
}
