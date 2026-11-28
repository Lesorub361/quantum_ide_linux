#!/usr/bin/env bash
# Builds the Linux release bundle for the current architecture (x64 or arm64).
set -euo pipefail

cd "$(dirname "$0")/../.."

case "$(uname -m)" in
  x86_64)  FLUTTER_ARCH="x64" ;;
  aarch64|arm64) FLUTTER_ARCH="arm64" ;;
  *) echo "ERROR: unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

if ! command -v flutter >/dev/null 2>&1; then
  echo "ERROR: flutter not found in PATH. Install the Linux SDK first." >&2
  echo "  x86_64: https://docs.flutter.dev/get-started/install/linux/desktop" >&2
  echo "  arm64:  https://docs.flutter.dev/get-started/install/linux/arm" >&2
  exit 1
fi

echo "==> Enabling Linux desktop and fetching packages"
flutter config --enable-linux-desktop
flutter pub get

echo "==> Building release bundle (${FLUTTER_ARCH})"
flutter build linux --release --no-tree-shake-icons

BUNDLE="build/linux/${FLUTTER_ARCH}/release/bundle"
if [[ ! -d "${BUNDLE}" ]]; then
  BUNDLE="$(find build/linux -type d -name bundle -path '*/release/*' | head -n 1)"
fi

if [[ ! -d "${BUNDLE}" ]]; then
  echo "ERROR: bundle directory not found after build." >&2
  exit 1
fi

echo "==> Bundle ready: ${BUNDLE}"
echo "==> Run it with: ${BUNDLE}/quantum_ide"
echo "==> Package it with: scripts/linux/package.sh ${BUNDLE}"
