import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // Reads android/app/google-services.json for Firebase Cloud Messaging.
    id("com.google.gms.google-services")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.flexiyo.flexiyo"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    dynamicFeatures += setOf(":ai_pack")

    packaging {
        jniLibs {
            excludes += setOf("**/libonnxruntime*.so")
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.flexiyo.flexiyo"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    flavorDimensions += listOf("environment", "distribution")
    productFlavors {
        create("production") {
            dimension = "environment"
            manifestPlaceholders["appName"] = "Flexiyo"
        }
        create("development") {
            dimension = "environment"
            applicationIdSuffix = ".dev"
            manifestPlaceholders["appName"] = "Flexiyo Dev"
        }
        create("play") {
            dimension = "distribution"
            buildConfigField("boolean", "IS_PLAY_DISTRIBUTION", "true")
        }
        create("sideload") {
            dimension = "distribution"
            buildConfigField("boolean", "IS_PLAY_DISTRIBUTION", "false")
            buildConfigField(
                "String",
                "GLOBALLY_DYNAMIC_SERVER_URL",
                "\"${findProperty("globallyDynamicServerUrl") ?: "https://flexiyo-gdd.kaushalkrishnax.workers.dev"}\"",
            )
        }
    }

    signingConfigs {
        create("release") {
            if (!keystorePropertiesFile.exists()) {
                throw GradleException(
                    "Missing android/key.properties. Configure the release keystore before building a release APK.",
                )
            }
            keyAlias = keystoreProperties["keyAlias"] as String
            keyPassword = keystoreProperties["keyPassword"] as String
            storeFile = file(keystoreProperties["storeFile"] as String)
            storePassword = keystoreProperties["storePassword"] as String
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    applicationVariants.all {
        val variant = this
        outputs.all {
            val output = this as? com.android.build.gradle.internal.api.BaseVariantOutputImpl
            val abi = output?.getFilter(com.android.build.OutputFile.ABI)
            val vName = variant.versionName ?: "1.0.0"
            val envTag = if (variant.flavorName.startsWith("development")) "-DEV" else ""
            val buildTypeTag = variant.buildType.name.uppercase()
            if (output != null) {
                if (abi != null) {
                    output.outputFileName = "Flexiyo-$vName$envTag-$abi-$buildTypeTag.apk"
                } else {
                    output.outputFileName = "Flexiyo-$vName$envTag-$buildTypeTag.apk"
                }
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    "playImplementation"("com.google.android.play:feature-delivery:2.1.0")
    "sideloadImplementation"("com.jeppeman.globallydynamic.android:selfhosted:1.3.0")
}

configurations.configureEach {
    exclude(group = "com.microsoft.onnxruntime", module = "onnxruntime-android")
}

// Development flavor uses a .dev applicationId without a Firebase client entry.
tasks.configureEach {
    if (name.contains("Development") && name.endsWith("GoogleServices")) {
        enabled = false
    }
}

// Keep flutter_onnxruntime out of Android base plugin registration because ONNX Runtime lives in :ai_pack.
tasks.withType<JavaCompile>().configureEach {
    doFirst {
        val registrant = file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
        if (registrant.exists()) {
            val original = registrant.readText()
            val updated = original.replace(
                "flutterEngine.getPlugins().add(new com.masicai.flutteronnxruntime.FlutterOnnxruntimePlugin());",
                "// Excluded on Android; ONNX Runtime runs inside :ai_pack.",
            )
            if (updated != original) {
                registrant.writeText(updated)
            }
        }
    }
}
