# Правила R8/ProGuard для релизной сборки BanquetOS.

# Flutter embedding и плагины
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# JSON и рефлексия (используются сериализацией и плагинами)
-keepattributes Signature,InnerClasses,EnclosingMethod,*Annotation*,RuntimeVisibleAnnotations,AnnotationDefault
-keep class org.json.** { *; }
-keep class com.google.gson.** { *; }
-keep class * extends com.google.gson.TypeAdapter
-keep class * extends com.google.gson.JsonDeserializer
-keep class * extends com.google.gson.JsonSerializer
-dontwarn sun.misc.**

# Hive / Hive Flutter
-keep class hive.** { *; }
-keep class hive_flutter.** { *; }
-keep class * implements java.io.Serializable {
    static final long serialVersionUID;
    private static final java.io.ObjectStreamField[] serialPersistentFields;
    private void writeObject(java.io.ObjectOutputStream);
    private void readObject(java.io.ObjectInputStream);
    java.lang.Object writeReplace();
    java.lang.Object readResolve();
}

# PDF (pdf / PdfBox-совместимые классы, если подключены нативно)
-keep class com.tom_roush.** { *; }
-keep class com.shockwave.** { *; }
-dontwarn com.tom_roush.**

# ML Kit (сканирование/распознавание)
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_common.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_text_common.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.internal.mlkit_vision_common.**
-dontwarn com.google.android.gms.internal.mlkit_vision_barcode.**

# flutter_secure_storage / androidx.security
-keep class androidx.security.crypto.** { *; }
-dontwarn androidx.security.crypto.**

# Flutter Play Core (deferred components не используются, классы отсутствуют)
-dontwarn com.google.android.play.core.**

# Нативные методы Flutter и плагинов
-keepclasseswithmembernames class * {
    native <methods>;
}
