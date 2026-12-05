package my.nurzaly.fbdownloader

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

enum class Quality(val label: String) {
    HD("Video HD"),
    SD("Video SD"),
    AUDIO("Audio MP3"),
}

enum class Platform(val label: String, val color: Long) {
    FACEBOOK("Facebook", 0xFF1877F2),
    TIKTOK("TikTok", 0xFF25F4EE),
    YOUTUBE("YouTube", 0xFFFF0000),
    INSTAGRAM("Instagram", 0xFFC13584),
    OTHER("Laman lain", 0xFF78909C);

    companion object {
        /** Kenal pasti platform dari link; null jika tiada link. */
        fun detect(text: String): Platform? {
            val url = DownloadViewModel.extractUrl(text) ?: return null
            val host = runCatching { java.net.URI(url).host.orEmpty().lowercase() }.getOrDefault("")
            fun matches(vararg domains: String) = domains.any { host == it || host.endsWith(".$it") }
            return when {
                matches("facebook.com", "fb.watch", "fb.com") -> FACEBOOK
                matches("tiktok.com") -> TIKTOK
                matches("youtube.com", "youtu.be") -> YOUTUBE
                matches("instagram.com") -> INSTAGRAM
                else -> OTHER
            }
        }
    }
}

data class UiState(
    val url: String = "",
    val quality: Quality = Quality.HD,
    val busy: Boolean = false,
    /** 0..1, atau null jika belum diketahui (indeterminate) */
    val progress: Float? = null,
    val status: String = "",
    val isError: Boolean = false,
    val lastFile: SavedFile? = null,
)

class DownloadViewModel(app: Application) : AndroidViewModel(app) {

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state.asStateFlow()

    private var processId: String? = null
    private var cancelled = false

    fun setUrl(value: String) = _state.update { it.copy(url = value) }

    fun setQuality(q: Quality) = _state.update { it.copy(quality = q) }

    /** Teks dari menu Share biasanya ada ayat + link; ambil link sahaja. */
    fun onSharedText(text: String) {
        val url = extractUrl(text) ?: text.trim()
        _state.update { it.copy(url = url, status = "Link diterima. Tekan Muat turun.", isError = false) }
    }

    fun download() {
        val current = _state.value
        if (current.busy) return
        val url = extractUrl(current.url)
        if (url == null) {
            _state.update { it.copy(status = "Link tidak sah. Pastikan bermula dengan https://", isError = true) }
            return
        }

        cancelled = false
        val ctx = getApplication<Application>()
        val workDir = File(ctx.cacheDir, "dl/${System.currentTimeMillis()}").apply { mkdirs() }

        viewModelScope.launch {
            try {
                _state.update {
                    it.copy(busy = true, progress = null, isError = false,
                        status = "Menyediakan enjin… (kali pertama ambil masa)")
                }
                Engine.ensureReady(ctx)

                val request = YoutubeDLRequest(url).apply {
                    addOption("-o", workDir.absolutePath + "/%(title).60B_%(id)s.%(ext)s")
                    addOption("--no-mtime")
                    addOption("--no-cache-dir")
                    when (current.quality) {
                        Quality.HD -> {
                            addOption("-f", "bv*[ext=mp4]+ba[ext=m4a]/bv*+ba/b")
                            addOption("--merge-output-format", "mp4")
                        }
                        Quality.SD -> {
                            addOption("-f", "b[height<=480][ext=mp4]/bv*[height<=480]+ba/b[height<=480]/w")
                            addOption("--merge-output-format", "mp4")
                        }
                        Quality.AUDIO -> {
                            addOption("-x")
                            addOption("--audio-format", "mp3")
                            addOption("--audio-quality", "0")
                        }
                    }
                }

                val id = "dl-${System.currentTimeMillis()}"
                processId = id
                _state.update { it.copy(status = "Mencari video…") }

                withContext(Dispatchers.IO) {
                    YoutubeDL.getInstance().execute(request, processId = id, callback = { progress, eta, _ ->
                        if (progress >= 0f) {
                            val etaText = if (eta > 0) " • baki ${eta}s" else ""
                            _state.update {
                                it.copy(progress = progress / 100f,
                                    status = "Memuat turun… ${progress.toInt()}%$etaText")
                            }
                        }
                    })
                }

                _state.update { it.copy(progress = null, status = "Menyimpan…") }
                val outputs = workDir.listFiles().orEmpty()
                    .filter { it.isFile && !it.name.endsWith(".part") && !it.name.endsWith(".ytdl") }
                    .sortedBy { it.lastModified() }
                if (outputs.isEmpty()) error("Tiada fail dihasilkan")

                var last: SavedFile? = null
                for (f in outputs) last = Storage.save(ctx, f)

                val msg = if (outputs.size > 1) "Siap! ${outputs.size} fail disimpan." else "Siap!"
                _state.update {
                    it.copy(busy = false, progress = null, status = msg, isError = false, lastFile = last)
                }
            } catch (e: Throwable) {
                val msg = if (cancelled) "Muat turun dibatalkan." else friendlyError(e)
                _state.update { it.copy(busy = false, progress = null, status = msg, isError = !cancelled) }
            } finally {
                processId = null
                workDir.deleteRecursively()
            }
        }
    }

    fun cancel() {
        val id = processId ?: return
        cancelled = true
        runCatching { YoutubeDL.getInstance().destroyProcessById(id) }
    }

    /** Laman video kerap tukar sistem; kemas kini yt-dlp tanpa perlu install APK baharu. */
    fun updateEngine() {
        if (_state.value.busy) return
        val ctx = getApplication<Application>()
        viewModelScope.launch {
            _state.update { it.copy(busy = true, progress = null, isError = false, status = "Mengemas kini enjin…") }
            try {
                Engine.ensureReady(ctx)
                val result = withContext(Dispatchers.IO) {
                    YoutubeDL.getInstance().updateYoutubeDL(ctx)
                }
                val msg = when (result?.name) {
                    "DONE" -> "Enjin berjaya dikemas kini."
                    "ALREADY_UP_TO_DATE" -> "Enjin sudah versi terkini."
                    else -> "Kemas kini selesai."
                }
                _state.update { it.copy(busy = false, status = msg) }
            } catch (e: Throwable) {
                _state.update {
                    it.copy(busy = false, isError = true,
                        status = "Gagal kemas kini enjin: ${e.message?.take(200) ?: "ralat tidak diketahui"}")
                }
            }
        }
    }

    private fun friendlyError(e: Throwable): String {
        val raw = e.message.orEmpty()
        val lower = raw.lowercase()
        return when {
            "unable to resolve host" in lower || "network is unreachable" in lower || "timed out" in lower ->
                "Tiada sambungan internet atau rangkaian lemah. Cuba lagi."
            "login" in lower || "logged-in" in lower || "cookies" in lower || "private" in lower ->
                "Video ini private atau perlu login. Hanya video public boleh dimuat turun."
            "unsupported url" in lower ->
                "Link tidak disokong. Pastikan ia link video yang betul."
            "cannot parse data" in lower || "unable to extract" in lower || "no video formats" in lower ->
                "Gagal baca video. Laman itu mungkin buat perubahan — tekan \"Kemas kini enjin\" dan cuba lagi."
            else -> {
                val line = raw.lineSequence().lastOrNull { it.isNotBlank() }?.take(250)
                "Gagal: ${line ?: e.javaClass.simpleName}"
            }
        }
    }

    companion object {
        private val urlRegex = Regex("""https?://\S+""")

        fun extractUrl(text: String): String? =
            urlRegex.find(text)?.value?.trimEnd(')', ']', '.', ',', '"', '\'')
    }
}
