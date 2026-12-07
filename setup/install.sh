#!/bin/zsh
# Установка для Dubwright: код Seed-VC, среды Python, модели (список — setup/manifest.json).
# Запускает приложение (окно «Модели»), можно и руками:
#   ~/озвучка/studio/setup/install.sh check            что есть, чего нет (без сети)
#   ~/озвучка/studio/setup/install.sh run              поставить недостающее (качает из сети, можно прерывать)
#   ~/озвучка/studio/setup/install.sh run --dry-run    только показать шаги
set -e
cd "${0:A:h}/.."
export PATH="$PWD/.tools:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
if [[ ${1:-check} == run && " $* " != *" --dry-run "* ]] && ! command -v uv >/dev/null; then
  # uv ставит Python и библиотеки; берется готовый файл с GitHub, в .tools/ рядом с проектом
  echo '{"ev": "stage", "id": "uv", "title": "Установщик uv", "size_mb": 20}'
  mkdir -p .tools
  T=$(mktemp -d)
  curl -fsSL https://github.com/astral-sh/uv/releases/latest/download/uv-aarch64-apple-darwin.tar.gz -o $T/uv.tgz
  tar -xzf $T/uv.tgz -C $T
  cp $T/uv-aarch64-apple-darwin/uv .tools/uv
  mv $T ~/.Trash/"uv_setup_$(date +%H%M%S)"
  echo '{"ev": "done", "id": "uv"}'
fi
PY=/usr/bin/python3
[[ -x $PY ]] || PY=$(command -v python3)
exec $PY -I tools/setup.py "$@"
