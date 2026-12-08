#!/usr/bin/env bash
# Установка окружения boCut Studio для разработки на Linux (Wayland / Hyprland).
#
#   ./scripts/setup_linux.sh            # venv + зависимости + проверка бинарей
#   ./scripts/setup_linux.sh --check    # только диагностика, ничего не ставить
#
# Скрипт идемпотентен: повторный запуск ничего не ломает.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CHECK_ONLY=0
[[ "${1:-}" == "--check" ]] && CHECK_ONLY=1

PY_MIN="3.12"
PY_MAX="3.13"

ok()   { printf '  \033[32mOK\033[0m   %s\n' "$*"; }
warn() { printf '  \033[33mWARN\033[0m %s\n' "$*"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$*"; }
step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

FAILED=0

# --------------------------------------------------------------- диагностика
step "Системные бинари"

if command -v ffmpeg >/dev/null 2>&1; then
    ok "ffmpeg: $(command -v ffmpeg) ($(ffmpeg -version 2>/dev/null | head -1 | cut -d' ' -f1-3))"
else
    bad "ffmpeg не найден — установи: sudo pacman -S ffmpeg   # или: sudo apt install ffmpeg"
    FAILED=1
fi

if command -v ffprobe >/dev/null 2>&1; then
    ok "ffprobe: $(command -v ffprobe)"
else
    bad "ffprobe не найден (идёт вместе с ffmpeg)"
    FAILED=1
fi

# yt-dlp и deno приложение умеет скачивать само в data/bin, но проверим наличие.
if command -v yt-dlp >/dev/null 2>&1; then
    ok "yt-dlp: $(command -v yt-dlp)"
else
    warn "yt-dlp нет в PATH — boCut скачает его сам в каталог данных при первом запуске"
fi

if command -v deno >/dev/null 2>&1; then
    ok "deno: $(command -v deno)"
elif command -v node >/dev/null 2>&1; then
    ok "node: $(command -v node) (используется как JS-рантайм для yt-dlp)"
else
    warn "ни deno, ни node не найдены — yt-dlp может не расшифровать часть YouTube-форматов"
fi

step "Графическое окружение"

SESSION_TYPE="${XDG_SESSION_TYPE:-}"
if [[ -n "$SESSION_TYPE" ]]; then
    ok "сессия: $SESSION_TYPE${WAYLAND_DISPLAY:+ (WAYLAND_DISPLAY=$WAYLAND_DISPLAY)}"
else
    warn "XDG_SESSION_TYPE не задан"
fi

if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
    ok "обнаружен Hyprland"
fi

if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists webkit2gtk-4.1 2>/dev/null; then
    ok "webkit2gtk-4.1: $(pkg-config --modversion webkit2gtk-4.1) (опциональный GTK-бэкенд)"
else
    warn "webkit2gtk-4.1 не найден — GTK-бэкенд недоступен, основной будет Qt WebEngine"
fi

if command -v zenity >/dev/null 2>&1; then
    ok "zenity: $(command -v zenity)"
else
    warn "zenity нет — системные диалоги ошибок уйдут в stderr"
fi

if command -v xdg-open >/dev/null 2>&1; then
    ok "xdg-open: $(command -v xdg-open)"
else
    bad "xdg-open не найден — не получится открыть папку с клипами из UI"
    FAILED=1
fi

step "GPU / кодировщики"

if command -v nvidia-smi >/dev/null 2>&1; then
    ok "nvidia-smi: $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>/dev/null | head -1)"
else
    warn "nvidia-smi нет — аппаратный NVENC недоступен"
fi

if command -v ffmpeg >/dev/null 2>&1; then
    if ffmpeg -hide_banner -loglevel error -f lavfi -i color=c=black:s=256x256:d=0.2 \
        -c:v h264_nvenc -f null - >/dev/null 2>&1; then
        ok "h264_nvenc работает"
    else
        warn "h264_nvenc не работает (драйвер/API) — будет выбран другой кодировщик"
    fi
    if ffmpeg -hide_banner -loglevel error -f lavfi -i color=c=black:s=256x256:d=0.2 \
        -c:v libx264 -f null - >/dev/null 2>&1; then
        ok "libx264 работает"
    else
        bad "libx264 не работает — рендер клипов невозможен"
        FAILED=1
    fi
    if [[ -e /dev/dri/renderD128 ]]; then
        ok "VAAPI-устройство: /dev/dri/renderD128"
    else
        warn "/dev/dri/renderD128 отсутствует — VAAPI недоступен"
    fi
fi

if [[ "$CHECK_ONLY" == "1" ]]; then
    step "Итог"
    if [[ "$FAILED" == "0" ]]; then
        ok "критических проблем не найдено"
        exit 0
    fi
    bad "есть критичные проблемы (см. FAIL выше)"
    exit 1
fi

# ----------------------------------------------------------------- установка
step "Python"

if ! command -v uv >/dev/null 2>&1; then
    bad "uv не найден — установи: curl -LsSf https://astral.sh/uv/install.sh | sh"
    exit 1
fi
ok "uv: $(uv --version)"

if [[ -d .venv ]]; then
    CUR_PY="$(.venv/bin/python -V 2>/dev/null | cut -d' ' -f2 || true)"
    if [[ -n "$CUR_PY" ]]; then
        ok "существующий .venv: Python $CUR_PY"
    fi
else
    warn ".venv отсутствует — создаю"
fi

uv venv --python "$PY_MIN" >/dev/null
VENV_PY_VER="$(.venv/bin/python -V | cut -d' ' -f2)"
ok "venv: Python $VENV_PY_VER (нужен >=$PY_MIN,<$PY_MAX)"

step "Python-зависимости"
uv sync --group dev
ok "зависимости установлены (включая PyQt6 + Qt WebEngine для Linux)"

step "Проверка импортов"
uv run python - <<'PY'
import sys
problems = []
for mod, label in (
    ("cv2", "opencv"),
    ("faster_whisper", "faster-whisper"),
    ("ctranslate2", "ctranslate2"),
    ("onnxruntime", "onnxruntime"),
    ("fastapi", "fastapi"),
    ("uvicorn", "uvicorn"),
    ("webview", "pywebview"),
    ("PyQt6.QtWebEngineWidgets", "PyQt6-WebEngine"),
):
    try:
        __import__(mod)
        print(f"  \033[32mOK\033[0m   {label}")
    except Exception as exc:
        problems.append(label)
        print(f"  \033[31mFAIL\033[0m {label}: {type(exc).__name__}: {exc}")
if problems:
    print(f"\nне импортируются: {', '.join(problems)}", file=sys.stderr)
    raise SystemExit(1)
PY

step "Frontend"
if [[ -f studio/web/dist/index.html ]]; then
    ok "studio/web/dist уже собран (Node.js не нужен)"
else
    if command -v npm >/dev/null 2>&1; then
        warn "dist отсутствует — собираю фронтенд"
        ( cd studio/web && npm install && npm run build )
        ok "фронтенд собран"
    else
        bad "dist отсутствует и npm не найден — поставь Node.js или возьми dist из репозитория"
        FAILED=1
    fi
fi

step "Готово"
if [[ "$FAILED" == "0" ]]; then
    ok "окружение готово"
    printf '\nЗапуск:\n  ./scripts/run_linux.sh            # окно boCut Studio\n  ./scripts/run_linux.sh --browser  # аварийный режим в браузере\n  ./scripts/run_linux.sh --doctor   # диагностика приложения\n'
else
    warn "установка завершена, но есть предупреждения (см. FAIL/WARN выше)"
fi
