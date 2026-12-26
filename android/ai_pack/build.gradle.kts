plugins {
    id("com.android.dynamic-feature")
}

android {
    namespace = "com.flexiyo.flexiyo.aipack"
    compileSdk = 37

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = 24
    }

    flavorDimensions += "environment"
    productFlavors {
        create("production") {
            dimension = "environment"
        }
        create("development") {
            dimension = "environment"
        }
    }

    androidResources {
        noCompress += listOf("onnx")
    }
}

dependencies {
    implementation(project(":app"))
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.28.0")
}
