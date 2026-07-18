# Keep AndroidX Window classes required by dependencies at runtime.
# R8 was failing with: "Missing classes detected while running R8" for androidx.window.*
# (referenced from androidx.window.core.ExtensionsUtil and related adapters).

-keep class androidx.window.** { *; }

# If reflection is used internally by Window/Sidecar, keep members.
-keepclassmembers class androidx.window.** { *; }

