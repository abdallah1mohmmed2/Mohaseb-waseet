import java.io.FileInputStream
import java.util.Properties

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
val releaseStoreFile = keystoreProperties.getProperty("storeFile")
    ?.let { rootProject.file(it) }
val hasReleaseSigning = listOf("keyAlias", "keyPassword", "storePassword")
    .all { !keystoreProperties.getProperty(it).isNullOrBlank() } &&
    releaseStoreFile?.isFile == true

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

android {
    namespace = "com.marketaccounting.market_accounting"
    compileSdk = 36
    // CI may supply an installed NDK to avoid a large SDK download.
    // Normal developer builds still use the Flutter-recommended version.
    ndkVersion = providers.gradleProperty("androidNdkVersion").orNull
        ?: flutter.ndkVersion

    lint {
        // AGP/Lint crashes inside CommentDetector while analyzing the transitive
        // google_sign_in_android plugin (JavaDocParser NoSuchMethodError).
        // Keep normal lint tasks available; skip only fatal lint analysis wired
        // into release assembly until the upstream toolchain incompatibility is fixed.
        checkReleaseBuilds = false
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.marketaccounting.market_accounting"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://flutter.dev/to/review-gradle-config).
        // You can force using the value of versionCode by specifying the following flag during build:
        // -P force-version-code-ignoring-abi=true
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storePassword = keystoreProperties["storePassword"] as String?
            storeFile = releaseStoreFile
        }
    }

    buildTypes {
        release {
            // Use the private production keystore when configured; otherwise create an
            // installable CI/test APK signed with the Android debug certificate.
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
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
