#!/bin/bash
# VideoM4 - Generador de aplicación autocontenida para macOS Apple Silicon.
# Descarga componentes solo de sus proyectos oficiales y del servicio de compilación
# FFmpeg para macOS de Martin Riedl. No instala programas en el sistema.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

fail() {
    printf '\n\033[31mERROR: %s\033[0m\n' "$1" >&2
    printf 'No se ha instalado ni modificado nada en el sistema.\n' >&2
    exit 1
}

printf '\n====================================================\n'
printf ' VideoM4 - Construcción local para Mac Apple Silicon\n'
printf '====================================================\n\n'

[[ "$(uname -s)" == "Darwin" ]] || fail "Este constructor debe abrirse en macOS."
[[ "$(uname -m)" == "arm64" ]] || fail "Este kit está preparado para Apple Silicon (M1/M2/M3/M4)."
command -v xcrun >/dev/null 2>&1 || fail "Se necesitan las herramientas de desarrollo de Apple (xcode-select --install)."
xcrun --find swiftc >/dev/null 2>&1 || fail "Swift no está disponible. Ejecuta xcode-select --install una sola vez."
command -v curl >/dev/null 2>&1 || fail "Falta curl, integrado normalmente en macOS."
command -v unzip >/dev/null 2>&1 || fail "Falta unzip, integrado normalmente en macOS."

WORK="$(mktemp -d "${TMPDIR:-/tmp}/videom4-build.XXXXXXXX")"
trap 'rm -rf "$WORK"' EXIT
STAGING="$WORK/VideoM4.app"
MACOS="$STAGING/Contents/MacOS"
RES="$STAGING/Contents/Resources"
BIN="$RES/bin"
mkdir -p "$MACOS" "$BIN"

fetch() {
    local from="$1" to="$2"
    printf 'Descargando %s…\n' "$(basename "$to")"
    curl --fail --location --show-error --silent --retry 3 --connect-timeout 25 \
         --proto '=https' --tlsv1.2 --output "$to" "$from" || fail "Falló la descarga de $(basename "$to"). Revisa tu conexión."
    [[ -s "$to" ]] || fail "El archivo descargado está vacío: $(basename "$to")"
}

check_sha256() {
    local target="$1" expected="$2" actual
    actual="$(shasum -a 256 "$target" | awk '{print $1}')"
    [[ "$(printf %s "$actual" | tr "[:upper:]" "[:lower:]")" == "$(printf %s "$expected" | tr "[:upper:]" "[:lower:]")" ]] || fail "La suma SHA-256 no coincide: $(basename "$target"). Descarga descartada."
    printf 'Integridad SHA-256: correcta (%s).\n' "$(basename "$target")"
}

check_sha256_file() {
    local target="$1" sumfile="$2" expected
    expected="$(awk 'NR==1 {print $1}' "$sumfile" | tr -cd 'a-fA-F0-9')"
    [[ "${#expected}" == "64" ]] || fail "Checksum inválido: $(basename "$sumfile")."
    check_sha256 "$target" "$expected"
}

printf '[1/5] Motor de descarga yt-dlp (publicación oficial)\n'
YTDLP_BASE='https://github.com/yt-dlp/yt-dlp/releases/download/2026.10.26'
fetch "$YTDLP_BASE/yt-dlp_macos" "$BIN/yt-dlp"
fetch "$YTDLP_BASE/SHA2-256SUMS" "$WORK/yt-dlp.SHA2-256SUMS"
YTDLP_SHA="$(awk '$2 == "yt-dlp_macos" || $2 == "*yt-dlp_macos" {print $1; exit}' "$WORK/yt-dlp.SHA2-256SUMS")"
[[ "${#YTDLP_SHA}" == "64" ]] || fail "No se pudo verificar el archivo yt-dlp oficial."
check_sha256 "$BIN/yt-dlp" "$YTDLP_SHA"

printf '\n[2/5] Motor JavaScript Deno (publicación oficial)\n'
DENO_ARCHIVE="$WORK/deno-aarch64-apple-darwin.zip"
fetch 'https://github.com/denoland/deno/releases/download/v2.9.8/deno-aarch64-apple-darwin.zip' "$DENO_ARCHIVE"
# Suma del archivo oficial v2.9.8, publicada también por JuliaBinaryWrappers/Deno_jll.jl.
check_sha256 "$DENO_ARCHIVE" '9f0bf660393da2eaff044cdc7444cb08c73f235849b61d224d825a194ce7c98e'
mkdir -p "$WORK/deno-unpacked"
unzip -q "$DENO_ARCHIVE" -d "$WORK/deno-unpacked" || fail "El ZIP de Deno está dañado."
DENO_SOURCE="$(find "$WORK/deno-unpacked" -type f -name deno -print -quit)"
[[ -n "$DENO_SOURCE" ]] || fail "No se encuentra el ejecutable de Deno."
cp "$DENO_SOURCE" "$BIN/deno"

printf '\n[3/5] FFmpeg / FFprobe ARM64 (Martin Riedl, publicación 9.1)\n'
FFMPEG_BASE='https://ffmpeg.martin-riedl.de/download/macos/arm64/1795207104_9.1'
for NAME in ffmpeg ffprobe; do
    fetch "$FFMPEG_BASE/$NAME.zip" "$WORK/$NAME.zip"
    fetch "$FFMPEG_BASE/$NAME.zip.sha256" "$WORK/$NAME.zip.sha256"
    check_sha256_file "$WORK/$NAME.zip" "$WORK/$NAME.zip.sha256"
    mkdir -p "$WORK/$NAME-unpacked"
    unzip -q "$WORK/$NAME.zip" -d "$WORK/$NAME-unpacked" || fail "El ZIP de $NAME está dañado."
    SOURCE="$(find "$WORK/$NAME-unpacked" -type f -name "$NAME" -print -quit)"
    [[ -n "$SOURCE" ]] || fail "No se encuentra el ejecutable de $NAME."
    cp "$SOURCE" "$BIN/$NAME"
done
chmod 755 "$BIN/yt-dlp" "$BIN/deno" "$BIN/ffmpeg" "$BIN/ffprobe"

printf '\n[4/5] Compilando interfaz macOS nativa (SwiftUI)…\n'
xcrun swiftc -O -parse-as-library -target arm64-apple-macos13.0 \
    -framework SwiftUI -framework AppKit -framework Foundation \
    "$ROOT/Codigo/VideoM4.swift" -o "$MACOS/VideoM4" || fail "Error de compilación Swift. Consulta los mensajes anteriores."
chmod 755 "$MACOS/VideoM4"

cat > "$STAGING/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>es</string>
  <key>CFBundleExecutable</key><string>VideoM4</string>
  <key>CFBundleIdentifier</key><string>cl.quintafotografica.videom4</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>VideoM4</string>
  <key>CFBundleDisplayName</key><string>VideoM4</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.video</string>
</dict>
</plist>
PLIST

ICON_PNG="$ROOT/Recursos/Icono_VideoM4_1024.png"
if [[ -f "$ICON_PNG" ]]; then
    ICONSET="$WORK/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for SIZE in 16 32 128 256 512; do
        sips -z "$SIZE" "$SIZE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}.png" >/dev/null
        DOUBLE=$(( SIZE * 2 ))
        sips -z "$DOUBLE" "$DOUBLE" "$ICON_PNG" --out "$ICONSET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$RES/AppIcon.icns" || printf 'Advertencia: no se pudo añadir el icono personalizado.\n'
fi
cp "$ROOT/LICENCIAS_Y_FUENTES.txt" "$RES/LICENCIAS_Y_FUENTES.txt"

printf '\n[5/5] Firmando localmente el paquete…\n'
# Firma ad-hoc local: integra los motores en una sola .app, sin certificado de desarrollador.
# No equivale a la firma comercial/notarización de Apple.
for ITEM in "$BIN/deno" "$BIN/ffmpeg" "$BIN/ffprobe" "$BIN/yt-dlp" "$MACOS/VideoM4"; do
    codesign --force --sign - "$ITEM" >/dev/null 2>&1 || fail "No se pudo firmar $(basename "$ITEM")."
done
codesign --force --sign - "$STAGING" >/dev/null 2>&1 || fail "No se pudo firmar el paquete .app."
codesign --verify --deep --strict "$STAGING" >/dev/null 2>&1 || fail "La verificación de firma del paquete falló."

FINAL="$ROOT/VideoM4.app"
if [[ -e "$FINAL" ]]; then
    BACKUP="$ROOT/VideoM4_anterior_$(date +%Y%m%d_%H%M%S).app"
    mv "$FINAL" "$BACKUP" || fail "No se pudo conservar la copia de la versión anterior."
    printf 'Se conservó la versión anterior en: %s\n' "$BACKUP"
fi
mv "$STAGING" "$FINAL" || fail "No se pudo guardar VideoM4.app."

printf '\n\033[32mCONSTRUCCIÓN COMPLETADA\033[0m\n'
printf 'Aplicación: %s\n' "$FINAL"
printf 'No se han instalado componentes en /usr/local, Homebrew ni Python.\n'
printf 'VideoM4.app puede moverse a /Aplicaciones y ejecutarse por sí sola.\n\n'
open "$FINAL"
