#!/bin/bash
set -e
cd "$(dirname "$0")"
echo "Notch Studio — сборка и установка"
if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "ОШИБКА: для сборки нужен Xcode из App Store."
  echo "Установите Xcode, откройте его один раз и примите лицензию, затем запустите этот файл снова."
  read -p "Нажмите Enter для выхода..."
  exit 1
fi
if ! command -v xcodegen >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    brew install xcodegen
  else
    echo "ОШИБКА: не найден XcodeGen. Установите Homebrew и XcodeGen (brew install xcodegen)."
    read -p "Нажмите Enter для выхода..."
    exit 1
  fi
fi
command -v cmake >/dev/null 2>&1 || brew install cmake
xcodegen generate
xcodebuild -project NotchStudio.xcodeproj -scheme NotchStudio -configuration Release -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
APP="build/Build/Products/Release/NotchStudio.app"
if [ ! -d "$APP" ]; then echo "Сборка не создала .app"; exit 1; fi
./scripts/add-media-adapter.sh "$APP"
codesign --force --deep --sign - "$APP"
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/NotchStudio.app"
cp -R "$APP" "$HOME/Applications/NotchStudio.app"
xattr -dr com.apple.quarantine "$HOME/Applications/NotchStudio.app" 2>/dev/null || true
open "$HOME/Applications/NotchStudio.app"
echo "Готово: ~/Applications/NotchStudio.app"
