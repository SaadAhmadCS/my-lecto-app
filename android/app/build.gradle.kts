import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// Release signing details, kept out of the repo. Without this file the build
// still works and falls back to debug signing, so a fresh clone compiles.
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val hasReleaseKeystore = keystoreProperties.containsKey("storeFile")

android {
    namespace = "com.lecto.lecto"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Required by flutter_local_notifications
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Distinct from the original app so both can sit on one phone.
        applicationId = "com.lecto.mylecto"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Two builds of one app, not two apps. The application id is deliberately
    // the same for both: a `.dev` suffix would install a second, empty Lecto
    // beside the one holding a term of real lectures, and look exactly like
    // data loss to the person holding the phone.
    //
    // What actually differs is what the build is allowed to do. `dev` has no
    // INTERNET permission at all — the claim on the settings screen stays
    // literally true for it — while `public` merges the permission in from
    // src/public/AndroidManifest.xml. That makes the promise checkable with
    // `aapt dump permissions` rather than a matter of trust.
    flavorDimensions += "distribution"
    productFlavors {
        create("dev") {
            dimension = "distribution"
        }
        create("public") {
            dimension = "distribution"
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // R8 renames and strips what it believes is unreachable, and
            // anything reached only from native code looks unreachable to it.
            // See proguard-rules.pro: without this the release build aborted
            // on launch while debug was fine.
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )

            // A real key means the APK can be handed to someone else and
            // updated later; debug keys change per machine, which would make
            // every update refuse to install over the last one.
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
        debug {
            // Same key as release, so `flutter run` installs over the real
            // app instead of forcing an uninstall that wipes the student's
            // lectures and timetable.
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

// x86_64 native libraries are for emulators; no phone anyone owns runs one.
// Flutter's Gradle plugin sets abiFilters itself from --target-platform and
// overrides a flavor-level filter, and it only drops its own engine anyway —
// the plugins still ship theirs, which was 11 MB of an APK people download on
// mobile data. Stripping at packaging time is the one place that holds.
//
// Only the public build is stripped, so a dev build still runs on an emulator.
// Pass -PlectoEmulator=true to keep the emulator architecture in, for testing
// a whole class on one laptop. Release builds leave it out and are half the
// size for it.
val forEmulator = providers.gradleProperty("lectoEmulator").orNull == "true"

androidComponents {
    onVariants(selector().withFlavor("distribution" to "public")) { variant ->
        if (!forEmulator) variant.packaging.jniLibs.excludes.add("**/x86_64/**")
        // 32-bit too. Every Android phone sold since 2019 is 64-bit — Google
        // has required it that long — so this costs the class nothing and
        // halves what each of them has to download on mobile data.
        //
        // A genuinely old 32-bit phone will say "App not installed"; the
        // install page says so and gives an address to ask at.
        if (!forEmulator) variant.packaging.jniLibs.excludes.add("**/armeabi-v7a/**")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
