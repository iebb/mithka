package ad.neko.mithka

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.annotation.TargetApi
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.io.PrintWriter
import java.io.StringWriter
import java.util.concurrent.atomic.AtomicBoolean

/**
 * On-device error log bridge. Records JVM uncaught exceptions synchronously
 * before chaining the previous handler, and exposes those records plus
 * Android 11+ historical process exit reasons to Dart. Nothing is uploaded.
 */
object ErrorLogBridge {
    private const val CHANNEL_NAME = "mithka/error_logs"
    private const val MAX_DETAIL_CHARS = 32_768
    private const val MAX_SUMMARY_CHARS = 512
    private const val MAX_TRACE_BYTES = 64 * 1024
    private const val MAX_NATIVE_FILE_BYTES = 512 * 1024L

    private val uncaughtInstalled = AtomicBoolean(false)
    private val fileLock = Any()

    fun attach(context: Context, messenger: BinaryMessenger) {
        val appContext = context.applicationContext
        installUncaughtHandler(appContext)
        val mainHandler = Handler(Looper.getMainLooper())
        MethodChannel(messenger, CHANNEL_NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "readNativeLogs" -> runAsync(mainHandler, result, emptyList<HashMap<String, Any>>()) {
                    readNativeLogs(appContext)
                }
                "readExitLogs" -> {
                    if (Build.VERSION.SDK_INT < 30) {
                        result.success(emptyList<HashMap<String, Any>>())
                    } else {
                        runAsync(mainHandler, result, emptyList<HashMap<String, Any>>()) {
                            readExitLogs(appContext)
                        }
                    }
                }
                "clearNativeLogs" -> runAsync(mainHandler, result, null) {
                    synchronized(fileLock) {
                        runCatching { nativeFile(appContext).delete() }
                    }
                    null
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun runAsync(
        mainHandler: Handler,
        result: MethodChannel.Result,
        fallback: Any?,
        work: () -> Any?,
    ) {
        Thread {
            val value = try {
                work()
            } catch (_: Throwable) {
                fallback
            }
            mainHandler.post { result.success(value) }
        }.start()
    }

    private fun installUncaughtHandler(appContext: Context) {
        if (!uncaughtInstalled.compareAndSet(false, true)) return
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                val now = System.currentTimeMillis()
                val summary = cap(
                    error.javaClass.simpleName + ": " + (error.localizedMessage ?: ""),
                    MAX_SUMMARY_CHARS,
                )
                val details = try {
                    val writer = StringWriter()
                    val printWriter = PrintWriter(writer)
                    error.printStackTrace(printWriter)
                    printWriter.flush()
                    cap(writer.toString(), MAX_DETAIL_CHARS)
                } catch (_: Throwable) {
                    ""
                }
                val json = JSONObject()
                    .put("id", "jvm-${now}-${thread.id}")
                    .put("timestamp", now)
                    .put("source", "android_uncaught")
                    .put("reason", "jvm_uncaught")
                    .put("summary", summary)
                    .put("details", details)
                    .toString()
                appendLineCapped(appContext, json)
            } catch (_: Throwable) {
            } finally {
                try {
                    previous?.uncaughtException(thread, error)
                } catch (_: Throwable) {
                    // Fall through to process termination below.
                }
                // Never leave a dying process alive if there was no previous
                // handler or it returned without terminating.
                Process.killProcess(Process.myPid())
            }
        }
    }

    private fun nativeFile(context: Context): File =
        File(File(context.filesDir, "error_logs"), "native_crashes.jsonl")

    private fun appendLineCapped(context: Context, line: String) {
        val file = nativeFile(context)
        synchronized(fileLock) {
            runCatching {
                file.parentFile?.mkdirs()
                if (file.exists() && file.length() > MAX_NATIVE_FILE_BYTES) {
                    val lines = file.readLines(Charsets.UTF_8)
                    val keep = if (lines.size > 1) lines.drop(lines.size / 2) else emptyList()
                    val tmp = File(file.parentFile, file.name + ".tmp")
                    val body = if (keep.isEmpty()) "" else keep.joinToString("\n") + "\n"
                    tmp.writeText(body, Charsets.UTF_8)
                    if (!tmp.renameTo(file)) {
                        file.writeText(body, Charsets.UTF_8)
                        tmp.delete()
                    }
                }
                file.appendText(line + "\n", Charsets.UTF_8)
            }
        }
    }

    private fun readNativeLogs(context: Context): ArrayList<HashMap<String, Any>> {
        val out = ArrayList<HashMap<String, Any>>()
        val file = nativeFile(context)
        if (!file.exists()) return out
        val lines = synchronized(fileLock) {
            runCatching { file.readLines(Charsets.UTF_8) }.getOrDefault(emptyList())
        }
        for (line in lines) {
            if (line.isBlank()) continue
            try {
                val obj = JSONObject(line)
                val map = HashMap<String, Any>()
                map["id"] = obj.optString("id", "")
                map["timestamp"] = obj.optLong("timestamp", 0L)
                map["summary"] = obj.optString("summary", "")
                map["details"] = obj.optString("details", "")
                map["source"] = "android_uncaught"
                out.add(map)
            } catch (_: Throwable) {
                // Skip malformed line.
            }
        }
        return out
    }

    @TargetApi(30)
    private fun readExitLogs(context: Context): ArrayList<HashMap<String, Any>> {
        val out = ArrayList<HashMap<String, Any>>()
        try {
            val manager = context.getSystemService(ActivityManager::class.java) ?: return out
            val infos = manager.getHistoricalProcessExitReasons(null, 0, 64)
            for (item in infos) {
                try {
                    val reason = when (item.reason) {
                        ApplicationExitInfo.REASON_CRASH -> "java_crash"
                        ApplicationExitInfo.REASON_CRASH_NATIVE -> "native_crash"
                        ApplicationExitInfo.REASON_ANR -> "anr"
                        ApplicationExitInfo.REASON_LOW_MEMORY -> "low_memory"
                        else -> null
                    } ?: continue
                    val trace = try {
                        item.traceInputStream?.use { input -> readBoundedUtf8(input) } ?: ""
                    } catch (_: Throwable) {
                        ""
                    }
                    val map = HashMap<String, Any>()
                    map["id"] = "android-exit-${item.timestamp}-${item.pid}"
                    map["timestamp"] = item.timestamp
                    map["source"] = "android_exit"
                    map["reason"] = reason
                    map["description"] = item.description ?: ""
                    map["trace"] = trace
                    out.add(map)
                } catch (_: Throwable) {
                    // Skip unreadable entry, keep the rest.
                }
            }
        } catch (_: Throwable) {
            // System service unavailable: return partial list.
        }
        return out
    }

    private fun readBoundedUtf8(input: InputStream): String {
        val buffer = ByteArray(4096)
        val out = ByteArrayOutputStream()
        var remaining = MAX_TRACE_BYTES
        while (remaining > 0) {
            val read = input.read(buffer, 0, minOf(buffer.size, remaining))
            if (read <= 0) break
            out.write(buffer, 0, read)
            remaining -= read
        }
        return out.toString(Charsets.UTF_8.name())
    }

    private fun cap(text: String, maxChars: Int): String =
        if (text.length <= maxChars) text else text.substring(0, maxChars)
}
