package com.lecto.lecto

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.MediaStore
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * What Lecto asks of Android itself.
 *
 * Belongs to the app and not to an activity, because a recording can go on with
 * no activity open, and its parts still have to be finished.
 */
internal object LectoChannel {

    private const val NAME = "com.lecto.lecto/audio"

    // Copying a long lecture takes a second or two, which would freeze the
    // screen on the main thread. One at a time: they all write to storage.
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun attach(engine: FlutterEngine, context: Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, NAME)
            .setMethodCallHandler { call, result -> handle(context, call, result) }
    }

    private fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "mergeChunks" -> {
                val inputs = call.argument<List<String>>("inputs")
                val output = call.argument<String>("output")
                if (inputs.isNullOrEmpty() || output.isNullOrBlank()) {
                    return result.error("bad_args", "inputs and output are required", null)
                }
                inBackground(result, "merge_failed", "Could not merge the audio") {
                    mapOf("skipped" to AudioMerger.merge(inputs, output))
                }
            }

            "lengthOf" -> {
                val path = call.argument<String>("path")
                    ?: return result.error("bad_args", "path is required", null)
                inBackground(result, "probe_failed", "Could not read the audio") {
                    AudioMerger.lengthMs(path)
                }
            }

            "saveToDownloads" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val filename = call.argument<String>("filename")
                val mimeType = call.argument<String>("mimeType") ?: "application/pdf"
                if (bytes == null || filename.isNullOrBlank()) {
                    return result.error("bad_args", "bytes and filename are required", null)
                }
                // MediaStore's Downloads collection needs Android 10; older
                // phones share instead.
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    return result.success(false)
                }
                inBackground(result, "save_failed", "Could not save the file") {
                    saveToDownloads(context, bytes, filename, mimeType)
                    true
                }
            }

            "freeBytes" -> result.success(
                runCatching { StatFs(context.filesDir.path).availableBytes }.getOrNull(),
            )

            "recordingStarted" -> {
                // First, so that leaving the app in the same instant is safe.
                EngineKeeper.recording = true
                RecordingService.start(context, notice(call)) { result.success(it) }
            }

            "recordingNotice" -> {
                if (EngineKeeper.recording) RecordingService.update(notice(call))
                result.success(null)
            }

            // Asked by a newly started engine. Only another engine in this
            // process can be recording then, and its files are in use.
            "recordingElsewhere" -> result.success(EngineKeeper.recording)

            "recordingStopped" -> {
                EngineKeeper.recording = false
                RecordingService.stop()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    private fun notice(call: MethodCall) = RecordingService.Notice(
        title = call.argument<String>("title") ?: "Recording",
        text = call.argument<String>("text") ?: "",
        elapsedMs = call.argument<Number>("elapsedMs")?.toLong() ?: 0L,
        ticking = call.argument<Boolean>("ticking") ?: true,
    )

    private fun inBackground(
        result: MethodChannel.Result,
        code: String,
        message: String,
        work: () -> Any?,
    ) {
        worker.execute {
            val outcome = runCatching(work)
            main.post {
                outcome.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error(code, it.message ?: message, null) },
                )
            }
        }
    }

    /** Write [bytes] to Downloads through MediaStore, which needs no permission. */
    @android.annotation.TargetApi(Build.VERSION_CODES.Q)
    private fun saveToDownloads(
        context: Context,
        bytes: ByteArray,
        filename: String,
        mimeType: String,
    ) {
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, filename)
            put(MediaStore.Downloads.MIME_TYPE, mimeType)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Could not create the file in Downloads")

        try {
            resolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: throw IllegalStateException("Could not open the file for writing")
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }
}
