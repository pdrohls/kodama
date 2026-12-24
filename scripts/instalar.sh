#!/bin/bash
# Compila o Kodama e instala em /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Kodama --scratch-path .build/release-app
BIN="$(swift build -c release --product Kodama --scratch-path .build/release-app --show-bin-path)/Kodama"

APP=build/Kodama.app
rm -rf "$APP" build/icone.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/icone.iconset
cp "$BIN" "$APP/Contents/MacOS/Kodama"
cp -R Resources/Canvas "$APP/Contents/Resources/Canvas"

swiftc -parse-as-library scripts/icone.swift Sources/Kodama/KodamaIcon.swift -o build/icone
build/icone build/icone.iconset
iconutil -c icns build/icone.iconset -o "$APP/Contents/Resources/Kodama.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.kodama.bookmark</string>
<key>CFBundleName</key><string>Kodama</string>
<key>CFBundleExecutable</key><string>Kodama</string>
<key>CFBundleIconFile</key><string>Kodama</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "Pronto: $APP"

if [[ "${1:-}" != "--so-compilar" ]]; then
  pkill -x Kodama || true
  for _ in $(seq 1 20); do pgrep -x Kodama > /dev/null || break; sleep 0.25; done
  rm -rf /Applications/Kodama.app
  ditto "$APP" /Applications/Kodama.app
  # Sem isto, o Spotlight mostra dois Kodamas.
  rm -rf "$APP"
  open /Applications/Kodama.app || { sleep 2; open /Applications/Kodama.app; }
  echo "Instalado em /Applications/Kodama.app"
fi
