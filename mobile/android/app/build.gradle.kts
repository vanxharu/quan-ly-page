plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.vanxharu.quanlypage"
    compileSdk = 37 // flutter_local_notifications / androidx.core mới cần SDK 37 để biên dịch (targetSdk giữ nguyên)
    ndkVersion = flutter.ndkVersion

    buildFeatures { resValues = true }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true // flutter_local_notifications cần
    }

    defaultConfig {
        applicationId = "com.vanxharu.quanlypage"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 23
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Client Token của app VNPAGE (Meta › Cài đặt › Nâng cao): CI đặt qua secret FB_CLIENT_TOKEN.
        resValue("string", "facebook_client_token", System.getenv("FB_CLIENT_TOKEN") ?: "missing")
    }

    // Khoá ký cố định (secret ANDROID_KEYSTORE_BASE64 + ANDROID_KEYSTORE_PASSWORD) để cài đè bản mới và khớp key hash trên Meta.
    val ks = System.getenv("KEYSTORE_FILE")
    signingConfigs {
        if (ks != null) create("release") {
            storeFile = file(ks)
            storePassword = System.getenv("KEYSTORE_PASSWORD")
            keyAlias = "upload"
            keyPassword = System.getenv("KEYSTORE_PASSWORD")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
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

dependencies {
    implementation("androidx.core:core:1.13.1") // FileProvider cho cập nhật trong app
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
