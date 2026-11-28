#!/bin/bash
set -e

printf "\033[1;35m====================================================\033[0m\n"
printf "\033[1;36m  QuantumIDE Linux: Автоматическое обновление       \033[0m\n"
printf "\033[1;35m====================================================\033[0m\n\n"

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64)        DEB_ARCH="amd64"; PORT_ARCH="x64" ;;
  aarch64|arm64) DEB_ARCH="arm64"; PORT_ARCH="arm64" ;;
  *) echo "Неподдерживаемая архитектура: $ARCH"; exit 1 ;;
esac

# 1. Поиск последнего релиза в Linux-репозитории
printf "\033[1;33m[1/3] Проверка свежих обновлений на GitHub (Lesorub361/quantum_ide_linux)...\033[0m\n"
LATEST_TAG=$(curl -fsSL --max-time 10 "https://api.github.com/repos/Lesorub361/quantum_ide_linux/releases/latest" 2>/dev/null | grep '"tag_name":' | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/' || true)
if [ -z "$LATEST_TAG" ]; then
  LATEST_TAG="v1.0.0"
fi
VERSION="${LATEST_TAG#v}"

printf "  Актуальный релиз: \033[1;32m%s\033[0m (архитектура: %s)\n" "$LATEST_TAG" "$ARCH"

# 2. Скачивание .deb (или .tar.gz) в папку Загрузки
OUT_DIR="$HOME/Downloads"
[ ! -d "$OUT_DIR" ] && OUT_DIR="$HOME"

DEB_NAME="quantum-ide_${VERSION}_${DEB_ARCH}.deb"
TAR_NAME="quantum_ide-linux-${PORT_ARCH}-v${VERSION}.tar.gz"
DEB_URL="https://github.com/Lesorub361/quantum_ide_linux/releases/download/${LATEST_TAG}/${DEB_NAME}"
TAR_URL="https://github.com/Lesorub361/quantum_ide_linux/releases/download/${LATEST_TAG}/${TAR_NAME}"

printf "\033[1;33m[2/3] Загрузка обновления в %s...\033[0m\n" "$OUT_DIR"

DOWNLOADED_FILE=""
if command -v dpkg >/dev/null 2>&1 && curl -fL --retry 3 -o "${OUT_DIR}/${DEB_NAME}" "$DEB_URL" 2>/dev/null; then
  DOWNLOADED_FILE="${OUT_DIR}/${DEB_NAME}"
  printf "  \033[1;32m✔ Загружен .deb пакет:\033[0m %s\n" "$DOWNLOADED_FILE"
elif curl -fL --retry 3 -o "${OUT_DIR}/${TAR_NAME}" "$TAR_URL"; then
  DOWNLOADED_FILE="${OUT_DIR}/${TAR_NAME}"
  printf "  \033[1;32m✔ Загружен архив:\033[0m %s\n" "$DOWNLOADED_FILE"
else
  printf "  \033[1;31m✖ Не удалось скачать обновление напрямую.\033[0m\n"
  printf "  Страница релизов: https://github.com/Lesorub361/quantum_ide_linux/releases\n"
  exit 1
fi

# 3. Установка
printf "\033[1;33m[3/3] Установка...\033[0m\n"
if [[ "$DOWNLOADED_FILE" == *.deb ]]; then
  printf "  Для установки .deb выполните: \033[1;36msudo apt install -y %s\033[0m\n" "$DOWNLOADED_FILE"
else
  printf "  Распакуйте архив: \033[1;36mtar -xzf %s -C ~/Applications/quantum-ide\033[0m\n" "$DOWNLOADED_FILE"
fi
