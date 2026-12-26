import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

/** Name, addresses and colours all come from ../daybook.properties. */
val daybook = Properties().apply { rootProject.file("daybook.properties").reader(Charsets.UTF_8).use { load(it) } }

fun daybook(key: String): String = daybook.getProperty(key) ?: throw GradleException("daybook.properties has no '$key'")
fun quoted(value: String) = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""
fun com.android.build.api.dsl.BuildType.server(ring: String) {
    val api = daybook("api.$ring")
    require(api.startsWith("https://")) { "api.$ring must be an https address" }
    buildConfigField("String", "API_URL", quoted(api))
    buildConfigField("String", "NOTICE", quoted(daybook("notice.$ring")))
}

android {
    namespace = "uk.co.daybook.app"
    compileSdk = 36
    buildToolsVersion = "36.0.0"

    defaultConfig {
        applicationId = daybook("applicationId")
        minSdk = 28
        targetSdk = 36
        versionCode = (findProperty("daybook.versionCode") as String?)?.toInt() ?: 1
        versionName = "0.1.0"
        buildConfigField("String", "APP_NAME", quoted(daybook("name")))
        buildConfigField("String", "WEBSITE", quoted(daybook("website")))
        buildConfigField("String", "DEMO_API", quoted(daybook("demo.api")))
        buildConfigField("String", "DEMO_LIST", quoted(daybook("demo.list")))
        for (key in daybook.stringPropertyNames().sorted()) {
            if (!key.startsWith("light.") && !key.startsWith("dark.")) continue
            val field = key.replace('.', '_').replace(Regex("([a-z])([A-Z])"), "$1_$2").uppercase()
            buildConfigField("long", field, "0xFF" + daybook(key).removePrefix("#") + "L")
        }
        resValue("color", "daybook_band", daybook("light.band"))
        resValue("color", "daybook_paper", daybook("light.bg"))
        resValue("color", "daybook_paper_dark", daybook("dark.bg"))
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".int"
            server("debug")
            resValue("string", "app_name", daybook("name") + " Int")
            // For testing against a list on this machine: -Pdaybook.demoList=http://10.0.2.2:8099/demos.json
            (findProperty("daybook.demoList") as String?)?.let { buildConfigField("String", "DEMO_LIST", quoted(it)) }
        }
        release {
            // Unsigned here on purpose: the signing key lives in CI only.
            server("release")
            resValue("string", "app_name", daybook("name"))
        }
        create("staging") {
            initWith(getByName("release"))
            applicationIdSuffix = ".acc"
            signingConfig = signingConfigs.getByName("debug")
            server("staging")
            resValue("string", "app_name", daybook("name") + " Acc")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
        resValues = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    lint {
        abortOnError = true
        // Versions are pinned on purpose in libs.versions.toml.
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion")
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        optIn.addAll(
            "kotlinx.serialization.ExperimentalSerializationApi",
            "androidx.compose.material3.ExperimentalMaterial3Api",
            "androidx.compose.foundation.layout.ExperimentalLayoutApi",
        )
    }
}

tasks.withType<Test>().configureEach {
    // The live check reads the published demo password from here; without it the check is skipped.
    val live = providers.environmentVariable("DAYBOOK_DEMO_PASSWORD")
    if (live.isPresent) {
        environment("DAYBOOK_DEMO_PASSWORD", live.get())
        outputs.upToDateWhen { false }
        outputs.doNotCacheIf("talks to the live demo server") { true }
        testLogging.showStandardStreams = true
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.fragment)
    implementation(libs.androidx.biometric)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.navigation.compose)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.material3)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.okhttp)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
}
