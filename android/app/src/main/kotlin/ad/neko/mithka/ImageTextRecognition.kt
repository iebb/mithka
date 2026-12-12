package ad.neko.mithka

import android.graphics.BitmapFactory
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

// The bundled Chinese model also recognizes Latin script, offline.
internal fun recognizeImageText(data: ByteArray?, result: MethodChannel.Result) {
    if (data == null) {
        result.success(null)
        return
    }
    thread(name = "mithka-image-text") {
        val bitmap = BitmapFactory.decodeByteArray(data, 0, data.size)
        if (bitmap == null) {
            result.success(null)
            return@thread
        }
        try {
            val recognizer = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
            val width = bitmap.width.toDouble()
            val height = bitmap.height.toDouble()
            recognizer.process(InputImage.fromBitmap(bitmap, 0))
                .addOnCompleteListener { task ->
                    try {
                        val rows = if (!task.isSuccessful) null else task.result.textBlocks
                            .flatMap { it.lines }
                            .mapNotNull { line ->
                                val box = line.boundingBox ?: return@mapNotNull null
                                mapOf("text" to line.text, "left" to box.left / width,
                                    "top" to box.top / height, "right" to box.right / width,
                                    "bottom" to box.bottom / height)
                            }
                        result.success(rows)
                    } finally {
                        recognizer.close()
                        bitmap.recycle()
                    }
                }
        } catch (_: Exception) {
            bitmap.recycle()
            result.success(null)
        }
    }
}
