# Sonata R8 keep rules.
# Bridges whose classes/methods are reached by name from Dart platform
# channels, JNI, reflection, or AndroidManifest must survive shrinking.
# Library AARs (Media3, Firebase) ship their own consumer rules.

# Flutter embedding + plugins (required for R8-enabled Flutter apps)
-keep class io.flutter.** { *; }

# audio_service fork: media-session state forwarding broke under naive
# minification historically; keep the whole bridge surface.
-keep class com.ryanheise.audioservice.** { *; }

# just_audio fork: player/texture bridges called by name from Dart.
-keep class com.ryanheise.just_audio.** { *; }

# flutter_taglib fork: JNI bridge class names are fixed by native code.
-keep class com.axel10.flutter_taglib.** { *; }

# Sonata's own Kotlin (channel handlers in MainActivity/PendingWriteBack).
-keep class app.sifrmusic.sonata.** { *; }

-keepattributes Signature,InnerClasses,EnclosingMethod,RuntimeVisibleAnnotations,RuntimeInvisibleAnnotations,*Annotation*
-dontwarn **
