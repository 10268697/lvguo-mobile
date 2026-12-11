import java.io.File

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 发布签名：CI 从 Secrets 还原 keystore 后通过环境变量注入（与 lvguo-Android 同名）。
// 本地没有这些环境变量时自动回退 debug 签名，保证 `flutter run --release` 仍可用。
val releaseKeystorePath: String = System.getenv("LVGUO_KEYSTORE") ?: ""
val hasReleaseKeystore: Boolean = releaseKeystorePath.isNotEmpty() && File(releaseKeystorePath).exists()

android {
    namespace = "ink.pengfei.lvguo_mobile"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "ink.pengfei.lvguo_mobile"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = 35
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // 本项目只发布 arm64-v8a（v8a）单一架构
        ndk {
            abiFilters.clear()
            abiFilters += "arm64-v8a"
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
            // 插件 AAR 自带的 v7a / x86 / x86_64 原生库一律剔除，避免混架构包
            excludes += setOf("lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**")
        }
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = File(releaseKeystorePath)
                storePassword = System.getenv("LVGUO_STORE_PASSWORD")
                keyAlias = System.getenv("LVGUO_KEY_ALIAS")
                keyPassword = System.getenv("LVGUO_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                // 本地未配置签名密钥时沿用 debug 签名，仅用于自测
                signingConfigs.getByName("debug")
            }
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
