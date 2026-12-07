#!/bin/zsh
# Значок приложения: ~/озвучка/studio/app/Icon/make_icon.sh [A|B|C]  (по умолчанию C)
# draw.swift рисует три варианта (A — волна, B — пузырь, C — «ваш голос → персонаж»), из выбранного собирается AppIcon.icns.
set -e
cd "${0:A:h}"
V=${1:-C}
swift draw.swift . >/dev/null
T=$(mktemp -d)/AppIcon.iconset; mkdir -p $T
for s in 16 32 128 256 512; do
  sips -z $s $s $V.png --out $T/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) $V.png --out $T/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $T -o AppIcon.icns
mv ${T:h} ~/.Trash/"iconset_$(date +%H%M%S)"
echo "$V" > chosen.txt
echo "значок: $PWD/AppIcon.icns (вариант $V)"
