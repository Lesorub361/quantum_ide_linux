#!/usr/bin/env bash
# Packages a Flutter Linux bundle into:
#   * a portable .tar.gz
#   * a Debian/Ubuntu/Mobian/Droidian .deb (amd64 or arm64)
#
# Usage: scripts/linux/package.sh [BUNDLE_DIR] [VERSION]
set -euo pipefail

BUNDLE_DIR="${1:-build/linux/$(uname -m | sed -e 's/x86_64/x64/' -e 's/aarch64/arm64/')/release/bundle}"
VERSION="${2:-1.0.0}"

if [[ ! -d "${BUNDLE_DIR}" ]]; then
  echo "ERROR: bundle not found: ${BUNDLE_DIR}" >&2
  echo "Run scripts/linux/build.sh first." >&2
  exit 1
fi

case "$(uname -m)" in
  x86_64)  DEB_ARCH="amd64"; PORT_ARCH="x64" ;;
  aarch64|arm64) DEB_ARCH="arm64"; PORT_ARCH="arm64" ;;
  *) echo "ERROR: unsupported architecture" >&2; exit 1 ;;
esac

NAME="quantum_ide-linux-${PORT_ARCH}-v${VERSION}"
DIST="dist"
OUT_TAR="${DIST}/${NAME}.tar.gz"
OUT_DEB="${DIST}/quantum-ide_${VERSION}_${DEB_ARCH}.deb"
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT

mkdir -p "${DIST}" "${STAGE}/pkg" \
  "${STAGE}/deb/DEBIAN" \
  "${STAGE}/deb/opt/quantum-ide" \
  "${STAGE}/deb/usr/bin" \
  "${STAGE}/deb/usr/share/applications" \
  "${STAGE}/deb/usr/share/icons/hicolor/256x256/apps"

echo "==> Copying bundle ${BUNDLE_DIR}"
cp -a "${BUNDLE_DIR}/." "${STAGE}/pkg/"
cp -a "${BUNDLE_DIR}/." "${STAGE}/deb/opt/quantum-ide/"

# Portable tarball (bundle contents at the archive root, as in the original project).
tar -czf "${OUT_TAR}" -C "${STAGE}/pkg" .

# Desktop integration files.
cat > "${STAGE}/deb/usr/share/applications/quantum-ide.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=QuantumIDE
GenericName=AI Code IDE
Comment=AI-powered IDE for Linux desktop and ARM devices
Exec=quantum-ide %F
TryExec=quantum-ide
Icon=quantum-ide
Terminal=false
Categories=Development;IDE;
Keywords=ide;editor;ai;code;dart;flutter;git;
StartupWMClass=com.example.quantum_ide
# Register as a handler for source files and project folders so the app shows
# up in the file manager's "Open with" dialog.
MimeType=inode/directory;text/plain;text/x-dart;text/x-chdr;text/x-csrc;text/x-c++src;text/x-python;application/javascript;application/json;text/html;text/css;text/xml;application/x-shellscript;application/x-yaml;application/toml;
EOF

if [[ -f linux/runner/quantum_ide.png ]]; then
  cp linux/runner/quantum_ide.png "${STAGE}/deb/usr/share/icons/hicolor/256x256/apps/quantum-ide.png"
fi

cat > "${STAGE}/deb/usr/bin/quantum-ide" <<'EOF'
#!/usr/bin/env bash
exec /opt/quantum-ide/quantum_ide "$@"
EOF
chmod 755 "${STAGE}/deb/usr/bin/quantum-ide"

cat > "${STAGE}/deb/DEBIAN/control" <<EOF
Package: quantum-ide
Version: ${VERSION}
Section: devel
Priority: optional
Architecture: ${DEB_ARCH}
Maintainer: Lesorub361 <https://github.com/Lesorub361>
Depends: libgtk-3-0, libglib2.0-0, libsecret-1-0, libgstreamer1.0-0, libgstreamer-plugins-base1.0-0, xdg-utils
Description: AI-powered IDE for Linux PCs, ARM boards and Linux phones
 QuantumIDE bundles a code editor, Git client, terminal, LSP bridge and
 an AI agent with MCP support in a single Flutter application.
 It runs natively on x86_64 PCs, ARM64 single-board computers and
 Linux phones with Phosh/Droidian-like environments.
EOF

# Refresh desktop/MIME caches after install/removal, otherwise the application
# is installed but does not appear in "Open with" until the next login.
cat > "${STAGE}/deb/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "configure" ]; then
  update-desktop-database /usr/share/applications 2>/dev/null || true
  if command -v update-icon-caches >/dev/null 2>&1; then
    update-icon-caches /usr/share/icons/hicolor 2>/dev/null || true
  fi
fi
EOF
cat > "${STAGE}/deb/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "remove" ]; then
  update-desktop-database /usr/share/applications 2>/dev/null || true
fi
EOF
chmod 755 "${STAGE}/deb/DEBIAN/postinst" "${STAGE}/deb/DEBIAN/postrm"

dpkg-deb --root-owner-group --build "${STAGE}/deb" "${OUT_DEB}"

echo "==> Created:"
echo "    ${OUT_TAR}"
echo "    ${OUT_DEB}"
echo "==> Install the .deb with: sudo apt install ./${OUT_DEB}"
