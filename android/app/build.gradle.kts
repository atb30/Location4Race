plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// Número de versión: el de la compilación de GitHub (cada APK nuevo es mayor
// que el anterior, así se instala encima sin desinstalar).
val buildNumber = (System.getenv("GITHUB_RUN_NUMBER") ?: "1").toInt()

android {
    namespace = "com.track4race.location4race"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.track4race.location4race"
        minSdk = 26
        targetSdk = 34
        versionCode = buildNumber
        versionName = "1.0.$buildNumber"
        buildConfigField("String", "OSMAND_ENDPOINT", "\"https://tracking.track4race.com/\"")
        buildConfigField("String", "API_BASE", "\"https://track4race.com/\"")
    }

    // Firma fija desde los secretos de GitHub, para que cada APK se pueda
    // instalar encima del anterior. Sin secretos, firma de depuración.
    val keystorePath = System.getenv("L4R_KEYSTORE_PATH")
    signingConfigs {
        if (keystorePath != null) {
            create("internal") {
                storeFile = file(keystorePath)
                storePassword = System.getenv("L4R_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("L4R_KEY_ALIAS")
                keyPassword = System.getenv("L4R_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = if (keystorePath != null) signingConfigs.getByName("internal") else signingConfigs.getByName("debug")
        }
    }

    buildFeatures { buildConfig = true }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    testOptions { unitTests.isReturnDefaultValues = true }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
