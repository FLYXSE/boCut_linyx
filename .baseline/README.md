# Baseline: тесты до портирования на Linux

Снято на ветке `linux-port`, до любых правок кода.

## Окружение baseline

- Arch Linux (cachyos-bore), Wayland / Hyprland
- Python 3.12.16 (uv-managed), venv в `.venv/`
- `uv sync --group dev` — установлены рабочие и dev-зависимости
- `ffmpeg n9.1` системный, `/usr/sbin/ffmpeg`
- `yt-dlp`/`deno` в системе отсутствуют (есть python-пакет `yt-dlp`)

## Результат

```
10 failed, 311 passed, 2 skipped in 362.94s (0:06:02)
```

Оба прогона (первый и повторный) дали одинаковый результат — расхождений нет.

## Все 10 падений — Windows-специфичные ожидания

Это не логические баги, а тесты, которые проверяют поведение Windows API.
Их надо починить или пометить `skipif` в фазе 7.

| Тест | Причина |
|---|---|
| `test_frozen_paths::test_bundle_dir_uses_meipass_when_frozen` | ожидает `_internal/bin/ffmpeg.exe`, получает системный `/usr/sbin/ffmpeg` |
| `test_frozen_paths::test_frozen_user_data_dir_handles_cyrillic_localappdata` | ожидает путь `C:\Users\Public\boCut\data` с backslash |
| `test_llm_providers::test_mode_ai_with_empty_env_uses_local_algorithm_without_http` | `subprocess` не имеет `STARTUPINFO` (Windows-only) |
| `test_release_prep::test_subprocess_hidden_kwargs_windows_flags` | `subprocess.STARTUPINFO` отсутствует на Linux |
| `test_release_prep::test_youtube_login_subprocess_shows_gui_without_console` | то же: `STARTUPINFO` |
| `test_storage_and_open_folder::test_custom_storage_root_from_onboarding_allows_projects_and_open_folder` | `os.startfile` нет на Linux → 500 вместо 200 |
| `test_storage_and_open_folder::test_open_folder_opens_project_clips_with_normalized_windows_path` | ожидает backslash-путь |
| `test_storage_paths::test_unavailable_drive_raises_clear_error` | `StorageError` не бросается: на Linux нет букв дисков |
| `test_v119_regressions::test_frozen_finds_bundled_ytdlp_and_falls_back_to_python_ytdlp` | ожидает `bin/yt-dlp.exe`, находит `.venv/bin/yt-dlp` |
| `test_ytdlp_opts::test_dpapi_fallback_hitting_bot_check_raises_russian_login_hint_without_chrome_bypass` | Windows DPAPI-логика куки браузера |

## Что это значит для порта

- Ядро (рендер, скачивание, хранилище, API) на Linux уже проходит **311 тестов**.
- Падают ровно те места, которые в плане отмечены как Windows-only:
  `core/runtime.py` (пути, `STARTUPINFO`, `os.startfile`), `core/paths.py` (диски),
  `core/downloader.py` (`.exe`, DPAPI), `core/hardware.py` (бинарники).
- Значит правки фаз 2, 4, 5 должны перевести эти тесты в зелёное, а не «сломать зелёное».

## Как сверяться после правок

```bash
uv run pytest -q --tb=short > /tmp/after.txt 2>&1
tail -15 /tmp/after.txt
```

Ожидание: `failed` не больше 10, `passed` не меньше 311, и каждое оставшееся
падение — из таблицы выше, пока фаза 7 их не закроет.
