#!/bin/zsh
# Monta Pink.app (Info.plist, ícone gerado do desenho, assinatura ad-hoc) e copia pra ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Pink"

APP=build/Pink.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Pink"

# ícone: o próprio app desenha o Pink num quadrado escuro
ICONSET=build/Pink.iconset
rm -rf "$ICONSET"
"$BIN" --icone "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Pink.icns"

VERSAO="1.0.$(date +%Y%m%d%H%M)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Pink</string>
    <key>CFBundleDisplayName</key><string>Pink</string>
    <key>CFBundleIdentifier</key><string>br.com.f2r.pink</string>
    <key>CFBundleExecutable</key><string>Pink</string>
    <key>CFBundleIconFile</key><string>Pink</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>${VERSAO}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>O Pink grava suas notas de voz e reuniões pra transcrever</string>
    <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>br.com.f2r.pink</string>
            <key>CFBundleURLSchemes</key><array><string>pink</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# identidade fixa pelo bundle id: o macOS não esquece a permissão do microfone a cada recompilação
codesign --force --deep -s - -r='designated => identifier "br.com.f2r.pink"' "$APP"

DEST="$HOME/Applications/Pink.app"
mkdir -p "$HOME/Applications"
# nunca derruba o Pink no meio de uma gravação (o pedaço em andamento se perde)
AUDIOS="$HOME/memoria/_fora-do-cofre/audios"
if [[ -d "$AUDIOS" ]] && find "$AUDIOS" -maxdepth 1 -name "*.m4a" -mmin -1 -size +0 2>/dev/null | grep -q . && pgrep -x Pink >/dev/null; then
    echo "O Pink está gravando agora (tem áudio sendo escrito em $AUDIOS). Pare a gravação e rode de novo." >&2
    exit 3
fi
if [[ -d "$AUDIOS" ]] && grep -l -E '"situacao" : "(transcrevendo|montando)"' "$AUDIOS"/*.json >/dev/null 2>&1 && pgrep -x Pink >/dev/null; then
    echo "O Pink está transcrevendo ou montando uma ata. Espere terminar (aparece em Reuniões) e rode de novo." >&2
    exit 3
fi
pkill -x Pink 2>/dev/null && sleep 0.5 || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST" >/dev/null 2>&1 || true
# não deixa cópia do app na pasta do projeto: o Spotlight e o Launchpad mostravam dois Pink
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" >/dev/null 2>&1 || true
rm -rf "$APP"
echo "Instalado em $DEST"
if [[ "${1:-}" != "--sem-abrir" ]]; then open "$DEST"; fi
