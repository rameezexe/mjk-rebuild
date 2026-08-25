# The ML Kit Flutter plugin references optional OCR scripts at runtime. This
# transport app only uses the bundled Latin recognizer, so those classes are
# intentionally absent from the APK.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
