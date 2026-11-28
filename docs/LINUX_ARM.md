# Linux / ARM target matrix

QuantumIDE Linux — это отдельный репозиторий, заточенный под нативную работу на Linux.
Android-ветка (`quantum_ide`) остаётся отдельным проектом и здесь не поддерживается.

| Цель | Архитектура | Формат поставки | Статус |
| --- | --- | --- | --- |
| Desktop PC / ноутбук | x86_64 | `.tar.gz`, `.deb (amd64)` | ✅ основной таргет |
| Одноплатные компьютеры (Raspberry Pi 4/5, Orange Pi, Rockchip и т.п.) | arm64 / aarch64 | `.tar.gz`, `.deb (arm64)` | ✅ основной таргет |
| Linux-телефоны (Droidian, Phosh, Mobian, postmarketOS с GTK-окружением) | arm64 / aarch64 | `.deb (arm64)`, `.tar.gz` | 🧪 адаптация UI под узкий экран/тач |
| Другие дистрибутивы (Fedora, Arch, openSUSE) | x86_64 / arm64 | `.tar.gz` | ⚠️ собирается вручную, `.deb` не применим |

## Ключевые отличия от Android-версии

- **Никакого PRoot Ubuntu, rootfs, `su`/Magisk/KernelSU и сборки APK.** Терминал работает
  напрямую с системным shell'ом через `flutter_pty`, все пути — нативные пути Linux.
- **Проекты открываются in-place** по их реальному пути на диске (без копирования в
  контейнер), SDK (`flutter`, `node`, `python`, `go`, `cargo`) ищутся в стандартных
  Linux-каталогах и через `$PATH`.
- **Пакетирование под Linux:** portable bundle + `.deb` для Debian-производных дистрибутивов.
- **CI собирает сразу x86_64 и arm64** на нативных раннерах GitHub (`ubuntu-latest` и
  `ubuntu-24.04-arm`), без кросскомпиляции и эмуляции Box64/QEMU.

## Особенности ARM64 и Linux-телефонов

- Flutter SDK для ARM64 ставится из официального arm64-архива (не из x64-распаковки
  и не через эмуляцию). См. https://docs.flutter.dev/get-started/install/linux/arm.
- На телефонах с Phosh/Droidian приложение работает как обы GTK-окно в сессии Wayland/X11.
  Для узких экранов используется компактный layout; используйте `scripts/linux/build.sh`
  на самом устройстве — сборка на ПК под arm64 через QEMU не поддерживается.
- Терминалу нужен реальный `/bin/bash` (или `$SHELL`) и доступ к `/dev/pts`.
  В Droidian это работает из коробки.
- На ARM64-плашках с малым объёмом оперативной памяти рекомендуется собирать с
  `--no-tree-shake-icons` (уже включено в скрипте) и не включать одновременно
  несколько тяжёлых LSP-серверов.

## Что осталось общего с Android-веткой

Движок редактора, AI-агент (OpenCode / Gemini CLI / Claude Code через ACP + встроенный
агент), Git-клиент, LSP-мост, встроенные MCP-серверы, терминальный движок `conduit_vt`,
пакет `flutter_code_crafter`, локализация RU/EN/ES/FR/ZH.
