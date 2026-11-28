# ⚡ QuantumIDE Linux

**AI-IDE для Linux: x86_64 PC, ARM64-плашки и Linux-телефоны (Phosh / Droidian / Mobian)**

Это отдельный проект, ответвлённый от [`Lesorub361/quantum_ide`](https://github.com/Lesorub361/quantum_ide).
Оригинальный репозиторий остаётся **Android-версией** (PRoot Ubuntu, root-режим, сборка APK/AAB).
Здесь всё делается под **нативный Linux** — без контейнеров, эмуляции и Android-окружения.

[![Build Linux](https://github.com/Lesorub361/quantum_ide_linux/actions/workflows/build-linux.yml/badge.svg)](https://github.com/Lesorub361/quantum_ide_linux/actions/workflows/build-linux.yml)
[![Quality](https://github.com/Lesorub361/quantum_ide_linux/actions/workflows/linux-quality.yml/badge.svg)](https://github.com/Lesorub361/quantum_ide_linux/actions/workflows/linux-quality.yml)

---

## 🎯 Поддерживаемые цели

| Платформа | Архитектура | Формат | Статус |
| --- | --- | --- | --- |
| Linux PC / ноутбук | x86_64 | `.tar.gz`, `.deb (amd64)` | ✅ основной таргет |
| ARM64-плашки (Raspberry Pi, Orange Pi, Rockchip…) | arm64 / aarch64 | `.tar.gz`, `.deb (arm64)` | ✅ основной таргет |
| Linux-телефоны (Droidian, Phosh, Mobian) | arm64 | `.deb (arm64)`, `.tar.gz` | 🧪 адаптация под узкий экран и тач |
| Прочие дистрибутивы (Fedora, Arch, openSUSE) | x86_64 / arm64 | `.tar.gz` | ⚠️ только портативный архив |

Подробности: [`docs/LINUX_ARM.md`](docs/LINUX_ARM.md).

## ⚡ Что внутри

- **AI-агент**: OpenCode / Gemini CLI / Claude Code через Agent Client Protocol + встроенный
  агент, стриминг мыслей и инструментов, визуальный таймлайн действий, MCP-серверы.
- **Редактор кода** с подсветкой, LSP-мостом, автодополнением, диагностикой и диффами.
- **Терминал** на движке `conduit_vt`: VT-последовательности, кликабельные ссылки,
  автокопирование при выделении, экранная лупа.
- **Нативный shell** через `flutter_pty` — без PRoot, без `su`, без скачивания rootfs.
- **Git-клиент**: граф коммитов, ветки, stash, история, работа с удалёнными репозиториями.
- **Инструменты**: REST-клиент, LSP, Docker/SSH, системный монитор, локализация RU/EN/ES/FR/ZH.

## 🚀 Быстрый старт

### Готовые сборки

Скачайте архив или `.deb` из [GitHub Releases](https://github.com/Lesorub361/quantum_ide_linux/releases/latest).

```bash
# Портативный архив
tar -xzf quantum_ide-linux-x64-v1.0.0.tar.gz
./quantum_ide

# Или пакет (Debian / Ubuntu / Mobian / Droidian)
sudo apt install ./quantum-ide_1.0.0_amd64.deb
quantum-ide
```

### Сборка из исходников

```bash
scripts/linux/install_deps.sh   # системные зависимости (Debian-производные)
scripts/linux/build.sh          # flutter build linux --release
scripts/linux/package.sh build/linux/x64/release/bundle 1.0.0
```

Полная инструкция: [`docs/BUILD.md`](docs/BUILD.md).

## 🧱 Структура

```
quantum_ide_linux/
├── lib/                        # Flutter/Dart-приложение (общая логика IDE)
├── packages/
│   ├── conduit_vt/             # терминальный VT-движок
│   └── flutter_code_crafter/   # AI-автодополнение и LSP-утилиты
├── linux/                      # GTK-раннер (в т.ч. компактный режим для Phosh)
├── scripts/linux/              # install_deps.sh, build.sh, package.sh
├── .github/workflows/          # build-linux.yml (x64 + arm64), linux-quality.yml
└── docs/                       # LINUX_ARM.md, BUILD.md, MIGRATION_FROM_ANDROID.md
```

> Внутреннее имя Dart-пакета оставлено `quantum_ide`: оно используется в сотнях
> `package:`-импортов. Название репозитория — `quantum_ide_linux`, это не опечатка.

## 🔄 Чем отличается от Android-версии

| | `quantum_ide` | `quantum_ide_linux` |
| --- | --- | --- |
| Терминал | PRoot Ubuntu / root `su` | нативный shell |
| Пути проектов | `/root/projects` + трансляция | реальные пути, in-place |
| Сборка проектов | APK/AAB, Gradle, Box64 | нативные Linux-инструменты |
| Поставка | `.apk` / `.aab` | `.tar.gz` / `.deb` |

Подробнее: [`docs/MIGRATION_FROM_ANDROID.md`](docs/MIGRATION_FROM_ANDROID.md).

## 🗺️ Roadmap

1. Полное удаление остаточных Android-сервисов из `lib/` и Android-зависимостей из `pubspec.yaml`.
2. Профиль устройства Phosh/Droidian: компактный layout, тач-жесты, скрытие десктопных панелей.
3. AppImage-сборка и поддержка не-deb дистрибутивов.
4. Nightly-сборки для arm64 и smoke-тест на реальном устройстве.

История коммитов сохранена: GitHub покажет репозиторий как форк `quantum_ide`.

## 📄 Лицензия

Проект является форком и наследует лицензионные условия оригинального репозитория.
Использованные open-source компоненты (Conduit, flutter_code_crafter, roxum-ide)
описаны в [`docs/MIGRATION_FROM_ANDROID.md`](docs/MIGRATION_FROM_ANDROID.md).
