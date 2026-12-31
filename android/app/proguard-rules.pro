# ONNX Runtime's native library finds its Java classes and methods by
# name (JNI); R8's shrinking renamed them and the release build crashed
# on the first run of the tracker (spec §10.267, 2026-12-26).
-keep class ai.onnxruntime.** { *; }
