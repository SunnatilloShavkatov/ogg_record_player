plugins {
    id("com.android.library")
}

group = "uz.plugin.ogg_record_player"
version = "2.11.3"

android {
    namespace = "uz.plugin.ogg_record_player"
    compileSdk = 37

    defaultConfig {
        minSdk = 26
        consumerProguardFiles("consumer-rules.pro")
        ndk {
            // The ABIs Flutter supports. The published package has no x86 codec libs (.pubignore).
            abiFilters.addAll(listOf("armeabi-v7a", "arm64-v8a", "x86_64"))
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    val mediaVersion = "1.11.2"

    implementation("androidx.media3:media3-exoplayer:$mediaVersion")
    implementation("androidx.media3:media3-common:$mediaVersion")
    implementation("androidx.media3:media3-datasource:$mediaVersion")
    implementation("androidx.media3:media3-extractor:$mediaVersion")
    implementation("androidx.annotation:annotation:1.9.1")
}
