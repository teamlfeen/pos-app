import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing (TAS-4030): android/key.properties (storeFile, storePassword, keyAlias, keyPassword), kept out of git.
// Without it the release build falls back to the debug key, so CI and local builds still work.
val keyProps = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}

// نير باي Terminal SDK (TAS-4030): التبعية والطبقة الحقيقية (src/nearpay) مع رمز المستودع فقط، وإلا البديل (src/nearpayStub)
val nearpay = rootProject.extra.has("nearpayToken") && rootProject.extra["nearpayToken"] != null

android {
    namespace = "sa.sabeel.sabeel_staff"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // LFEEN POS app id (TAS-4030). The Kotlin namespace stays internal.
        applicationId = "com.lfeen.pos"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Terminal SDK يتطلب أندرويد 8 (API 26)، فلا يرتفع الحد الأدنى إلا في نسخة نير باي
        minSdk = if (nearpay) maxOf(26, flutter.minSdkVersion) else flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keyProps.getProperty("storeFile") != null) {
            create("release") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    sourceSets {
        getByName("main") {
            java.srcDir(if (nearpay) "src/nearpay/kotlin" else "src/nearpayStub/kotlin")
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
    if (nearpay) {
        implementation("io.nearpay:terminalsdk-release:0.2.8")
        implementation("com.google.android.gms:play-services-location:20.0.0")
        implementation("com.huawei.hms:location:6.4.0.300")
    }
}
