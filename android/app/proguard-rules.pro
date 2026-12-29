# google_mlkit_text_recognition declares text-recognition-devanagari / japanese / korean
# as compileOnly dependencies, but its TextRecognizer.initialize() still references their
# options classes. QingKa only bundles and uses the Chinese script model
# (TextRecognitionScript.chinese, bundled via text-recognition-chinese in build.gradle.kts),
# so R8 release builds must ignore references to the unbundled scripts.
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
