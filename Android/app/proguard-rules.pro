-keep class com.picad.securecardwallet.** { *; }
-keepattributes *Annotation*, InnerClasses
-dontwarn com.google.android.gms.**
# Keep line numbers so crash reports point at the right line (app classes are already kept by name)
-keepattributes SourceFile,LineNumberTable
