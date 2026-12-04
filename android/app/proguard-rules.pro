# Flutter Wrapper
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.**  { *; }
-keep class io.flutter.util.**  { *; }
-keep class io.flutter.view.**  { *; }
-keep class io.flutter.**  { *; }
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }

# Google Play Core (deferred components referenced by Flutter engine)
-keep class com.google.android.play.core.** { *; }
-dontwarn com.google.android.play.core.**

# Keep line numbers and source file names for clear crash stack traces
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# Media3 ExoPlayer local file/content data sources & MP4 extractors
-keep class androidx.media3.datasource.FileDataSource { *; }
-keep class androidx.media3.datasource.ContentDataSource { *; }
-keep class androidx.media3.extractor.mp4.** { *; }
