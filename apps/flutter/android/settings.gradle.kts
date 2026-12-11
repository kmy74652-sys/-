pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        // Google-hosted Maven Central mirror avoids rate limits from the primary endpoint.
        maven { url = uri("https://maven-central.storage-download.googleapis.com/maven2") }
        google()
        // Plugin Portal avoids transient Maven Central rate limits for Gradle plugins.
        maven { url = uri("https://plugins.gradle.org/m2/") }
        // Central mirror used as a fallback when Maven Central returns HTTP 429.
        maven { url = uri("https://maven.aliyun.com/repository/central") }
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")
