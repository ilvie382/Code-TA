allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Removed custom build directory redirection that was causing path errors.

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

subprojects {
    val applyNamespacePatch = {
        if (name == "flutter_bluetooth_serial") {
            val androidExtension = extensions.findByName("android")
            if (androidExtension != null) {
                try {
                    val method = androidExtension.javaClass.getMethod("setNamespace", String::class.java)
                    method.invoke(androidExtension, "io.rusm.flutter_bluetooth_serial")
                    println("Successfully patched namespace for $name")
                } catch (e: Exception) {
                    try {
                        val field = androidExtension.javaClass.getDeclaredField("namespace")
                        field.isAccessible = true
                        field.set(androidExtension, "io.rusm.flutter_bluetooth_serial")
                    } catch (e2: Exception) {
                        println("Failed to patch namespace for $name: ${e2.message}")
                    }
                }
            }
        }
    }

    if (state.executed) {
        applyNamespacePatch()
    } else {
        afterEvaluate {
            applyNamespacePatch()
        }
    }
}
