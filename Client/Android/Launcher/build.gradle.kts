plugins {
    id("com.android.application") version "8.10.1"
    id("org.jetbrains.kotlin.android") version "2.1.0"
    id("org.jetbrains.kotlin.plugin.compose") version "2.1.0"
}
android {
    namespace = "com.example.twelve"
    compileSdk = 36
    sourceSets["test"].resources.srcDir("../../../Tests/AndroidResources")
    sourceSets["test"].java.srcDir("../../../Tests/Android")
    sourceSets["main"].java.srcDir("../App")
    buildFeatures {
        compose = true
        buildConfig = true
    }
    defaultConfig {
        applicationId = "com.example.twelve"
        buildConfigField("boolean", "ALBUM_QA", "false")
        buildConfigField("boolean", "GITHUB_ADMISSION", "false")
        resValue("string", "google_server_client_id", providers.gradleProperty("twelveGoogleWebClientId").orElse(providers.gradleProperty("TwelveGoogleWebClientId")).orElse("").get())
        minSdk = 29
        targetSdk = 36
        versionCode = 17
        versionName = "0.3.9"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    buildTypes.create("githubRelease") {
        initWith(buildTypes.getByName("release"))
        matchingFallbacks += "release"
        buildConfigField("boolean", "GITHUB_ADMISSION", "true")
    }
    // Isolated test app only. Production/debug variants never include the local test CA.
    providers.gradleProperty("albumQaRes").orNull?.let { res ->
        buildTypes.create("albumQa") {
            initWith(buildTypes.getByName("debug"))
            applicationIdSuffix = ".albumqa"
            buildConfigField("boolean", "ALBUM_QA", "true")
            matchingFallbacks += listOf("debug")
        }
        sourceSets["albumQa"].res.srcDir(res)
    }
}

dependencies {
    val media3 = "1.9.4"
    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-inspector:$media3")
    implementation("androidx.media3:media3-muxer:$media3")
    implementation("androidx.media3:media3-ui:$media3")
    implementation("com.google.android.play:integrity:1.6.0")
    implementation("com.google.android.gms:play-services-auth-blockstore:16.4.0")
    implementation("androidx.credentials:credentials:1.5.0")
    implementation("androidx.credentials:credentials-play-services-auth:1.5.0")
    implementation("com.google.android.libraries.identity.googleid:googleid:1.1.1")
    implementation("com.squareup.okhttp3:okhttp:5.3.2")
    implementation("com.drewnoakes:metadata-extractor:2.22.0")
    implementation("org.bouncycastle:bcprov-jdk15to18:1.87")
    testImplementation("junit:junit:4.13.2")
    implementation("com.google.zxing:core:3.4.1")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    implementation("com.google.mlkit:barcode-scanning:17.3.0")
    implementation("androidx.camera:camera-camera2:1.5.3")
    implementation("androidx.camera:camera-view:1.5.3")
    implementation("androidx.camera:camera-mlkit-vision:1.5.3")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation(platform("androidx.compose:compose-bom:2026.04.01"))
    implementation("androidx.compose.material3:material3:1.5.0-alpha07")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.9.3")
}
