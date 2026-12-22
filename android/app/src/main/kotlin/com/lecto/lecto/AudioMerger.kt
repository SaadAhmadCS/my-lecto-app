package com.lecto.lecto

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer

/**
 * Puts sound into a single .m4a.
 *
 * Used twice. While recording, a part is written as plain AAC, which is whole at
 * every moment but opens in few apps, and is turned into an .m4a once it is
 * done. For sharing, a lecture's parts are joined: AI apps take a limited number
 * of files per chat (Gemini takes 10) and drop the rest without a word.
 *
 * The sound is copied across as it is. Every part of a recording was made with
 * the same settings, so nothing has to be decoded, which keeps this quick and
 * loses nothing.
 */
object AudioMerger {

    /** Bytes read at a time. Comfortably larger than any AAC frame. */
    private const val BUFFER_SIZE = 1 shl 20

    /**
     * Join [inputPaths], in order, into [outputPath].
     *
     * Returns how many of them could not be read all the way. One damaged part
     * used to fail the whole lecture; the others are still worth having. Throws
     * when nothing at all could be read, or the result could not be written.
     */
    fun merge(inputPaths: List<String>, outputPath: String): Int {
        require(inputPaths.isNotEmpty()) { "No audio to merge" }

        val output = File(outputPath)
        output.parentFile?.mkdirs()
        if (output.exists()) output.delete()

        val muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val buffer = ByteBuffer.allocate(BUFFER_SIZE)
        val info = MediaCodec.BufferInfo()

        var track = -1
        var started = false
        var skipped = 0
        // Each part starts at zero, so every one is moved to after the last.
        var offsetUs = 0L

        try {
            for (path in inputPaths) {
                val extractor = MediaExtractor()
                try {
                    val format = open(extractor, path)
                    if (format == null) {
                        skipped++
                        continue
                    }
                    if (!started) {
                        track = muxer.addTrack(format)
                        muxer.start()
                        started = true
                    }

                    var lastUs = -1L
                    var damaged = false
                    while (true) {
                        // A read that fails ends this part; a write that fails
                        // ends everything, because the result is what is broken.
                        val size = try {
                            extractor.readSampleData(buffer, 0)
                        } catch (e: Exception) {
                            damaged = true
                            -1
                        }
                        if (size < 0) break

                        info.set(0, size, offsetUs + extractor.sampleTime, extractor.sampleFlags)
                        muxer.writeSampleData(track, buffer, info)
                        lastUs = extractor.sampleTime

                        val more = try {
                            extractor.advance()
                        } catch (e: Exception) {
                            damaged = true
                            false
                        }
                        if (!more) break
                    }

                    // The next part starts after this one's last sample. Without
                    // this each would be written over the first, and the result
                    // would say it lasts as long as one part.
                    if (lastUs >= 0) offsetUs += lastUs + frameUs(format)
                    if (damaged || lastUs < 0) skipped++
                } finally {
                    extractor.release()
                }
            }

            if (!started) throw IllegalStateException("No audio track found to merge")
            muxer.stop()
        } catch (e: Exception) {
            runCatching { muxer.release() }
            output.delete()
            throw e
        }

        muxer.release()
        return skipped
    }

    /** How long the sound in [path] lasts, or null when it cannot be played. */
    fun lengthMs(path: String): Long? {
        val extractor = MediaExtractor()
        return try {
            val format = open(extractor, path) ?: return null
            // At least one piece of it has to be there: the header of a file cut
            // off half way can promise sound that never came.
            if (extractor.readSampleData(ByteBuffer.allocate(BUFFER_SIZE), 0) < 0) return null
            val us = if (format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
            (us / 1000).takeIf { it > 0 }
        } catch (e: Exception) {
            null
        } finally {
            extractor.release()
        }
    }

    /** Point [extractor] at the sound in [path]; null when there is none. */
    private fun open(extractor: MediaExtractor, path: String): MediaFormat? {
        val file = File(path)
        if (!file.exists() || file.length() == 0L) return null
        return try {
            extractor.setDataSource(path)
            val index = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it)
                    .getString(MediaFormat.KEY_MIME)
                    ?.startsWith("audio/") == true
            } ?: return null
            extractor.selectTrack(index)
            extractor.getTrackFormat(index)
        } catch (e: Exception) {
            null
        }
    }

    /** How long one encoded piece of sound lasts: 1024 samples of it. */
    private fun frameUs(format: MediaFormat): Long {
        val rate = runCatching { format.getInteger(MediaFormat.KEY_SAMPLE_RATE) }
            .getOrDefault(44100)
        return 1_024_000_000L / rate
    }
}
