plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    // O namespace (pacote do código Kotlin/R) continua com.example.biocapture;
    // só o applicationId muda por causa da licença do Tech5 AirSnap.
    namespace = "com.example.biocapture"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // A licença do Tech5 AirSnap é vinculada a este applicationId + chave de assinatura
        // (ANDROID_ID é escopado por chave) + aparelho. É o mesmo pacote do app React Native
        // EnrollmentSystem e do airsnap_datavalid: instalar este app substitui aqueles.
        applicationId = "com.enrollmentsystem"
        minSdk = 24
        targetSdk = 33
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // T5AirSnap só traz bibliotecas nativas para estas ABIs.
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    packaging {
        jniLibs {
            pickFirsts += "lib/**/libc++_shared.so"
            // As .so do Tech5/OpenCV não são alinhadas por página; carregadas direto do APK,
            // o Android 16 as mapeia via memfd e o T5AirSnap.initSdk quebra. Extrair resolve.
            useLegacyPackaging = true
            // O plugin do Flutter adiciona x86/x86_64 às ABIs do build; o T5AirSnap não roda nelas
            // e as bibliotecas só aumentavam o APK (~36 MB descompactados).
            excludes += listOf("lib/x86/**", "lib/x86_64/**")
        }
    }

    // Mesmo keystore do app React Native EnrollmentSystem (ver comentário do applicationId).
    signingConfigs {
        getByName("debug") {
            storeFile = file("debug.keystore")
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
    }

    buildTypes {
        debug {
            signingConfig = signingConfigs.getByName("debug")
        }
        release {
            // TODO: Add your own signing config for the release build.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

dependencies {
    implementation(files("libs/dpuareu.jar"))

    // Tech5 T5AirSnap SDK (captura touchless de digitais) + dependências nativas
    implementation(files("libs/T5AirSnap-release.aar"))
    implementation(files("libs/t5ncnn-release.aar"))
    implementation(files("libs/t5opencv-release.aar"))

    val cameraxVersion = "1.5.1"
    implementation("androidx.camera:camera-core:$cameraxVersion")
    implementation("androidx.camera:camera-camera2:$cameraxVersion")
    implementation("androidx.camera:camera-lifecycle:$cameraxVersion")
    implementation("androidx.camera:camera-view:$cameraxVersion")

    implementation("androidx.appcompat:appcompat:1.7.1")
    implementation("androidx.constraintlayout:constraintlayout:2.2.1")
    implementation("com.google.guava:guava:33.4.8-android")
}

flutter {
    source = "../.."
}
