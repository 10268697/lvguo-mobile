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

// 默认只发布 arm64-v8a（v8a）。模拟器调试时显式传 -PlvguoAbi=x86_64 才会切换到 x86_64 单架构，
// 该参数只由 .github/workflows/android-emulator.yml 与 tool/build_emulator_apk 使用，发版流水线不会传。
val targetAbi: String =
    (project.findProperty("lvguoAbi") as String?)?.trim().takeUnless { it.isNullOrEmpty() } ?: "arm64-v8a"
val isEmulatorBuild: Boolean = targetAbi != "arm64-v8a"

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

        // 单架构构建：发版为 arm64-v8a，模拟器调试包为 x86_64
        ndk {
            abiFilters.clear()
            abiFilters += targetAbi
        }

        // 渲染后端：默认 Impeller（发版保持现状）；模拟器包可传 -PlvguoImpeller=false 回退 Skia
        val impellerEnabled =
            (project.findProperty("lvguoImpeller") as String?)?.trim()?.lowercase() != "false"
        manifestPlaceholders["impellerEnabled"] = if (impellerEnabled) "true" else "false"
        // SurfaceControl 只在模拟器包关掉，发版保持默认（开启）
        manifestPlaceholders["surfaceControlEnabled"] = if (isEmulatorBuild) "false" else "true"
        if (isEmulatorBuild) {
            // 模拟器包独立包名，可与正式版共存，也避免被误当成发版产物
            applicationIdSuffix = ".x86"
            versionNameSuffix = "-x86"
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
            if (!isEmulatorBuild) {
                // 正式包只保留 arm64-v8a，插件 AAR 自带的 v7a / x86 / x86_64 一律剔除
                excludes += setOf("lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**")
            }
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
            // 模拟器包一律用 debug 签名，绝不使用正式发布密钥
            signingConfig = when {
                isEmulatorBuild -> signingConfigs.getByName("debug")
                hasReleaseKeystore -> signingConfigs.getByName("release")
                else -> {
                    // 本地未配置签名密钥时沿用 debug 签名，仅用于自测
                    signingConfigs.getByName("debug")
                }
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
