allprojects {
    repositories {
        google()
        // Google-hosted Maven Central mirror avoids rate limits from the primary endpoint.
        maven { url = uri("https://maven-central.storage-download.googleapis.com/maven2") }
        // Central mirror used as a fallback when Maven Central returns HTTP 429.
        maven { url = uri("https://maven.aliyun.com/repository/central") }
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
