# Что изменилось относительно quantum_ide (Android)

Этот репозиторий — форк `Lesorub361/quantum_ide`, но с другой целью: **только Linux**.
История коммитов сохранена, поэтому GitHub покажет «forked from quantum_ide».

## Принцип разделения

| | `quantum_ide` | `quantum_ide_linux` |
| --- | --- | --- |
| Основная платформа | Android | Linux (x86_64 PC + arm64 + Linux-телефоны) |
| Терминал | PRoot Ubuntu 24.04 / root-режим `su` | нативный shell через `flutter_pty` |
| Пути проектов | `/root/projects` + трансляция host↔guest | реальные пути на диске, in-place |
| Сборка проектов | APK/AAB, Gradle/Box64/aapt2 | нативные Linux-инструменты |
| Поставка | `.apk` / `.aab` | `.tar.gz` / `.deb (amd64, arm64)` |
| CI | APK, rootfs, gen_snapshot, iOS, Windows, macOS, Web | только Linux x64 + arm64 |

## Что убрано из репозитория

- Платформенные папки Android/iOS/Windows/macOS/Web и соответствующие workflow-файлы.
- Android-специфичные ассеты (`aapt2-arm64.gz`, `gradle-wrapper.jar`) и скрипты JNI.
- zero-reference Dart-файлы: `native_terminal.dart` (MethodChannel Android),
  `github_actions_pipeline_viewer.dart` (APK-пайплайн);
- точки включения Shizuku в `main.dart`, `service_providers.dart`, `runtime_service.dart`,
  `status_bar.dart`, `live_telemetry_service.dart`, `run_build_panels.dart`;
- Android SDK health-check и `fixAndroidSdk()` в `environment_service.dart`: на Linux
  окружение проверяется через `$PATH`, а недостающие инструменты предлагается ставить
  через `scripts/linux/install_deps.sh` (без привилегированных apt-команд из GUI);
- устаревшие тесты `ai_agent_mcp_test.dart`, `agent_engine_test.dart` и
  `crdt_sync_service_test.dart` (ссылаются на несуществующие API) переименованы в
  `.disabled`; добавлен `test/linux_smoke_test.dart` — он проверяет нативные пути
  и работает в CI;
- неиспользуемые файлы с битыми импортами: `notification_service.dart`
  (Android-уведомления, пакет `flutter_local_notifications` отсутствует в зависимостях),
  `terminal_selection_overlay.dart` и `terminal_text_selection_modal.dart`
  (импортировали удалённый `xterm`).

## Что сохранено (пока)

Часть сервисов (`shizuku_bridge.dart`, `android_app_installer_service.dart`,
`system_stats_service.dart`, APK-панели сборки) оставлена: на Linux их ветки — no-op,
и удаление всех импортёров без `flutter analyze` было бы рискованным. Это следующий
этап чистки, описанный в roadmap.

## Что сохранено

Редактор, терминальный движок `conduit_vt`, AI-агент и MCP-инструменты, Git, LSP,
REST-клиент, локализация. Внутреннее имя Dart-пакета оставлено `quantum_ide`: оно
используется более чем в сотне `package:`-импортов, и его переименование на этом этапе
дало бы только шум в diff без выигрыша.

## Дальнейшие шаги (roadmap)

1. Полностью вычистить остаточные Android-сервисы из `lib/`, после чего убрать
   Android-зависимости из `pubspec.yaml`.
2. Добавить профиль устройства для Phosh/Droidian: компактный layout, тач-жесты,
   скрытие десктопных панелей на узких экранах.
3. Добавить AppImage-сборку и публикацию в Flutter/Distrobox для дистрибутивов не-deb.
4. Настроить ночные снимки (nightly) для arm64 и smoke-тест запуска на устройстве.

> ВАЖНО: так как Flutter SDK в среде разработки отсутствует, любые изменения в
> Dart-коде должны проверяться через `flutter analyze` и `flutter test` на машине,
> где SDK установлен. Скрипты в `scripts/linux/` не требуют Flutter для проверки
> синтаксиса (`bash -n`).
