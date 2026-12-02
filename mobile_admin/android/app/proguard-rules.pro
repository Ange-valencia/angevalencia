# ===============================
# Règles R8/ProGuard — apps Flutter AngeValencia
# On laisse R8 supprimer le code inutilisé, mais on protège :
#  - le moteur Flutter + ponts natifs
#  - les plugins (réflexion / JNI / JavascriptInterface)
#  - Kotlin / kotlinx
#  - les modèles Gson sérialisés
# ===============================

# Flutter engine & framework
-keep class io.flutter.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.app.** { *; }
-dontwarn io.flutter.**

# Classes gardées explicitement
-keep @androidx.annotation.Keep class * { *; }
-keepclasseswithmembers class * { @androidx.annotation.Keep <methods>; }
-keepclasseswithmembers class * { @androidx.annotation.Keep <fields>; }

# Ponts JavaScript (webview_flutter_android)
-keepclassmembers class * { @android.webkit.JavascriptInterface <methods>; }
-keepattributes JavascriptInterface

# Kotlin / kotlinx
-keep class kotlin.** { *; }
-keep class kotlinx.** { *; }
-dontwarn kotlin.**
-dontwarn kotlinx.**

# Gson (flutter_local_notifications & co.)
-keep class com.google.gson.** { *; }
-keepattributes Signature
-keepattributes *Annotation*
-dontwarn com.google.gson.**

# flutter_local_notifications
-keep class com.dexterous.** { *; }
-dontwarn com.dexterous.**

# WorkManager
-keep class androidx.work.** { *; }
-dontwarn androidx.work.**

# open_filex / permission_handler / url_launcher / package_info_plus
-dontwarn androidx.**

# Éviter les avertissements inutiles
-dontwarn org.conscrypt.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
