allprojects {
    repositories {
        google()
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

// isar_flutter_libs 3.1.0+1 ships an Android module that pre-dates AGP 8's
// required `namespace` field. Inject one at plugin-apply time so the
// example builds with current Flutter / AGP. The `pluginManager.withPlugin`
// hook fires while the LibraryExtension is being configured — before the
// project is evaluated — which is the only point at which we can set the
// namespace safely.
subprojects {
    pluginManager.withPlugin("com.android.library") {
        if (project.name == "isar_flutter_libs") {
            extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
                if (namespace == null) {
                    namespace = "dev.isar.isar_flutter_libs"
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
