allprojects {
    repositories {
        google()
        mavenCentral()
        // JitPack, for usb-serial-for-android ONLY (the USB-serial printer path).
        maven("https://jitpack.io") {
            content { includeGroup("com.github.mik3y") }
        }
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
