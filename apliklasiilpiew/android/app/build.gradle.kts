plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

buildDir = file("$rootDir/../build/app")

android {
    namespace = "com.example.ergosense"
    compileSdk = flutter.compileSdkVersion
    
    // Updated NDK version to 28.2.13676358 for compatibility with all plugins
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.example.ergosense"
        // Lowering minSdk to 21 for better device compatibility.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
            // Attach our R8 keep rules to prevent missing androidx.window.* classes.
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    // Workaround for flutter_bluetooth_serial manifest issue
    packaging {
        resources {
            excludes += "META-INF/*"
        }
    }
}

flutter {
    source = "../.."
}
