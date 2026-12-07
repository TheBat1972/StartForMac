#!/bin/bash
# Собирает «StartForMac.app» (universal: arm64 + Intel, macOS 12+).
# Builds «StartForMac.app» (universal: arm64 + Intel, macOS 12+).
#
#   ./build.sh                         — сборка; подписывается, если задан SIGN_ID
#                                        (в .sign.local или в командной строке), иначе ad-hoc
#   SIGN_ID="<хэш или имя сертификата Developer ID Application>" \
#   NOTARY_PROFILE="<профиль notarytool>" ./build.sh
#                                      — подпись Developer ID + нотаризация, на выходе StartForMac.zip
#   NOTARY_PROFILE= ./build.sh         — быстрая сборка с подписью, без нотаризации
#   ./build.sh dev                     — самая быстрая сборка для проверки правок: только под архитектуру
#                                        этого Mac, без оптимизации, с той же подписью, что и обычная сборка
#                                        (чтобы не сбрасывались разрешения), без архива и нотаризации
set -e
cd "$(dirname "$0")"
# ./build.sh dev: одна архитектура (этого Mac), без -O, без подписи Developer ID
if [ "$1" = "dev" ]; then
  DEV=1
  ARCHS="$(uname -m)"; OPT="-Onone"
else
  ARCHS="arm64 x86_64"; OPT="-O"
fi
# Личные настройки подписи читаются из файла .sign.local (он не попадает в git).
# Значения из командной строки главнее. Пример файла: .sign.local.example
[ -f .sign.local ] && . ./.sign.local
[ -n "$DEV" ] && NOTARY_PROFILE=""          # в dev подпись Developer ID остаётся (иначе macOS сбрасывает разрешения), нотаризации нет
APP="StartForMac.app"
ZIP="StartForMac.zip"
TMP="$(mktemp -d)"
STAGE="$TMP/$APP"

[ -z "$DEV" ] && rm -f "$ZIP" || true
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"

LIPO=""
for A in $ARCHS; do
  swiftc $OPT -target "$A-apple-macos12.0" Sources/*.swift -o "$TMP/$A"
  LIPO="$LIPO $TMP/$A"
done
lipo -create $LIPO -output "$STAGE/Contents/MacOS/StartForMac"

cp Info.plist "$STAGE/Contents/Info.plist"
[ -d Cards ] && cp -R Cards "$STAGE/Contents/Resources/Cards"     # картинки и звуки карт для «Косынки»
[ -d SnakeRes ] && cp -R SnakeRes "$STAGE/Contents/Resources/SnakeRes"   # картинки и звуки для Snake
[ -d ArcanRes ] && cp -R ArcanRes "$STAGE/Contents/Resources/ArcanRes"   # картинки и звуки для Arcan
[ -d DiamRes ] && cp -R DiamRes "$STAGE/Contents/Resources/DiamRes"       # картинки и звуки для Diam
cp AppReadme.md AppReadme.ru.md "$STAGE/Contents/Resources/"   # описание для вкладки «О программе» (для пользователя, не README.md)
[ -d FinderTemplates ] && cp -R FinderTemplates "$STAGE/Contents/Resources/FinderTemplates"   # пустые документы для «Создать» в Finder
[ -d PacmanRes ] && cp -R PacmanRes "$STAGE/Contents/Resources/PacmanRes"   # картинки и звуки для Pacman

swiftc -O Tools/make_icon.swift -o "$TMP/make_icon"
"$TMP/make_icon" "$TMP"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$STAGE/Contents/Resources/AppIcon.icns"

# Расширение Finder («Создать» в контекстном меню): отдельный модуль внутри приложения, обязательно в песочнице
APPEX="$STAGE/Contents/PlugIns/StartFinderExt.appex"
mkdir -p "$APPEX/Contents/MacOS"
LIPO=""
for A in $ARCHS; do
  swiftc $OPT -target "$A-apple-macos12.0" -application-extension -module-name StartFinderExt FinderExt/*.swift \
    -Xlinker -e -Xlinker _NSExtensionMain -o "$TMP/ext_$A"
done
for A in $ARCHS; do LIPO="$LIPO $TMP/ext_$A"; done
lipo -create $LIPO -output "$APPEX/Contents/MacOS/StartFinderExt"
cp FinderExt/Info.plist "$APPEX/Contents/Info.plist"
if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements FinderExt/FinderExt.entitlements --sign "$SIGN_ID" "$APPEX"
else
  codesign --force --entitlements FinderExt/FinderExt.entitlements --sign - "$APPEX"
fi

# Вложенное приложение «Монтаж»: тот же исполняемый файл, но свой пакет, значок и идентификатор. Подписывается раньше внешнего
MAPP="$STAGE/Contents/Applications/Montage.app"
mkdir -p "$MAPP/Contents/MacOS" "$MAPP/Contents/Resources"
cp "$STAGE/Contents/MacOS/StartForMac" "$MAPP/Contents/MacOS/Montage"
cp Montage/Info.plist "$MAPP/Contents/Info.plist"
VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VER" -c "Set :CFBundleVersion $VER" "$MAPP/Contents/Info.plist"
# значок — готовая картинка Montage/MontageIcon.png (1024×1024, с прозрачными углами)
MSET="$TMP/MontagePNG.iconset"; rm -rf "$MSET"; mkdir -p "$MSET"
for S in 16 32 128 256 512; do
  sips -z $S $S Montage/MontageIcon.png --out "$MSET/icon_${S}x${S}.png" >/dev/null
  sips -z $((S*2)) $((S*2)) Montage/MontageIcon.png --out "$MSET/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$MSET" -o "$MAPP/Contents/Resources/MontageIcon.icns"
for L in ru en; do mkdir -p "$MAPP/Contents/Resources/$L.lproj"; cp "Montage/$L.lproj/InfoPlist.strings" "$MAPP/Contents/Resources/$L.lproj/"; done
if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements Start.entitlements --sign "$SIGN_ID" "$MAPP"
else
  codesign --force --entitlements Start.entitlements --sign - "$MAPP"
fi

# Вложенное приложение «Рисунок»: так же, как «Монтаж» — тот же исполняемый файл, свой пакет, значок и идентификатор
DAPP="$STAGE/Contents/Applications/Drawing.app"
mkdir -p "$DAPP/Contents/MacOS" "$DAPP/Contents/Resources"
cp "$STAGE/Contents/MacOS/StartForMac" "$DAPP/Contents/MacOS/Drawing"
cp Drawing/Info.plist "$DAPP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VER" -c "Set :CFBundleVersion $VER" "$DAPP/Contents/Info.plist"
# значок — готовая картинка Drawing/DrawingIcon.png (1024×1024, с прозрачными углами)
DSET="$TMP/DrawingPNG.iconset"; rm -rf "$DSET"; mkdir -p "$DSET"
for S in 16 32 128 256 512; do
  sips -z $S $S Drawing/DrawingIcon.png --out "$DSET/icon_${S}x${S}.png" >/dev/null
  sips -z $((S*2)) $((S*2)) Drawing/DrawingIcon.png --out "$DSET/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$DSET" -o "$DAPP/Contents/Resources/DrawingIcon.icns"
for L in ru en; do mkdir -p "$DAPP/Contents/Resources/$L.lproj"; cp "Drawing/$L.lproj/InfoPlist.strings" "$DAPP/Contents/Resources/$L.lproj/"; done
if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements Start.entitlements --sign "$SIGN_ID" "$DAPP"
else
  codesign --force --entitlements Start.entitlements --sign - "$DAPP"
fi

# Вложенное приложение «Загрузка и конвертация»: так же, как «Монтаж» и «Рисунок»
CAPP="$STAGE/Contents/Applications/Convert.app"
mkdir -p "$CAPP/Contents/MacOS" "$CAPP/Contents/Resources"
cp "$STAGE/Contents/MacOS/StartForMac" "$CAPP/Contents/MacOS/Convert"
cp Convert/Info.plist "$CAPP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VER" -c "Set :CFBundleVersion $VER" "$CAPP/Contents/Info.plist"
# значок — готовая картинка Convert/ConvertIcon.png (1024×1024, с прозрачными углами)
CSET="$TMP/ConvertPNG.iconset"; rm -rf "$CSET"; mkdir -p "$CSET"
for S in 16 32 128 256 512; do
  sips -z $S $S Convert/ConvertIcon.png --out "$CSET/icon_${S}x${S}.png" >/dev/null
  sips -z $((S*2)) $((S*2)) Convert/ConvertIcon.png --out "$CSET/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$CSET" -o "$CAPP/Contents/Resources/ConvertIcon.icns"
for L in ru en; do mkdir -p "$CAPP/Contents/Resources/$L.lproj"; cp "Convert/$L.lproj/InfoPlist.strings" "$CAPP/Contents/Resources/$L.lproj/"; done
if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements Start.entitlements --sign "$SIGN_ID" "$CAPP"
else
  codesign --force --entitlements Start.entitlements --sign - "$CAPP"
fi

if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements Start.entitlements --sign "$SIGN_ID" "$STAGE"
  codesign --verify --strict --verbose=2 "$STAGE"
  if [ -n "$NOTARY_PROFILE" ]; then
    ditto -c -k --keepParent "$STAGE" "$TMP/notarize.zip"
    xcrun notarytool submit "$TMP/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$STAGE"
    spctl --assess --type execute --verbose "$STAGE"
  fi
else
  codesign --force --entitlements Start.entitlements --sign - "$STAGE"
fi

# Обновляем StartForMac.app НА МЕСТЕ, не удаляя саму папку: так значок в Dock не пропадает при пересборке
mkdir -p "$APP"
rsync -a --delete "$STAGE/" "$APP/"
codesign --verify --strict "$APP"

if [ -n "$SIGN_ID" ] && [ -n "$DEV" ]; then
  echo "Готово (dev, подписано Developer ID, без архива): $(pwd)/$APP"
elif [ -n "$SIGN_ID" ]; then
  ditto -c -k --keepParent "$APP" "$ZIP"
  echo "Готово (подписано Developer ID): $(pwd)/$APP  и  $(pwd)/$ZIP"
else
  echo "Готово (ad-hoc подпись, только для своего Мака): $(pwd)/$APP"
fi
rm -rf "$TMP"
