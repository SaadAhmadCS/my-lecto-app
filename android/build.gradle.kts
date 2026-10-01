allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// sentry_flutter 8.x pins Kotlin languageVersion to "1.6", which Kotlin 2.x
// refuses outright ("Language version 1.6 is no longer supported"). The
// alternative is sentry_flutter 9.x, which pulls in the `jni` package and
// aborts this app on launch in a release build. Overriding the setting here
// is what makes a working Sentry possible at all.
subprojects {
    // 8.x also compiles against an older SDK than newer plugins demand, so the
    // whole set is pulled up to one version rather than left to argue.
    afterEvaluate {
        extensions.findByType<com.android.build.gradle.BaseExtension>()?.apply {
            compileSdkVersion(36)
        }
    }

    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
        compilerOptions {
            languageVersion.set(org.jetbrains.kotlin.gradle.dsl.KotlinVersion.KOTLIN_2_0)
            apiVersion.set(org.jetbrains.kotlin.gradle.dsl.KotlinVersion.KOTLIN_2_0)
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
