package com.comsats.rabta_offline

import android.content.Context
import android.content.Intent
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteOrder
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The mesh only runs while the app is in the foreground, so keep the screen awake.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rabta/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "openLocationSettings" -> {
                        startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                        result.success(null)
                    }
                    "networkState" -> result.success(networkState())
                    "copyAsset" -> {
                        val asset = call.argument<String>("asset")!!
                        val dest = call.argument<String>("dest")!!
                        runInBackground(result) { copyAsset(asset, dest) }
                    }
                    "decodeAudio" -> {
                        val path = call.argument<String>("path")!!
                        runInBackground(result) { decodeTo16kMonoPcm(path) }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /** Runs [block] off the main thread and returns its value to Dart. */
    private fun runInBackground(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val value = block()
                runOnUiThread { result.success(value) }
            } catch (e: Throwable) {
                runOnUiThread { result.error("native", e.message ?: e.toString(), null) }
            }
        }
    }

    /** Whether the phone is on a Wi-Fi network, and whether that network reaches the internet. */
    private fun networkState(): Map<String, Boolean> {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        var wifi = false
        var internet = false
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                wifi = true
                if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) internet = true
            }
        }
        return mapOf("wifi" to wifi, "internet" to internet)
    }

    /** Streams a Flutter asset to [dest] (via a temp file) without loading it into memory. */
    private fun copyAsset(asset: String, dest: String): Boolean {
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
        val out = File(dest)
        out.parentFile?.mkdirs()
        val tmp = File("$dest.tmp")
        assets.open(key).use { input ->
            tmp.outputStream().use { output -> input.copyTo(output, 256 * 1024) }
        }
        if (out.exists()) out.delete()
        return tmp.renameTo(out)
    }

    /** Decodes an m4a/AAC (or any Android-supported audio) file to 16 kHz mono 16-bit little-endian PCM. */
    private fun decodeTo16kMonoPcm(path: String): ByteArray {
        val extractor = MediaExtractor()
        extractor.setDataSource(path)
        var track = -1
        var format: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val f = extractor.getTrackFormat(i)
            if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                track = i
                format = f
                break
            }
        }
        if (track < 0 || format == null) {
            extractor.release()
            throw IllegalStateException("No audio track")
        }
        extractor.selectTrack(track)
        var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)

        val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(format, null, null, 0)
        codec.start()

        val pcm = ByteArrayOutputStream()
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var outputDone = false
        var idleLoops = 0
        try {
            while (!outputDone && idleLoops < 500) {
                var progressed = false
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(10_000)
                    if (index >= 0) {
                        val buffer = codec.getInputBuffer(index)!!
                        val size = extractor.readSampleData(buffer, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                        progressed = true
                    }
                }
                val out = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    out >= 0 -> {
                        val buffer = codec.getOutputBuffer(out)!!
                        val chunk = ByteArray(info.size)
                        buffer.position(info.offset)
                        buffer.get(chunk)
                        pcm.write(chunk)
                        codec.releaseOutputBuffer(out, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                        progressed = true
                    }
                    out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val f = codec.outputFormat
                        rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        progressed = true
                    }
                }
                idleLoops = if (progressed) 0 else idleLoops + 1
            }
        } finally {
            codec.stop()
            codec.release()
            extractor.release()
        }

        val shorts = java.nio.ByteBuffer.wrap(pcm.toByteArray()).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        val frames = shorts.remaining() / channels
        // Average the channels into mono.
        val mono = FloatArray(frames)
        for (f in 0 until frames) {
            var sum = 0
            for (c in 0 until channels) sum += shorts.get(f * channels + c).toInt()
            mono[f] = sum.toFloat() / channels
        }
        // Linear resample to 16 kHz.
        val targetRate = 16_000
        val outFrames = if (rate == targetRate) frames else (frames.toLong() * targetRate / rate).toInt()
        val result = java.nio.ByteBuffer.allocate(outFrames * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until outFrames) {
            val sample = if (rate == targetRate) {
                mono[i]
            } else {
                val pos = i.toDouble() * rate / targetRate
                val i0 = pos.toInt().coerceAtMost(frames - 1)
                val i1 = (i0 + 1).coerceAtMost(frames - 1)
                val frac = (pos - i0).toFloat()
                mono[i0] * (1 - frac) + mono[i1] * frac
            }
            result.putShort(sample.toInt().coerceIn(-32768, 32767).toShort())
        }
        return result.array()
    }
}
