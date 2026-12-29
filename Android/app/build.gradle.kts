import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

val ks = Properties().apply { rootProject.file("keystore.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) } }

android {
    namespace = "com.picad.securecardwallet"
    compileSdk = 36
    defaultConfig {
        manifestPlaceholders["appLabel"] = "Secure Card Wallet"
        applicationId = "com.picad.securecardwallet"
        minSdk = 26
        targetSdk = 36
        // Set for builds that leave this computer (scripts/release.sh). versionCode is only for Google Play and always
        // goes up; people see versionName and BUILD_NUMBER, such as 1.2.0 (1). 3 is the release of December 2026.
        versionCode = providers.environmentVariable("VERSION_CODE").orNull?.toInt() ?: 3
        versionName = providers.environmentVariable("APP_VERSION").orNull?.ifBlank { null } ?: "1.1.0"
        buildConfigField("String", "BUILD_NUMBER", "\"${providers.environmentVariable("BUILD_NUMBER").orNull.orEmpty()}\"")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        // Sentry DSN for crash reports (send-only, safe to commit). Empty = reporting off.
        buildConfigField("String", "SENTRY_DSN", "\"https://0e25efb749c6c089f066fd34ba7e510e@o4512606591647744.ingest.us.sentry.io/4512606595252224\"")
    }
    signingConfigs {
        create("release") {
            if (!ks.isEmpty) {
                storeFile = rootProject.file(ks.getProperty("storeFile"))
                storePassword = ks.getProperty("storePassword")
                keyAlias = ks.getProperty("keyAlias")
                keyPassword = ks.getProperty("keyPassword")
            }
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Without the key the bundle is left unsigned. The Google Play testing workflow signs it later.
            signingConfig = if (ks.isEmpty) null else signingConfigs.getByName("release")
        }
        // Side-by-side test install (doesn't touch the Play Store app or its data)
        create("qa") {
            initWith(getByName("release"))
            applicationIdSuffix = ".qa"
            versionNameSuffix = "-qa"
            manifestPlaceholders["appLabel"] = "SCW QA"
            matchingFallbacks += listOf("release")
        }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    buildFeatures { compose = true; buildConfig = true }
    // Logic and screens shared with the Windows app (../Windows).
    sourceSets {
        getByName("main").java.srcDir("../../shared/src")
        getByName("test").java.srcDir("../../shared/test")
        getByName("androidTest").java.srcDir("../../shared/uitest")
    }
    // Android Lint (run by scripts/check.sh). Old findings live in lint-baseline.xml,
    // so only new problems fail; accessibility and security checks are errors.
    lint {
        // A missing baseline is written by the first lint run, which then stops on purpose. A release build shouldn't do that.
        val lintRun = gradle.startParameter.taskNames.any { it.substringAfterLast(':').startsWith("lint") }
        if (lintRun || file("lint-baseline.xml").exists()) baseline = file("lint-baseline.xml")
        abortOnError = true
        checkReleaseBuilds = true
        error += listOf("ContentDescription", "ClickableViewAccessibility", "HardcodedDebugMode", "SetJavaScriptEnabled", "TrustAllX509TrustManager", "LogConditional")
    }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.06.00"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.biometric:biometric:1.1.0")
    implementation("androidx.fragment:fragment-ktx:1.8.8")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.8.1")
    implementation("com.google.android.gms:play-services-auth:21.3.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.10.2")
    implementation("com.google.android.gms:play-services-mlkit-text-recognition:19.0.1")
    implementation("com.google.android.gms:play-services-mlkit-barcode-scanning:18.3.1")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    // Crash reporting only (no replay, NDK or performance modules)
    implementation("io.sentry:sentry-android-core:8.68.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20261213")
    // The whole app on an emulator (scripts/full-test.sh android)
    androidTestImplementation(platform("androidx.compose:compose-bom:2025.06.00"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.espresso:espresso-intents:3.6.1")
    androidTestImplementation("com.google.android.apps.common.testing.accessibility.framework:accessibility-test-framework:4.1.1")
}
