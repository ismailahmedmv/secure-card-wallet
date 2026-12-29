import org.jetbrains.compose.desktop.application.dsl.TargetFormat

// The Windows app. Logic and screens come from ../shared, the same files the Android app uses.
plugins {
    kotlin("jvm") version "2.2.0"
    id("org.jetbrains.kotlin.plugin.compose") version "2.2.0"
    id("org.jetbrains.kotlin.plugin.serialization") version "2.2.0"
    id("org.jetbrains.compose") version "1.8.2"
}

val appVersion = providers.environmentVariable("APP_VERSION").orNull?.ifBlank { null } ?: "1.1.0"   // the Release workflow sets APP_VERSION
val buildNumber = providers.environmentVariable("BUILD_NUMBER").orNull.orEmpty()   // and this. Only shown in the app

kotlin {
    jvmToolchain(21)
    sourceSets {
        main { kotlin.srcDir("../shared/src") }
        test { kotlin.srcDir("../shared/test"); kotlin.srcDir("../shared/uitest") }
    }
}

dependencies {
    implementation(compose.desktop.windows_x64)
    implementation(compose.material3)
    implementation(compose.materialIconsExtended)
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.8.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-swing:1.10.2")
    implementation("org.json:json:20261213")   // built into Android; a normal library here
    implementation("net.java.dev.jna:jna-platform:5.17.0")
    testImplementation("junit:junit:4.13.2")
    // Screen tests. They draw without a window, so they run on any computer.
    @OptIn(org.jetbrains.compose.ExperimentalComposeLibrary::class) testImplementation(compose.uiTest)
    testRuntimeOnly(compose.desktop.currentOs)
}

// The whole app, its pictures, speed and updates are for scripts/full-test.sh, which asks for them with -PfullTest.
val fullTest = providers.gradleProperty("fullTest").isPresent
tasks.test {
    if (!fullTest) exclude(listOf("WholeApp", "Picture", "Speed", "TwoDevices", "AfterUpdate").map { "**/${it}Test*" })
    testLogging { events("passed", "skipped", "failed"); exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
    maxHeapSize = "2g"; maxParallelForks = 2
    if (fullTest) systemProperty("java.awt.headless", "true")   // the other tests need the real clipboard
    systemProperty("scw.pictures", layout.buildDirectory.dir("pictures").get().asFile.path)
}

// Build settings the app reads at run time.
val appConfig by tasks.registering(WriteProperties::class) {
    destinationFile = layout.buildDirectory.file("generated/appconfig/app.properties")
    property("version", if (buildNumber.isEmpty()) appVersion else "$appVersion ($buildNumber)")
    property("google.clientId", providers.gradleProperty("scw.google.clientId").getOrElse(""))
    property("google.clientSecret", providers.gradleProperty("scw.google.clientSecret").getOrElse(""))
}
sourceSets.main { resources.srcDir(files(layout.buildDirectory.dir("generated/appconfig")).builtBy(appConfig)) }

compose.desktop {
    application {
        mainClass = "com.picad.securecardwallet.MainKt"
        nativeDistributions {
            // The Store package is made from createDistributable's folder by packaging/make-msix.ps1.
            targetFormats(TargetFormat.Msi)
            packageName = "SecureCardWallet"
            packageVersion = appVersion
            vendor = "PICAD PVT LTD"
            modules("jdk.crypto.ec", "jdk.unsupported")
            windows { iconFile = project.file("packaging/icon.ico") }
        }
        buildTypes.release.proguard { isEnabled = false }   // JNA and serialization find classes by name
    }
}
