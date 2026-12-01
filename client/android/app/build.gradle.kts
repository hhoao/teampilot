plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.hhoa.teampilot"
    // flutter_local_notifications 23 and permission_handler_android 14 pin
    // compileSdk 37 themselves, and AGP rejects an app that compiles below a
    // dependency's API level. Flutter 3.50 still defaults to 36, so raise it
    // here until the SDK default catches up.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.hhoa.teampilot"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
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

val applyPlanHelperSource =
    rootProject.file("../packages/teampilot-agent-runtime/bin/apply_plan_helper.dart")
val applyPlanHelperResDir =
    layout.buildDirectory.dir("generated/applyPlanHelper").get().asFile
val dartExecutable =
    System.getenv("DART_SDK")?.let { file("$it/bin/dart") } ?: "dart"
val applyPlanHelperTasks =
    listOf("x64" to "x64", "arm64" to "arm64", "arm" to "arm").map { (name, target) ->
        tasks.register<Exec>("buildApplyPlanHelperLinux${name.uppercase()}") {
            val output = applyPlanHelperResDir.resolve("raw/apply_plan_helper_linux_$name.bin")
            inputs.file(applyPlanHelperSource)
            inputs.files(
                fileTree(rootProject.file("../packages/teampilot-agent-runtime")) {
                    include("bin/**", "lib/**", "pubspec.yaml", "pubspec.lock")
                },
                fileTree(rootProject.file("../packages/teampilot-agent-contracts")) {
                    include("lib/**", "pubspec.yaml", "pubspec.lock")
                },
                fileTree(rootProject.file("../packages/teampilot-agent-kernel")) {
                    include("lib/**", "pubspec.yaml", "pubspec.lock")
                },
                fileTree(rootProject.file("../packages/teampilot-common")) {
                    include("lib/**", "pubspec.yaml", "pubspec.lock")
                },
            )
            outputs.file(output)
            workingDir = rootProject.projectDir.parentFile
            commandLine(
                dartExecutable,
                "compile",
                "exe",
                applyPlanHelperSource.absolutePath,
                "--target-os=linux",
                "--target-arch=$target",
                "-o",
                output.absolutePath,
            )
            doFirst {
                output.parentFile.mkdirs()
            }
        }
    }

android.sourceSets.getByName("main").res.srcDir(applyPlanHelperResDir)
tasks.named("preBuild") {
    dependsOn(applyPlanHelperTasks)
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
