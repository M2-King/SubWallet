plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

// CI passes -PversionCode=<run number>; local builds are 1.
val buildNumber = (project.findProperty("versionCode") as String?)?.toIntOrNull() ?: 1

// Release signing comes from environment variables (GitHub Actions secrets); without them the
// release build falls back to the debug key so it still installs for testing.
val keystorePath: String? = System.getenv("SW_KEYSTORE")?.takeIf { it.isNotBlank() }
val hasReleaseKey = keystorePath != null && file(keystorePath).exists()

android {
    namespace = "app.subwallet"
    compileSdk = 36

    defaultConfig {
        applicationId = "app.subwallet"
        minSdk = 28
        targetSdk = 35
        versionCode = buildNumber
        versionName = "1.0.0"
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(keystorePath!!)
                storePassword = System.getenv("SW_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("SW_KEY_ALIAS")
                keyPassword = System.getenv("SW_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = if (hasReleaseKey) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets["main"].assets.srcDir(layout.buildDirectory.dir("generated/catalog"))

    packaging {
        resources.excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

// The service catalog and icons are shared with the iOS app.
val syncCatalog by tasks.registering(Sync::class) {
    from("../../SubWallet/Resources/services.json")
    from("../../SubWallet/Resources/ServiceIcons") { into("icons") }
    into(layout.buildDirectory.dir("generated/catalog"))
}
tasks.named("preBuild") { dependsOn(syncCatalog) }

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2025.12.01")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.work:work-runtime-ktx:2.10.5")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.9.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    debugImplementation("androidx.compose.ui:ui-tooling")
    testImplementation("junit:junit:4.13.2")
}
