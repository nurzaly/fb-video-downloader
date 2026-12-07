#!/usr/bin/env bash
# =============================================================================
#  Ujian hosting untuk web app Video Downloader
#  Semak sama ada server boleh jalankan yt-dlp + FFmpeg, dan sama ada PHP
#  dibenarkan memanggil program luar (proc_open / exec).
#
#  Cara guna (melalui SSH):
#    bash ujian-hosting.sh                      # ujian asas
#    bash ujian-hosting.sh "LINK_VIDEO_FB"      # + ujian muat turun link sebenar
#    WEBDIR=~/public_html bash ujian-hosting.sh # + ujian PHP dari web
#
#  Semua fail diletak dalam ~/ytdlp-test. Untuk buang semua: rm -rf ~/ytdlp-test
# =============================================================================
set -u

URL="${1:-}"
case "$URL" in http://*|https://*) ;; *) URL="" ;; esac
WEBDIR="${WEBDIR:-}"
BASE="$HOME/ytdlp-test"
BIN="$BASE/bin"
mkdir -p "$BIN" "$BASE/tmp" "$BASE/dl"
export TMPDIR="$BASE/tmp"   # /tmp kadang-kadang 'noexec' di shared hosting
export PATH="$BIN:$PATH"
cd "$BASE" || exit 1

REPORT="$BASE/laporan.txt"
exec > >(tee "$REPORT") 2>&1

PASS=0; FAIL=0; WARN=0
ok()   { echo "  [LULUS]  $*"; PASS=$((PASS+1)); }
bad()  { echo "  [GAGAL]  $*"; FAIL=$((FAIL+1)); }
warn() { echo "  [AMARAN] $*"; WARN=$((WARN+1)); }
info() { echo "  [INFO]   $*"; }
have() { command -v "$1" >/dev/null 2>&1; }

echo "=============================================="
echo " UJIAN HOSTING — Video Downloader"
echo " $(date '+%Y-%m-%d %H:%M:%S')  |  $(hostname)"
echo "=============================================="

# -----------------------------------------------------------------------------
echo; echo "== 1. Maklumat sistem =="
ARCH="$(uname -m)"
info "OS: $(uname -sr)  |  CPU: $ARCH  |  Bil. core: $(nproc 2>/dev/null || echo '?')"
if have ldd; then info "glibc: $(ldd --version 2>&1 | head -1)"; fi
info "Ruang disk (home): $(df -h "$HOME" 2>/dev/null | awk 'NR==2{print $4" kosong daripada "$2}')"
have quota && info "Kuota: $(quota -s 2>/dev/null | tail -1 | xargs)"
info "Had CPU per proses (ulimit -t): $(ulimit -t)  |  Had memori (ulimit -v): $(ulimit -v)"
have php     && info "PHP CLI: $(php -r 'echo PHP_VERSION;' 2>/dev/null)"
have python3 && info "Python3: $(python3 --version 2>&1)" || info "Python3: tiada"
have curl || { bad "curl tiada — tidak boleh teruskan"; exit 1; }

# -----------------------------------------------------------------------------
echo; echo "== 2. Pasang yt-dlp (binary standalone, tanpa Python) =="
case "$ARCH" in
  x86_64)  YT_ASSET="yt-dlp_linux";         FF_ASSET="ffmpeg-master-latest-linux64-gpl" ;;
  aarch64) YT_ASSET="yt-dlp_linux_aarch64"; FF_ASSET="ffmpeg-master-latest-linuxarm64-gpl" ;;
  *)       YT_ASSET=""; FF_ASSET="" ;;
esac

YTDLP=""
if [ -n "$YT_ASSET" ]; then
  if curl -fsSL --max-time 120 -o "$BIN/yt-dlp" \
      "https://github.com/yt-dlp/yt-dlp/releases/latest/download/$YT_ASSET"; then
    chmod +x "$BIN/yt-dlp"
    if V="$("$BIN/yt-dlp" --version 2>&1)"; then
      ok "yt-dlp berjalan (versi $V)"
      YTDLP="$BIN/yt-dlp"
    else
      bad "yt-dlp dimuat turun tetapi tidak boleh dijalankan: $(echo "$V" | tail -1)"
      mount 2>/dev/null | grep -E " $HOME| /home" | grep -q noexec && \
        warn "Folder home dilekap 'noexec' — binary tidak dibenarkan berjalan"
    fi
  else
    bad "Tidak dapat muat turun yt-dlp dari GitHub (sambungan keluar disekat?)"
  fi
else
  warn "Seni bina CPU '$ARCH' tiada binary standalone"
fi

# Pilihan kedua: versi zipapp (perlukan Python 3.9+)
if [ -z "$YTDLP" ] && have python3; then
  info "Cuba versi Python (zipapp)…"
  if curl -fsSL --max-time 120 -o "$BIN/yt-dlp.pyz" \
      "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp" && \
     V="$(python3 "$BIN/yt-dlp.pyz" --version 2>&1)"; then
    ok "yt-dlp (Python) berjalan (versi $V)"
    printf '#!/bin/sh\nexec python3 "%s" "$@"\n' "$BIN/yt-dlp.pyz" > "$BIN/yt-dlp"
    chmod +x "$BIN/yt-dlp"; YTDLP="$BIN/yt-dlp"
  else
    bad "yt-dlp versi Python juga gagal: $(echo "${V:-}" | tail -1)"
  fi
fi

# -----------------------------------------------------------------------------
echo; echo "== 3. Pasang FFmpeg (untuk gabung video + audio HD, tukar ke MP3) =="
FFMPEG_OK=0
if have ffmpeg; then
  ok "FFmpeg sistem sudah ada: $(ffmpeg -version 2>&1 | head -1 | cut -c1-60)"; FFMPEG_OK=1
elif [ -n "$FF_ASSET" ]; then
  EXTRACTED=0
  if ! curl -fsSL --max-time 600 -o "$BASE/tmp/ff.tar.xz" \
      "https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest/$FF_ASSET.tar.xz"; then
    bad "Tidak dapat muat turun FFmpeg dari GitHub"
  elif tar -xJf "$BASE/tmp/ff.tar.xz" -C "$BASE/tmp" 2>/dev/null; then
    EXTRACTED=1
  elif have python3 && python3 -c 'import sys,tarfile; tarfile.open(sys.argv[1]).extractall(sys.argv[2])' \
         "$BASE/tmp/ff.tar.xz" "$BASE/tmp" 2>/dev/null; then
    info "tar tiada sokongan xz — diekstrak menggunakan Python"
    EXTRACTED=1
  else
    bad "FFmpeg dimuat turun tetapi tidak dapat diekstrak (tiada xz)"
  fi
  if [ "$EXTRACTED" = 1 ]; then
    cp "$BASE/tmp/$FF_ASSET/bin/ffmpeg" "$BASE/tmp/$FF_ASSET/bin/ffprobe" "$BIN/" && chmod +x "$BIN/ffmpeg" "$BIN/ffprobe"
    rm -rf "$BASE/tmp/ff.tar.xz" "$BASE/tmp/$FF_ASSET"
    if "$BIN/ffmpeg" -version >/dev/null 2>&1; then
      ok "FFmpeg berjalan: $("$BIN/ffmpeg" -version 2>&1 | head -1 | cut -c1-60)"; FFMPEG_OK=1
    else
      bad "FFmpeg dimuat turun tetapi tidak boleh dijalankan"
    fi
  fi
  rm -f "$BASE/tmp/ff.tar.xz"
fi

# -----------------------------------------------------------------------------
echo; echo "== 4. Ujian sambungan ke laman video =="
if [ -n "$YTDLP" ]; then
  test_site() { # $1=label $2=url $3=1 jika kegagalan hanya amaran
    local out
    if out="$(timeout 90 "$YTDLP" --no-warnings --simulate --no-playlist \
              --print '%(extractor)s | %(title).50s | %(duration)ss' "$2" 2>&1)"; then
      ok "$1: $(echo "$out" | tail -1)"
    else
      local msg; msg="$1: $(echo "$out" | grep -i error | tail -1 | cut -c1-160)"
      if [ "${3:-0}" = 1 ]; then warn "$msg"; else bad "$msg"; fi
    fi
  }
  # Video ujian rasmi yt-dlp (pendek, untuk tujuan ujian)
  test_site "YouTube" "https://www.youtube.com/watch?v=jNQXAC9IVRw" 1
  if [ -n "$URL" ]; then
    test_site "Link awak" "$URL"
  else
    warn "Tiada link video diberi — jalankan semula dengan link sebenar: bash ujian-hosting.sh \"https://...\""
  fi
else
  warn "Langkau — yt-dlp tidak berjalan"
fi

# -----------------------------------------------------------------------------
echo; echo "== 5. Ujian muat turun sebenar (had 50MB, fail dipadam selepas ujian) =="
if [ -n "$YTDLP" ] && [ -z "$URL" ]; then
  warn "Langkau — tiada link video diberi"
elif [ -n "$YTDLP" ]; then
  DL_URL="$URL"
  FMT="b"; [ "$FFMPEG_OK" = 1 ] && FMT="bv*[height<=720]+ba/b[height<=720]/b"
  START=$(date +%s)
  if out="$(timeout 300 "$YTDLP" --no-warnings --no-playlist --max-filesize 50M \
            -f "$FMT" --merge-output-format mp4 -o "$BASE/dl/%(id)s.%(ext)s" "$DL_URL" 2>&1)"; then
    F="$(ls -1 "$BASE/dl" 2>/dev/null | head -1)"
    if [ -n "$F" ]; then
      ok "Berjaya: $F ($(du -h "$BASE/dl/$F" | cut -f1)) dalam $(( $(date +%s) - START ))s"
    else
      warn "Arahan selesai tetapi tiada fail (mungkin melebihi had 50MB)"
    fi
  else
    bad "Muat turun gagal: $(echo "$out" | grep -iE 'error|killed' | tail -1 | cut -c1-160)"
    echo "$out" | grep -qi killed && warn "Proses dibunuh — hosting mungkin hadkan CPU/memori"
  fi
  rm -rf "$BASE/dl"/*
else
  warn "Langkau — yt-dlp tidak berjalan"
fi

# -----------------------------------------------------------------------------
echo; echo "== 6. Kebenaran PHP (CLI) =="
if have php; then
  php -r '
    $df = array_map("trim", explode(",", (string) ini_get("disable_functions")));
    foreach (["proc_open","exec","shell_exec","popen"] as $f) {
      $ok = function_exists($f) && !in_array($f, $df, true);
      echo "  [" . ($ok ? "LULUS" : "GAGAL") . "]  " . str_pad($f, 11) . ($ok ? "dibenarkan" : "DISEKAT") . "\n";
    }
    echo "  [INFO]   max_execution_time=" . ini_get("max_execution_time") .
         "  memory_limit=" . ini_get("memory_limit") . "\n";
  '
  info "Nota: tetapan PHP untuk web kadang-kadang berbeza dari CLI — guna WEBDIR untuk semak"
else
  warn "PHP CLI tiada"
fi

# -----------------------------------------------------------------------------
if [ -n "$WEBDIR" ]; then
  echo; echo "== 7. Ujian PHP dari web =="
  if [ -d "$WEBDIR" ] && [ -w "$WEBDIR" ]; then
    NAME="ujian-$(head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n').php"
    cat > "$WEBDIR/$NAME" <<'PHP'
<?php
// Fail ujian sekali guna — memadam dirinya sendiri selepas dibuka.
header('Content-Type: text/plain; charset=utf-8');
echo "PHP " . PHP_VERSION . " (" . php_sapi_name() . ")\n\n";
$df = array_map('trim', explode(',', (string) ini_get('disable_functions')));
$can = function ($f) use ($df) { return function_exists($f) && !in_array($f, $df, true); };
foreach (['proc_open', 'exec', 'shell_exec', 'popen'] as $f) {
    echo str_pad($f, 12) . ': ' . ($can($f) ? 'DIBENARKAN' : 'DISEKAT') . "\n";
}
echo "max_execution_time: " . ini_get('max_execution_time') . "\n";
echo "memory_limit: " . ini_get('memory_limit') . "\n";
echo "open_basedir: " . (ini_get('open_basedir') ?: '(tiada)') . "\n\n";
if ($can('proc_open')) {
    $env = ['HOME' => '__HOME__', 'TMPDIR' => '__TMP__', 'PATH' => '__BIN__:/usr/bin:/bin'];
    $p = @proc_open(['__BIN__/yt-dlp', '--version'], [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes, null, $env);
    if (is_resource($p)) {
        $out = stream_get_contents($pipes[1]);
        $err = stream_get_contents($pipes[2]);
        $code = proc_close($p);
        echo "yt-dlp dari web: " . ($code === 0 ? "BERJAYA (versi " . trim($out) . ")" : "GAGAL (kod $code) " . trim($err)) . "\n";
    } else {
        echo "yt-dlp dari web: GAGAL (proc_open tidak dapat dijalankan)\n";
    }
}
@unlink(__FILE__);
echo "\nFail ujian ini telah dipadam.\n";
PHP
    sed -i "s|__HOME__|$HOME|g; s|__TMP__|$BASE/tmp|g; s|__BIN__|$BIN|g" "$WEBDIR/$NAME"
    chmod 644 "$WEBDIR/$NAME"
    ok "Fail ujian dicipta: $WEBDIR/$NAME"
    echo
    echo "  >>> Buka di browser:  https://DOMAIN-AWAK/$NAME"
    echo "  >>> (Gantikan DOMAIN-AWAK dengan domain bagi folder $WEBDIR)"
    echo "  >>> Fail akan memadam dirinya sendiri selepas dibuka sekali."
  else
    bad "WEBDIR '$WEBDIR' tiada atau tidak boleh ditulis"
  fi
fi

# -----------------------------------------------------------------------------
echo; echo "=============================================="
echo " KEPUTUSAN: $PASS lulus, $FAIL gagal, $WARN amaran"
echo "=============================================="
if [ -n "$YTDLP" ] && [ "$FFMPEG_OK" = 1 ] && [ "$FAIL" -eq 0 ]; then
  echo " ✅ Hosting ini NAMPAK SESUAI untuk web app Video Downloader."
elif [ -n "$YTDLP" ]; then
  echo " ⚠️  yt-dlp berjalan, tetapi ada isu. Semak baris [GAGAL] di atas."
else
  echo " ❌ yt-dlp tidak boleh berjalan di sini — cadangan: guna VPS."
fi
echo
echo " Laporan disimpan di: $REPORT"
echo " Untuk buang semua fail ujian: rm -rf $BASE"
