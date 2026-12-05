# FB Downloader

App Android untuk muat turun video Facebook (public) — Kotlin + Jetpack Compose,
menggunakan [youtubedl-android](https://github.com/yausername/youtubedl-android) (yt-dlp + FFmpeg).

## Ciri-ciri
- Tampal link, atau **Share** terus dari app Facebook
- Pilihan **Video HD**, **Video SD**, atau **Audio MP3**
- Video disimpan ke `Movies/FB Downloader` (nampak dalam Galeri), audio ke `Music/FB Downloader`
- Butang **Kemas kini enjin** — kemas kini yt-dlp bila Facebook tukar sistem, tanpa install APK baharu
- Android 8.0 ke atas

## Build
Setiap push ke `main` akan build APK secara automatik melalui GitHub Actions.
APK boleh dimuat turun dari halaman **Releases**:
- `arm64` — kebanyakan telefon
- `armv7` — telefon lama 32-bit

Tandatangan APK diambil dari GitHub Secrets (`KEYSTORE_BASE64`, `SIGNING_STORE_PASSWORD`,
`SIGNING_KEY_ALIAS`, `SIGNING_KEY_PASSWORD`). Tanpa secrets, APK ditandatangan dengan debug key.

## Nota
- Hanya video **public** disokong. Video private/kumpulan tertutup perlukan login.
- Muat turun hanya video anda sendiri atau yang mendapat izin pemilik.
- Jangan terbitkan di Google Play — polisi Play tidak membenarkan app jenis ini.
- Lesen library youtubedl-android: GPL-3.0.
