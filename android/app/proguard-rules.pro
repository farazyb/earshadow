# ML Kit builds its registrars by reflection; R8 removes their constructors
# and translation then fails to register in release builds.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
