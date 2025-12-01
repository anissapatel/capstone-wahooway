plugins {
    id("com.android.application")
    id("com.google.gms.google-services")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.mobile"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.example.mobile"
        // This will be overwritten by flutter.minSdkVersion, which you set to 23 above.
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    kotlinOptions { jvmTarget = JavaVersion.VERSION_11.toString() }

    buildTypes {
        release { signingConfig = signingConfigs.getByName("debug") }
    }
}
flutter { source = "../.." }

dependencies {
    // Provide Material Components so Theme.MaterialComponents parents are available
    implementation("com.google.android.material:material:1.8.0")
}

// Copy the built debug APK to the path Flutter expects (project-root/build)
val copyDebugApkToFlutter by tasks.register<org.gradle.api.tasks.Copy>("copyDebugApkToFlutter") {
    from(layout.buildDirectory.file("outputs/apk/debug/app-debug.apk"))
    // two directories up from android/app → project root
    into(layout.projectDirectory.dir("../../build/app/outputs/flutter-apk"))
    rename { "app-debug.apk" }
}

// Copy the built release APK to the path Flutter expects (project-root/build)
val copyReleaseApkToFlutter by tasks.register<org.gradle.api.tasks.Copy>("copyReleaseApkToFlutter") {
    from(layout.buildDirectory.file("outputs/apk/release/app-release.apk"))
    // two directories up from android/app → project root
    into(layout.projectDirectory.dir("../../build/app/outputs/flutter-apk"))
    rename { "app-release.apk" }
}

androidComponents {
    onVariants(selector().withBuildType("debug")) { variant ->
        val cap = variant.name.replaceFirstChar { it.titlecase() } // Debug
        val pkgTask = "package$cap"                                // packageDebug
        tasks.matching { it.name == pkgTask }.configureEach {
            finalizedBy(copyDebugApkToFlutter)
        }
    }
    onVariants(selector().withBuildType("release")) { variant ->
        val cap = variant.name.replaceFirstChar { it.titlecase() } // Release
        val pkgTask = "package$cap"                                // packageRelease
        tasks.matching { it.name == pkgTask }.configureEach {
            finalizedBy(copyReleaseApkToFlutter)
        }
    }
}



