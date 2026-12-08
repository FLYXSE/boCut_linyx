#!/usr/bin/env bash
# Запуск boCut Studio на Linux.
#
#   ./scripts/run_linux.sh            # окно приложения (pywebview)
#   ./scripts/run_linux.sh --browser  # аварийный режим: сервер + системный браузер
#   ./scripts/run_linux.sh --server   # только бэкенд, без окна (для отладки API)
#   ./scripts/run_linux.sh --doctor   # диагностика окружения приложения
#
# Переменные окружения можно задать в .env (см. .env.example).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MODE="window"
for arg in "$@"; do
    case "$arg" in
        --browser) MODE="browser" ;;
        --server)  MODE="server" ;;
        --doctor)  MODE="doctor" ;;
        -h|--help)
            sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
    esac
done

if [[ ! -x .venv/bin/python ]]; then
    echo "[!] Нет .venv — запусти сначала ./scripts/setup_linux.sh" >&2
    exit 1
fi

if [[ ! -f .env && -f .env.example ]]; then
    cp .env.example .env
    echo "[*] Создан .env из .env.example"
fi

# Wayland-настройки Qt: Hyprland отдаёт Wayland-сокет, без этого Qt пойдёт в XWayland.
if [[ -n "${WAYLAND_DISPLAY:-}" && -z "${QT_QPA_PLATFORM:-}" ]]; then
    export QT_QPA_PLATFORM=wayland
fi

# NVIDIA + QtWebEngine часто дают чёрное окно или крэш на приватных драйверах.
# Значение можно переопределить в .env (переменная уже в окружении — не трогаем).
if [[ -z "${QTWEBENGINE_CHROMIUM_FLAGS:-}" ]]; then
    if command -v nvidia-smi >/dev/null 2>&1; then
        export QTWEBENGINE_CHROMIUM_FLAGS="--disable-gpu"
    fi
fi

# WebKitGTK на NVIDIA/Wayland без этого флага рисует пустое окно.
export WEBKIT_DISABLE_DMABUF_RENDERER="${WEBKIT_DISABLE_DMABUF_RENDERER:-1}"

# Локальный сервер не должен уходить через системный прокси.
for key in NO_PROXY no_proxy; do
    cur="${!key:-}"
    for host in 127.0.0.1 localhost; do
        [[ ",$cur," == *",$host,"* ]] || cur="${cur:+$cur,}$host"
    done
    export "$key=$cur"
done

case "$MODE" in
    doctor)
        exec .venv/bin/python -X utf8 -m studio.desktop --doctor
        ;;
    server)
        exec .venv/bin/python -X utf8 -m studio.desktop --server "$@"
        ;;
    browser)
        exec .venv/bin/python -X utf8 -m studio.desktop --browser "$@"
        ;;
    *)
        exec .venv/bin/python -X utf8 -m studio.desktop "$@"
        ;;
esac
