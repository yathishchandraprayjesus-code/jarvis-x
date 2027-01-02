import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val developerProperties = Properties()
val developerPropertiesFile = rootProject.file("developer.properties")
if (developerPropertiesFile.exists()) {
    FileInputStream(developerPropertiesFile).use { developerProperties.load(it) }
}
val aiBackendUrl = (
    developerProperties.getProperty("JARVIS_AI_BACKEND_URL")
        ?: System.getenv("JARVIS_AI_BACKEND_URL")
        ?: ""
).trim()
val aiBackendToken = (
    developerProperties.getProperty("JARVIS_AI_BACKEND_TOKEN")
        ?: System.getenv("JARVIS_AI_BACKEND_TOKEN")
        ?: ""
).trim()
if (developerProperties.containsKey("GEMINI_API_KEY") ||
    aiBackendToken.startsWith("AIza") ||
    aiBackendUrl.contains("AIza")
) {
    throw GradleException(
        "Refusing to embed a Gemini API key in the Android APK. Host GEMINI_API_KEY on backend/gemini_proxy.py and provide only JARVIS_AI_BACKEND_URL + JARVIS_AI_BACKEND_TOKEN."
    )
}
val escapedBackendUrl = aiBackendUrl.replace("\\", "\\\\").replace("\"", "\\\"")
val escapedBackendToken = aiBackendToken.replace("\\", "\\\\").replace("\"", "\\\"")

val testAppIdSuffix = (project.findProperty("testAppIdSuffix") as String?).orEmpty().trim()
val isIsolatedTestBuild = testAppIdSuffix.isNotEmpty()
if (!hasReleaseKeystore) {
    logger.warn(
        "WARNING: android/key.properties not found — release build will use debug signing. " +
            "Do NOT install over com.jarvisx.jarvis_x_android; pass -PtestAppIdSuffix=.test for an isolated test APK."
    )
}

android {
    namespace = "com.jarvisx.jarvis_x_android"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.jarvisx.jarvis_x_android$testAppIdSuffix"
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = if (isIsolatedTestBuild) "${flutter.versionName}-test" else flutter.versionName
        manifestPlaceholders["appLabel"] = if (isIsolatedTestBuild) "JARVIS X (Test)" else "JARVIS X"
        buildConfigField("String", "AI_BACKEND_URL", "\"$escapedBackendUrl\"")
        buildConfigField("String", "AI_BACKEND_TOKEN", "\"$escapedBackendToken\"")
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Sign locally with android/key.properties matching original cert SHA-256
            // 792210a2...628a for in-place upgrades over versionCode 29.
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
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
