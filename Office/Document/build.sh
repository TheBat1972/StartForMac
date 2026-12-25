#!/bin/bash
# Собирает «Document.app» (universal: arm64 + Intel, macOS 12+). Устроено как в «Пуске».
#
#   ./build.sh dev                     — быстрая сборка для проверки: только архитектура этого Mac, без оптимизации
#   ./build.sh                         — обычная сборка; подписывается, если задан SIGN_ID, иначе ad-hoc
#   SIGN_ID="…" NOTARY_PROFILE="…" ./build.sh   — подпись Developer ID + нотаризация, на выходе Document.zip
#   NOTARY_PROFILE= ./build.sh         — с подписью, без нотаризации
#
# Сборка пошаговая: промежуточные файлы лежат в build/ (отдельно для dev и обычной сборки и для каждой архитектуры),
# пересобирается только изменённое и то, что от него зависит. Собрать всё с нуля: удалить папку build/
set -e
cd "$(dirname "$0")"
if [ "$1" = "dev" ]; then DEV=1; ARCHS="$(uname -m)"; OPT="-Onone"; else ARCHS="arm64 x86_64"; OPT="-O"; fi
# Подпись: свой .sign.local, а если его нет — тот же, что у «Пуска» (только читается)
if [ -f .sign.local ]; then . ./.sign.local; elif [ -f "../../.sign.local" ]; then . "../../.sign.local"; fi
[ -n "$DEV" ] && NOTARY_PROFILE=""
# Сборка внутрь «Пуска»: его build.sh задаёт OFFICE_OUT (куда положить) и OFFICE_VERSION; нотаризует он весь пакет сам
[ -n "$OFFICE_OUT" ] && NOTARY_PROFILE=""
# Версия — как у «Пуска»
VER="$OFFICE_VERSION"
if [ -z "$VER" ] && [ -f "../../Info.plist" ]; then VER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "../../Info.plist"); fi
APP="Document.app"; ZIP="Document.zip"
TMP="$(mktemp -d)"; STAGE="$TMP/$APP"
trap 'rm -rf "$TMP" 2>/dev/null || true' EXIT
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources" build

MODE=$([ -n "$DEV" ] && echo dev || echo rel)
NCPU=$(sysctl -n hw.ncpu 2>/dev/null || echo 4)
build_arch() {
  local A="$1" D="build/$MODE-$1"
  mkdir -p "$D"
  {
    printf '{\n  "": {"swift-dependencies": "%s/master.swiftdeps"}' "$D"
    for F in Sources/*.swift; do
      B=$(basename "$F" .swift)
      printf ',\n  "%s": {"object": "%s/%s.o", "swift-dependencies": "%s/%s.swiftdeps"}' "$F" "$D" "$B" "$D" "$B"
    done
    printf '\n}\n'
  } > "$D/map.new"
  # список файлов тот же — старый не трогаем, чтобы не сбивать пошаговую сборку
  if cmp -s "$D/map.new" "$D/map.json"; then rm -f "$D/map.new"; else mv "$D/map.new" "$D/map.json"; fi
  swiftc $OPT -swift-version 5 -target "$A-apple-macos12.0" -module-name Document -incremental -enable-batch-mode -j "$NCPU" \
    -output-file-map "$D/map.json" Sources/*.swift -o "$D/Document"
}
LIPO=""; PIDS=""
for A in $ARCHS; do build_arch "$A" & PIDS="$PIDS $!"; LIPO="$LIPO build/$MODE-$A/Document"; done
FAIL=0
for P in $PIDS; do wait "$P" || FAIL=1; done
[ "$FAIL" = 0 ] || { echo "Сборка не удалась"; exit 1; }
lipo -create $LIPO -output "$STAGE/Contents/MacOS/Document"

cp Info.plist "$STAGE/Contents/Info.plist"
if [ -n "$VER" ]; then /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VER" -c "Set :CFBundleVersion $VER" "$STAGE/Contents/Info.plist"; fi
cp Resources/blank.docx Resources/shapes.xml Resources/shapelist.txt Resources/ownshapes.txt Resources/LICENSES.txt "$STAGE/Contents/Resources/"
for L in ru en; do mkdir -p "$STAGE/Contents/Resources/$L.lproj"; cp "$L.lproj/InfoPlist.strings" "$STAGE/Contents/Resources/$L.lproj/"; done

# Значок пересобирается, только если картинка изменилась
if [ ! -f build/AppIcon.icns ] || [ Resources/AppIcon.png -nt build/AppIcon.icns ]; then
  SET="$TMP/AppIcon.iconset"; mkdir -p "$SET"
  for S in 16 32 128 256 512; do
    sips -z $S $S Resources/AppIcon.png --out "$SET/icon_${S}x${S}.png" >/dev/null
    sips -z $((S*2)) $((S*2)) Resources/AppIcon.png --out "$SET/icon_${S}x${S}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"

if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --entitlements Document.entitlements --sign "$SIGN_ID" "$STAGE"
  if [ -n "$NOTARY_PROFILE" ]; then
    ditto -c -k --keepParent "$STAGE" "$TMP/notarize.zip"
    xcrun notarytool submit "$TMP/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$STAGE"
  fi
else
  codesign --force --sign - "$STAGE"
fi

if [ -n "$OFFICE_OUT" ]; then
  mkdir -p "$OFFICE_OUT"
  ditto "$STAGE" "$OFFICE_OUT/$APP"
  codesign --verify --strict "$OFFICE_OUT/$APP"
  exit 0
fi

# Обновляем на месте, чтобы значок в Dock не пропадал
mkdir -p "$APP"
if ! rsync -a --delete "$STAGE/" "$APP/" 2>"$TMP/rsync.log"; then
  # macOS не дала менять готовую подписанную программу изнутри («Управление приложениями») — заменяем её целиком
  if mv "$APP" "$TMP/old.app" 2>/dev/null; then
    mv "$STAGE" "$APP"
  else
    cat "$TMP/rsync.log"
    mkdir -p build/new; rsync -a --delete "$STAGE/" "build/new/$APP/"
    echo "macOS не разрешила обновить $APP. Новая сборка лежит здесь: $(pwd)/build/new/$APP"
    echo "Чтобы обновлялось само: Системные настройки → Конфиденциальность и безопасность → Управление приложениями → включить «Терминал», затем перезапустить Терминал"
    exit 1
  fi
fi
codesign --verify --strict "$APP"
if [ -z "$DEV" ]; then rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"; fi
echo "Готово: $(pwd)/$APP"
