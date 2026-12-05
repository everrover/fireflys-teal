import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "local.deyli.app"
    compileSdk = 36

    defaultConfig {
        // Same id as the iOS app. Wire names stay "Deyli" (see HANDOFF.md); the product is fileER.
        applicationId = "local.deyli.app"
        minSdk = 29 // TLS 1.3, MediaStore.Downloads, scoped storage
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
    }

    // Release signing: android/keystore.properties (git-ignored) or FILEER_* environment variables; see README › Android › Production build.
    // Without them, assembleRelease still builds, but unsigned (app-release-unsigned.apk, cannot be installed).
    val signing = Properties().apply { rootProject.file("keystore.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) } }
    fun secret(key: String, env: String): String? = signing.getProperty(key) ?: System.getenv(env)
    val storeFilePath = secret("storeFile", "FILEER_KEYSTORE")
    signingConfigs {
        if (storeFilePath != null) create("release") {
            storeFile = rootProject.file(storeFilePath)
            storePassword = secret("storePassword", "FILEER_KEYSTORE_PASSWORD")
            keyAlias = secret("keyAlias", "FILEER_KEY_ALIAS") ?: "fileer"
            keyPassword = secret("keyPassword", "FILEER_KEY_PASSWORD") ?: storePassword
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
    testOptions { unitTests.isReturnDefaultValues = true }
}

kotlin { jvmToolchain(17) }

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2025.10.01")
    implementation(composeBom)
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-process:2.9.4")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    // QR codes: drawn on device with ZXing; scanned with ZXing's camera screen (no Google Play services, nothing leaves the phone).
    implementation("com.google.zxing:core:3.5.3")
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    debugImplementation("androidx.compose.ui:ui-tooling")

    testImplementation("junit:junit:4.13.2")
    // Android's org.json is a stub in local unit tests; the real one reads protocol/vectors.json.
    testImplementation("org.json:json:20250517")
}
