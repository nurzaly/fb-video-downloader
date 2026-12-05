package my.nurzaly.fbdownloader

import android.app.Application
import android.content.Context
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class App : Application()

/**
 * Enjin muat turun (yt-dlp + Python + FFmpeg yang di-bundle).
 * Kali pertama dibuka, library akan ekstrak fail Python — ambil beberapa saat.
 */
object Engine {
    private val lock = Mutex()

    @Volatile
    private var ready = false

    suspend fun ensureReady(context: Context) = lock.withLock {
        if (ready) return@withLock
        withContext(Dispatchers.IO) {
            val appContext = context.applicationContext
            YoutubeDL.getInstance().init(appContext)
            FFmpeg.getInstance().init(appContext)
        }
        ready = true
    }
}
