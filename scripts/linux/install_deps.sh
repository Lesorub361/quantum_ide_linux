#!/usr/bin/env bash
# Installs the native dependencies required to build and run QuantumIDE Linux
# on x86_64 PCs, ARM64 SBCs and Linux phones (Droidian / Phosh / Mobian).
set -euo pipefail

ARCH="$(uname -m)"
echo "==> Target architecture: ${ARCH}"

if ! command -v apt-get >/dev/null 2>&1; then
  echo "ERROR: this script supports Debian/Ubuntu-based distributions only." >&2
  echo "On Fedora use: sudo dnf install clang cmake ninja-build gtk3-devel ..." >&2
  exit 1
fi

# On phones/single-board computers it is common to run these scripts with sudo.
SUDO=""
if [[ "$(id -u)" -ne 0 ]]; then
  SUDO="sudo"
fi

$SUDO apt-get update
$SUDO apt-get install -y --no-install-recommends \
  build-essential \
  clang \
  cmake \
  ninja-build \
  pkg-config \
  libgtk-3-dev \
  libglib2.0-dev \
  liblzma-dev \
  libstdc++-12-dev \
  libgl1-mesa-dev \
  libxrender-dev \
  libxrandr-dev \
  libsecret-1-dev \
  libgstreamer1.0-dev \
  libgstreamer-plugins-base1.0-dev \
  xdg-utils \
  curl \
  git

if [[ "${ARCH}" == "aarch64" || "${ARCH}" == "arm64" ]]; then
  echo "==> ARM64 detected (SBC / Linux phone)."
  echo "    For Flutter SDK use the stable arm64 tarball from https://docs.flutter.dev/get-started/install/linux/arm"
  echo "    On Droidian/Phosh you may also need: sudo apt install phosh sqlite3"
fi

echo "==> Done. Verify with: flutter doctor -v"
