plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val supportedAbis = setOf("arm64-v8a", "armeabi-v7a")
val targetAbi = System.getenv("LUMA_ABI") ?: "arm64-v8a"
require(targetAbi in supportedAbis)
android {
    packaging {
        jniLibs {
            useLegacyPackaging = true
            excludes += (supportedAbis - targetAbi + setOf("x86", "x86_64")).map { "lib/$it/**" }
        }
    }
    namespace = "dev.luma.luma_agent"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"
    externalNativeBuild { cmake { path = file("../../vendor/aimux/native/CMakeLists.txt") } }
    sourceSets.getByName("main").jniLibs.srcDir("../../vendor/aimux/android/src/main/jniLibs")

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {

        applicationId = "dev.luma.luma_agent"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        ndk { abiFilters.add(targetAbi) }
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    val keyDir = file("../../.signing")
    signingConfigs {
        if (keyDir.resolve("luma.p12").exists()) {
            create("localRelease") {
                keyAlias = "luma"
                storeFile = keyDir.resolve("luma.p12")
                storePassword = keyDir.resolve("password").readText().trim()
                keyPassword = storePassword
            }
        }
    }
    buildTypes {
        release {


            signingConfig = signingConfigs.findByName("localRelease")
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



