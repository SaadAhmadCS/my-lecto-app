# Release builds run R8. Native code looks methods up by name at runtime, and
# a renamed or removed one is not a build error — it is a JNI abort on launch,
# on somebody else's phone, with no stack trace worth reading.
#
# This file exists because exactly that happened: adding Sentry made the
# release build die at startup with
#   JNI DETECTED ERROR IN APPLICATION: mid == null   (in CallStaticLongMethodA)
# while the debug build, which is not minified, was perfectly fine.

# Sentry: the Java SDK, the NDK bridge and everything sentry-native resolves
# by name across the JNI boundary.
-keep class io.sentry.** { *; }
-keep interface io.sentry.** { *; }
-dontwarn io.sentry.**

# Kept for the same reason: these are reached from native code, not from Java.
-keepclasseswithmembers class * {
    native <methods>;
}

# Flutter plugins are registered reflectively by name.
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.embedding.** { *; }

# The notification listener is instantiated by Android from the manifest.
-keep class com.lecto.lecto.** { *; }

# Flutter's embedding references Play Core for deferred components. This app
# does not use them and does not ship the library, so R8 sees dangling
# references. Setting proguardFiles above replaced Flutter's own defaults,
# which is where these suppressions used to come from.
-dontwarn com.google.android.play.core.**
-keep class io.flutter.app.FlutterPlayStoreSplitApplication { *; }
