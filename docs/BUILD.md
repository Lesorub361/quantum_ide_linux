# Сборка из исходников (Linux)

## 1. Зависимости

Debian / Ubuntu / Mobian / Droidian:

```bash
scripts/linux/install_deps.sh
```

Fedora / Arch: поставьте эквиваленты `clang cmake ninja-build gtk3-devel glib2-devel
libsecret-devel gstreamer1-devel` через `dnf`/`pacman`, затем переходите к шагу 2.

Flutter SDK:

- x86_64 — https://docs.flutter.dev/get-started/install/linux/desktop
- arm64  — https://docs.flutter.dev/get-started/install/linux/arm

Проверка: `flutter doctor -v` (должен быть зелёный пункт **Linux toolchain**).

## 2. Сборка

```bash
scripts/linux/build.sh
```

Скрипт сам определит архитектуру (`x64` или `arm64`), выполнит `flutter pub get`,
`flutter build linux --release --no-tree-shake-icons` и напечатает путь к bundle.

Быстрый запуск без пакетирования:

```bash
build/linux/x64/release/bundle/quantum_ide   # x86_64
build/linux/arm64/release/bundle/quantum_ide # ARM64
```

## 3. Пакетирование

```bash
scripts/linux/package.sh build/linux/x64/release/bundle 1.0.0
```

На выходе в `dist/`:

- `quantum_ide-linux-x64-v1.0.0.tar.gz` — портативный архив;
- `quantum-ide_1.0.0_amd64.deb` — пакет с `/usr/bin/quantum-ide`, `.desktop`-файлом
  и иконкой (для arm64 — `arm64.deb`).

Установка:

```bash
sudo apt install ./dist/quantum-ide_1.0.0_amd64.deb
```

## 4. CI

GitHub Actions собирает оба таргета автоматически при пуше в `main` и при теге `v*.*.*`:

- `.github/workflows/build-linux.yml` — x86_64 (`ubuntu-latest`) и arm64 (`ubuntu-24.04-arm`), сборка `.tar.gz` и `.deb`;
- `.github/workflows/linux-quality.yml` — `flutter analyze --no-fatal-infos --no-fatal-warnings`
  и smoke-тест `flutter test test/linux_smoke_test.dart`.

> Legacy-тесты из Android-ветки (`agent_engine_test`, `crdt_sync_service_test`,
> `ai_agent_mcp_test`) отключены переименованием в `.disabled`: они ссылаются на API,
> которого в текущем коде нет. Остальные тесты пока не перенесены под Linux
> (часть опирается на `/root/projects` и генератор Android-проектов) — порт
> тестов в roadmap.

Готовые архивы прикрепляются к GitHub Release.

## Известные ограничения

- Кросскомпиляция x86_64 → arm64 Flutter не поддерживает: ARM64-сборка идёт только
  на нативном ARM-раннере или прямо на устройстве.
- `.deb` пригоден только для Debian-производных дистрибутивов; для остальных используйте
  `.tar.gz`.
- Сборка на Linux-телефоне возможна, но медленная; для разработки удобнее собирать
  на ARM64-ПК/плашке с большим объёмом ОЗУ.
