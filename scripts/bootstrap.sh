#!/usr/bin/env bash
# Готовит проект к открытию в Xcode:
#  1) раскодирует шрифты и иконку (в git они лежат текстом base64 в scripts/assets);
#  2) генерирует Smena.xcodeproj из project.yml через XcodeGen.
set -euo pipefail
cd "$(dirname "$0")/.."

decode() {  # decode <источник.b64> <результат>
  mkdir -p "$(dirname "$2")"
  if base64 --decode < "$1" > "$2" 2>/dev/null || base64 -D -i "$1" -o "$2"; then
    echo "  ✓ $2"
  else
    echo "Не удалось раскодировать $1" >&2
    exit 1
  fi
}

echo "Ресурсы:"
for font in scripts/assets/SmenaMono-*.ttf.b64; do
  name="$(basename "$font" .b64)"
  decode "$font" "App/Resources/Fonts/$name"
done
decode scripts/assets/AppIcon.png.b64 App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
cp scripts/assets/OFL-MartianMono.txt App/Resources/Fonts/OFL.txt

if [[ "${1:-}" == "--assets-only" ]]; then
  exit 0
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    echo "Устанавливаю XcodeGen через Homebrew…"
    brew install xcodegen
  else
    echo "Нужен XcodeGen: https://github.com/yonaskolb/XcodeGen (brew install xcodegen)" >&2
    exit 1
  fi
fi

xcodegen generate
echo
echo "Готово. Откройте Smena.xcodeproj, выберите свою команду в Signing & Capabilities и запустите на iPhone."
