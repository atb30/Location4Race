package com.track4race.location4race

import android.content.Context
import android.media.MediaRecorder
import android.os.Build
import android.os.SystemClock
import java.io.File

/** Graba mensajes de voz cortos (AAC mono en m4a) para la dirección del equipo. */
class VoiceRecorder(private val context: Context) {
    private var recorder: MediaRecorder? = null
    private var file: File? = null
    private var startedAt = 0L

    val isRecording get() = recorder != null
    val seconds get() = if (recorder == null) 0 else ((SystemClock.elapsedRealtime() - startedAt) / 1000).toInt()

    fun start(): Boolean {
        if (recorder != null) return true
        val out = File(context.cacheDir, "voz-${System.currentTimeMillis()}.m4a")
        val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
        return runCatching {
            r.setAudioSource(MediaRecorder.AudioSource.MIC)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            r.setAudioChannels(1)
            r.setAudioSamplingRate(22_050)
            r.setAudioEncodingBitRate(32_000)
            r.setMaxDuration(MAX_SECONDS * 1000)
            r.setOutputFile(out.absolutePath)
            r.prepare()
            r.start()
            recorder = r
            file = out
            startedAt = SystemClock.elapsedRealtime()
            true
        }.getOrElse {
            runCatching { r.release() }
            out.delete()
            false
        }
    }

    /** Termina la grabación; null si fue demasiado corta o falló. */
    fun finish(): Pair<File, Double>? {
        val r = recorder ?: return null
        val out = file
        val duration = (SystemClock.elapsedRealtime() - startedAt) / 1000.0
        val ok = runCatching { r.stop() }.isSuccess
        runCatching { r.release() }
        recorder = null
        file = null
        if (!ok || out == null || duration < 0.7) { out?.delete(); return null }
        return out to duration
    }

    fun cancel() {
        val r = recorder ?: return
        runCatching { r.stop() }
        runCatching { r.release() }
        file?.delete()
        recorder = null
        file = null
    }

    companion object { const val MAX_SECONDS = 120 }
}
