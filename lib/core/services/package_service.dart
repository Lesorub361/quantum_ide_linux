import 'dart:io';
import 'dart:async';
import 'package:path/path.dart' as p;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/optional_package.dart';
import 'package:quantum_ide/features/terminal/presentation/notifiers/terminal_tabs_notifier.dart';
import 'package:quantum_ide/core/services/runtime_service.dart';
import 'package:quantum_ide/core/services/cli_installer_service.dart';
import 'package:quantum_ide/core/utils/platform_utils.dart';

class PackageService extends StateNotifier<List<OptionalPackage>> {
  final Ref _ref;
  static const _key = 'installed_packages';
  Timer? _syncTimer;
  bool _isChecking = false;

  PackageService(this._ref)
      : super(
          Platform.isAndroid
              ? defaultPackages
              : defaultPackages.where((p) => !p.androidOnly).toList(),
        ) {
    _init();
    _startPeriodicCheck();
  }

  void _startPeriodicCheck() {
    // Poll every 120s instead of 30s to save CPU and battery
    _syncTimer = Timer.periodic(const Duration(seconds: 120), (_) {
      _checkActualInstallation();
    });
  }

  Future<void> checkActualInstallation() => _checkActualInstallation();

  Future<void> _init() async {
    await _loadState();
    await _checkActualInstallation();
  }

  List<String> _getBinarySearchDirs() {
    final home = PlatformUtils.userHomeDir;
    final pathEnv = Platform.environment['PATH'] ?? '';
    final dirs = <String>{
      ...PlatformUtils.commonBinaryDirs,
      '/usr/local/lib/nodejs/bin',
      '/opt/gradle/gradle-8.13/bin',
      p.join(home, '.local', 'opt', 'gradle', 'gradle-8.13', 'bin'),
      p.join(home, 'flutter', 'bin'),
      for (final part in pathEnv.split(':'))
        if (part.trim().isNotEmpty) part.trim(),
    };
    return dirs.toList();
  }

  Future<bool> _hasCommandAsync(String cmd, List<String> searchDirs) async {
    for (final dir in searchDirs) {
      try {
        if (await File(p.join(dir, cmd)).exists()) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  Future<bool> _dirExistsSafe(String path) async {
    try {
      return await Directory(path).exists();
    } catch (_) {
      return false;
    }
  }

  Future<String> _getAndroidSdkPathAsync() async {
    if (await _dirExistsSafe('/root/android-sdk')) {
      return '/root/android-sdk';
    }
    if (await _dirExistsSafe('/usr/lib/android-sdk')) {
      return '/usr/lib/android-sdk';
    }
    final home = Platform.environment['HOME'] ?? '/root';
    final userSdk = p.join(home, 'Android', 'Sdk');
    if (await _dirExistsSafe(userSdk)) {
      return userSdk;
    }
    final runtime = _ref.read(runtimeServiceProvider);
    if (Platform.isAndroid) {
      final prootCandidates = [
        if (runtime.filesDir.isNotEmpty) p.join(runtime.filesDir, 'rootfs', 'ubuntu', 'root', 'android-sdk'),
        '/data/user/0/com.example.quantum_ide/files/rootfs/ubuntu/root/android-sdk',
        '/data/data/com.example.quantum_ide/files/rootfs/ubuntu/root/android-sdk',
      ];
      for (final candidate in prootCandidates) {
        if (await _dirExistsSafe(candidate)) return candidate;
      }
    }
    return Platform.environment['ANDROID_HOME'] ??
        Platform.environment['ANDROID_SDK_ROOT'] ??
        p.join(home, 'android-sdk');
  }

  static String _npmInstallUserSafe(String packages, {List<String> bins = const []}) {
    final linkBins = bins.isEmpty
        ? ''
        : ' && mkdir -p ~/.local/bin && for b in ${bins.join(' ')}; do '
            'if [ -x ~/.local/lib/node_modules/.bin/\$b ]; then ln -sf ~/.local/lib/node_modules/.bin/\$b ~/.local/bin/\$b; fi; '
            'done';
    return 'if [ -w /usr/local/lib/node_modules ] || [ -w "\$(npm prefix -g 2>/dev/null)/lib/node_modules" ]; then '
        'npm install -g $packages; '
        'else '
        'mkdir -p ~/.local && npm install -g --prefix ~/.local $packages$linkBins; '
        'fi';
  }

  /// Translates any [OptionalPackage] command into a clean, native Linux PC / desktop
  /// command that respects the host distro (`apt`, `pacman`, `dnf`, `zypper`),
  /// CPU architecture (`x86_64` vs `aarch64`), and user-space directories (`~/.local`, `~/flutter`, `~/Android/Sdk`).
  static String translateCommandForDesktop(
    String cmd, {
    String packageId = '',
    bool isUpdate = false,
  }) {
    if (Platform.isWindows) {
      final winMap = <String, String>{
        'git': 'winget install -e --id Git.Git',
        'python': 'winget install -e --id Python.Python.3.12',
        'nodejs': 'winget install -e --id OpenJS.NodeJS.LTS',
        'flutter': 'winget install -e --id Google.Flutter',
        'java': 'winget install -e --id EclipseAdoptium.Temurin.17.JDK',
        'jdk17': 'winget install -e --id EclipseAdoptium.Temurin.17.JDK',
        'cmake': 'winget install -e --id Kitware.CMake',
        'rust': 'winget install -e --id Rustlang.Rustup',
        'go': 'winget install -e --id GoLang.Go',
        'docker': 'winget install -e --id Docker.DockerDesktop',
      };
      if (winMap.containsKey(packageId)) return winMap[packageId]!;
      return cmd;
    }

    if (Platform.isMacOS) {
      final macMap = <String, String>{
        'git': 'brew install git',
        'python': 'brew install python',
        'nodejs': 'brew install node',
        'flutter': 'brew install --cask flutter',
        'java': 'brew install openjdk@17',
        'jdk17': 'brew install openjdk@17',
        'cmake': 'brew install cmake',
        'rust': 'brew install rustup-init && rustup-init -y',
        'go': 'brew install go',
      };
      if (macMap.containsKey(packageId)) return macMap[packageId]!;
    }

    if (Platform.isLinux) {
      final hasPacman = File('/usr/bin/pacman').existsSync();
      final hasDnf = File('/usr/bin/dnf').existsSync();
      final hasZypper = File('/usr/bin/zypper').existsSync();

      // 1. User-space & architecture-aware Linux PC commands (work on ANY distro, no sudo needed!)
      switch (packageId) {
        case 'flutter':
          return 'mkdir -p ~/.local/bin && '
              'if [ -d ~/flutter/.git ]; then '
              'cd ~/flutter && git pull && ~/flutter/bin/flutter config --enable-linux-desktop; '
              'else '
              'git clone --depth 1 -b stable https://github.com/flutter/flutter.git ~/flutter && '
              '~/flutter/bin/flutter config --enable-linux-desktop; '
              'fi && '
              'ln -sf ~/flutter/bin/flutter ~/.local/bin/flutter && '
              'ln -sf ~/flutter/bin/dart ~/.local/bin/dart && '
              '(grep -q "flutter/bin" ~/.bashrc 2>/dev/null || echo \'export PATH="\$HOME/flutter/bin:\$HOME/.local/bin:\$PATH"\' >> ~/.bashrc) && '
              '~/flutter/bin/flutter --version';
        case 'rust-arm64':
          return 'if which rustc >/dev/null 2>&1; then rustup update; '
              'else curl --proto "=https" --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y; fi && '
              'export PATH="\$HOME/.cargo/bin:\$PATH" && rustc --version && cargo --version';
        case 'antigravity-cli':
          return 'mkdir -p ~/.local/bin /tmp/agy_dl && '
              'ARCH=\$(uname -m) && '
              'if [ "\$ARCH" = "aarch64" ] || [ "\$ARCH" = "arm64" ]; then '
              'URL="https://storage.googleapis.com/antigravity-public/antigravity-cli/1.1.27-5211191891591168/linux-arm/cli_linux_arm64.tar.gz"; '
              'else '
              'URL="https://storage.googleapis.com/antigravity-public/antigravity-cli/1.1.27-5211191891591168/linux-x64/cli_linux_x64.tar.gz"; fi && '
              'curl -fL --retry 3 "\$URL" | tar -xz -C /tmp/agy_dl && '
              'mv /tmp/agy_dl/antigravity ~/.local/bin/agy && '
              'ln -sf ~/.local/bin/agy ~/.local/bin/antigravity && '
              'chmod +x ~/.local/bin/agy && rm -rf /tmp/agy_dl && ~/.local/bin/agy --version';
        case 'claude-code':
          return _npmInstallUserSafe(
            isUpdate ? '@anthropic-ai/claude-code@latest' : '@anthropic-ai/claude-code',
            bins: ['claude'],
          );
        case 'deepseek-harness':
          return _npmInstallUserSafe('@deepseek-ai/dsh@latest', bins: ['dsh', 'deepseek-harness']);
        case 'typescript-lsp':
          return _npmInstallUserSafe('typescript typescript-language-server', bins: ['typescript-language-server', 'tsc']);
        case 'html-css-lsp':
          return _npmInstallUserSafe('vscode-langservers-extracted', bins: ['vscode-html-language-server', 'vscode-css-language-server']);
        case 'yaml-json-lsp':
          return _npmInstallUserSafe('yaml-language-server vscode-langservers-extracted', bins: ['yaml-language-server', 'vscode-json-language-server']);
        case 'vue-lsp':
          return _npmInstallUserSafe('@vue/language-server', bins: ['vue-language-server']);
        case 'php-lsp':
          return _npmInstallUserSafe('intelephense', bins: ['intelephense']);
        case 'python-lsp':
          return _npmInstallUserSafe('pyright', bins: ['pyright', 'pyright-langserver']);
        case 'pnpm':
          return _npmInstallUserSafe(isUpdate ? 'pnpm@latest' : 'pnpm@9', bins: ['pnpm']);
        case 'uv':
          return isUpdate
              ? 'uv self update || (curl -LsSf https://astral.sh/uv/install.sh | sh)'
              : 'curl -LsSf https://astral.sh/uv/install.sh | sh';
        case 'bun':
          return isUpdate
              ? 'bun upgrade || (curl -fsSL https://bun.sh/install | bash)'
              : 'curl -fsSL https://bun.sh/install | bash';
        case 'flutter-distributor':
          return 'dart pub global activate flutter_distributor && mkdir -p ~/.local/bin && '
              'ln -sf ~/.pub-cache/bin/flutter_distributor ~/.local/bin/flutter_distributor 2>/dev/null || true';
        case 'markdown-lsp':
          return 'mkdir -p ~/.local/bin && ARCH=\$(uname -m) && '
              'if [ "\$ARCH" = "aarch64" ] || [ "\$ARCH" = "arm64" ]; then M_ARCH="arm64"; else M_ARCH="x64"; fi && '
              'curl -fL --retry 3 -o ~/.local/bin/marksman "https://github.com/artempyanykh/marksman/releases/latest/download/marksman-linux-\${M_ARCH}" && '
              'chmod +x ~/.local/bin/marksman && echo "Marksman installed to ~/.local/bin/marksman"';
        case 'java-lsp':
          return 'mkdir -p ~/.local/share/jdtls ~/.local/bin ~/.jdtls-workspace && '
              'curl -fL --retry 3 -o /tmp/jdtls.tar.gz https://download.eclipse.org/jdtls/snapshots/jdt-language-server-latest.tar.gz && '
              'tar -xzf /tmp/jdtls.tar.gz -C ~/.local/share/jdtls && rm -f /tmp/jdtls.tar.gz && '
              'printf "#!/bin/sh\\nLAUNCHER_JAR=\\\$(ls \$HOME/.local/share/jdtls/plugins/org.eclipse.equinox.launcher_*.jar | head -n 1)\\nexec java -jar \\\"\\\$LAUNCHER_JAR\\\" -configuration \$HOME/.local/share/jdtls/config_linux -data \$HOME/.jdtls-workspace \\\"\\\$@\\\"\\n" > ~/.local/bin/jdtls && '
              'chmod +x ~/.local/bin/jdtls && echo "JDTLS installed to ~/.local/bin/jdtls"';
        case 'kotlin-lsp':
          return 'mkdir -p ~/.local/share/kotlin-language-server ~/.local/bin && '
              'curl -fL --retry 3 -o /tmp/ktls.zip https://github.com/fwcd/kotlin-language-server/releases/latest/download/server.zip && '
              'unzip -qo /tmp/ktls.zip -d ~/.local/share/kotlin-language-server && rm -f /tmp/ktls.zip && '
              'chmod +x ~/.local/share/kotlin-language-server/server/bin/kotlin-language-server && '
              'ln -sf ~/.local/share/kotlin-language-server/server/bin/kotlin-language-server ~/.local/bin/kotlin-language-server && '
              'echo "Kotlin Language Server installed to ~/.local/bin/kotlin-language-server"';
        case 'gradle-8.13':
          return 'mkdir -p ~/.local/opt/gradle ~/.local/bin && '
              'curl -fL --retry 3 -o /tmp/gradle-8.13-bin.zip https://services.gradle.org/distributions/gradle-8.13-bin.zip && '
              'unzip -qo /tmp/gradle-8.13-bin.zip -d ~/.local/opt/gradle && rm -f /tmp/gradle-8.13-bin.zip && '
              'ln -sf ~/.local/opt/gradle/gradle-8.13/bin/gradle ~/.local/bin/gradle && ~/.local/bin/gradle -v';
        case 'cmake-3.31':
        case 'cmake-3.22':
          final ver = packageId == 'cmake-3.31' ? '3.31.0' : '3.22.1';
          return 'mkdir -p ~/.local/opt/cmake-$ver ~/.local/bin && ARCH=\$(uname -m) && '
              'if [ "\$ARCH" = "aarch64" ] || [ "\$ARCH" = "arm64" ]; then C_ARCH="linux-aarch64"; else C_ARCH="linux-x86_64"; fi && '
              'curl -fL --retry 3 -o /tmp/cmake.tar.gz "https://github.com/Kitware/CMake/releases/download/v$ver/cmake-$ver-\${C_ARCH}.tar.gz" && '
              'tar -xzf /tmp/cmake.tar.gz --strip-components=1 -C ~/.local/opt/cmake-$ver && rm -f /tmp/cmake.tar.gz && '
              'ln -sf ~/.local/opt/cmake-$ver/bin/cmake ~/.local/bin/cmake && ~/.local/bin/cmake --version';
        case 'android-sdk':
          return 'mkdir -p ~/Android/Sdk/cmdline-tools ~/Android/Sdk/licenses ~/.local/bin /tmp/cmdline-extracted && '
              'curl -fL --retry 3 -o /tmp/sdk.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip && '
              'rm -rf ~/Android/Sdk/cmdline-tools/latest && unzip -qo /tmp/sdk.zip -d /tmp/cmdline-extracted && '
              'mkdir -p ~/Android/Sdk/cmdline-tools/latest && '
              '(if [ -d /tmp/cmdline-extracted/cmdline-tools ]; then cp -r /tmp/cmdline-extracted/cmdline-tools/* ~/Android/Sdk/cmdline-tools/latest/; else cp -r /tmp/cmdline-extracted/* ~/Android/Sdk/cmdline-tools/latest/; fi) && '
              'rm -rf /tmp/sdk.zip /tmp/cmdline-extracted && chmod +x ~/Android/Sdk/cmdline-tools/latest/bin/* && '
              'yes 2>/dev/null | ~/Android/Sdk/cmdline-tools/latest/bin/sdkmanager --sdk_root=\$HOME/Android/Sdk --licenses >/dev/null 2>&1 || true && '
              '~/Android/Sdk/cmdline-tools/latest/bin/sdkmanager --sdk_root=\$HOME/Android/Sdk "platform-tools" "build-tools;34.0.0" "platforms;android-34" && '
              'ln -sf ~/Android/Sdk/cmdline-tools/latest/bin/sdkmanager ~/.local/bin/sdkmanager && '
              'ln -sf ~/Android/Sdk/platform-tools/adb ~/.local/bin/adb && '
              '(flutter config --android-sdk ~/Android/Sdk 2>/dev/null || true) && '
              'echo "Android SDK installed to ~/Android/Sdk"';
        case 'build-clean':
        case 'quantum-ide-update':
          return cmd;
      }

      if (packageId.startsWith('platform-android-')) {
        final api = packageId.replaceFirst('platform-android-', '');
        return 'yes 2>/dev/null | ~/Android/Sdk/cmdline-tools/latest/bin/sdkmanager --sdk_root=\$HOME/Android/Sdk --licenses >/dev/null 2>&1 || true && '
            '~/Android/Sdk/cmdline-tools/latest/bin/sdkmanager --sdk_root=\$HOME/Android/Sdk "platforms;android-$api"';
      }

      // 2. Distro-specific system packages (pacman / dnf / zypper / apt)
      if (hasPacman) {
        final archMap = <String, String>{
          'git': 'sudo pacman -S --noconfirm git',
          'git-lfs': 'sudo pacman -S --noconfirm git-lfs && git lfs install',
          'gh-cli': 'sudo pacman -S --noconfirm github-cli',
          'ripgrep': 'sudo pacman -S --noconfirm ripgrep',
          'python': 'sudo pacman -S --noconfirm python python-pip',
          'nodejs': 'sudo pacman -S --noconfirm nodejs npm',
          'openjdk-17': 'sudo pacman -S --noconfirm jdk17-openjdk',
          'openjdk-21': 'sudo pacman -S --noconfirm jdk21-openjdk',
          'build-essential': 'sudo pacman -S --noconfirm base-devel clang',
          'desktop-build-tools': 'sudo pacman -S --noconfirm clang cmake ninja pkgconf gtk3 libsecret xz',
          'go-lsp': 'sudo pacman -S --noconfirm go gopls',
          'clangd-lsp': 'sudo pacman -S --noconfirm clang',
          'protobuf-compiler': 'sudo pacman -S --noconfirm protobuf',
          'sqlite-dev': 'sudo pacman -S --noconfirm sqlite openssl libffi',
        };
        if (archMap.containsKey(packageId)) return archMap[packageId]!;
      } else if (hasDnf) {
        final dnfMap = <String, String>{
          'git': 'sudo dnf install -y git',
          'git-lfs': 'sudo dnf install -y git-lfs && git lfs install',
          'gh-cli': 'sudo dnf install -y gh',
          'ripgrep': 'sudo dnf install -y ripgrep',
          'python': 'sudo dnf install -y python3 python3-pip',
          'nodejs': 'sudo dnf install -y nodejs npm',
          'openjdk-17': 'sudo dnf install -y java-17-openjdk-devel',
          'openjdk-21': 'sudo dnf install -y java-21-openjdk-devel',
          'build-essential': 'sudo dnf install -y gcc gcc-c++ make clang pkgconfig',
          'desktop-build-tools': 'sudo dnf install -y clang cmake ninja-build pkgconfig gtk3-devel libsecret-devel xz-devel',
          'go-lsp': 'sudo dnf install -y golang',
          'clangd-lsp': 'sudo dnf install -y clang-tools-extra',
          'protobuf-compiler': 'sudo dnf install -y protobuf-compiler protobuf-devel',
          'sqlite-dev': 'sudo dnf install -y sqlite sqlite-devel openssl-devel libffi-devel',
        };
        if (dnfMap.containsKey(packageId)) return dnfMap[packageId]!;
      } else if (hasZypper) {
        final zypMap = <String, String>{
          'git': 'sudo zypper install -y git',
          'git-lfs': 'sudo zypper install -y git-lfs && git lfs install',
          'ripgrep': 'sudo zypper install -y ripgrep',
          'python': 'sudo zypper install -y python3 python3-pip',
          'nodejs': 'sudo zypper install -y nodejs npm',
          'openjdk-17': 'sudo zypper install -y java-17-openjdk-devel',
          'openjdk-21': 'sudo zypper install -y java-21-openjdk-devel',
          'build-essential': 'sudo zypper install -y gcc gcc-c++ make clang',
          'desktop-build-tools': 'sudo zypper install -y clang cmake ninja pkg-config gtk3-devel libsecret-devel xz-devel',
          'go-lsp': 'sudo zypper install -y go',
        };
        if (zypMap.containsKey(packageId)) return zypMap[packageId]!;
      } else {
        // Debian / Ubuntu
        final aptMap = <String, String>{
          'git': 'sudo apt-get update && sudo apt-get install -y git ca-certificates',
          'git-lfs': 'sudo apt-get update && sudo apt-get install -y git git-lfs && git lfs install',
          'ripgrep': 'sudo apt-get update && sudo apt-get install -y ripgrep',
          'python': 'sudo apt-get update && sudo apt-get install -y python3 python3-pip python3-venv python-is-python3',
          'nodejs': 'sudo apt-get update && sudo apt-get install -y nodejs npm || (curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash - && sudo apt-get install -y nodejs)',
          'openjdk-17': 'sudo apt-get update && sudo apt-get install -y openjdk-17-jdk',
          'openjdk-21': 'sudo apt-get update && sudo apt-get install -y openjdk-21-jdk',
          'build-essential': 'sudo apt-get update && sudo apt-get install -y build-essential pkg-config clang',
          'desktop-build-tools': 'sudo apt-get update && sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev liblzma-dev libepoxy-dev libjsoncpp-dev && (flutter config --enable-linux-desktop 2>/dev/null || true)',
          'go-lsp': 'sudo apt-get update && sudo apt-get install -y golang-go && go install golang.org/x/tools/gopls@latest',
          'clangd-lsp': 'sudo apt-get update && sudo apt-get install -y clangd clang-tools',
          'protobuf-compiler': 'sudo apt-get update && sudo apt-get install -y protobuf-compiler libprotobuf-dev',
          'sqlite-dev': 'sudo apt-get update && sudo apt-get install -y sqlite3 libsqlite3-dev libssl-dev libffi-dev',
        };
        if (aptMap.containsKey(packageId)) return aptMap[packageId]!;
      }
    }

    final isRoot = (Platform.environment['USER'] == 'root') || (Platform.environment['HOME'] == '/root');
    if (isRoot) {
      return cmd;
    }

    String translated = cmd;
    const lockMarker = 'ca-certificates 2>/dev/null || true ; ';
    if (translated.contains(lockMarker)) {
      final index = translated.indexOf(lockMarker);
      translated = translated.substring(index + lockMarker.length);
    } else if (translated.contains('kill -9 \$(pgrep')) {
      final parts = translated.split(' ; ');
      translated = parts
          .where((p) =>
              !p.contains('pgrep') &&
              !p.contains('/var/lib/') &&
              !p.contains('/var/cache/') &&
              !p.contains('dpkg --configure') &&
              !p.contains('export HOME=/root') &&
              !p.contains('export USER=root'))
          .join(' ; ');
    }

    translated = translated
        .replaceAll('apt update', '(sudo apt-get update -o Acquire::Retries=1 2>/dev/null || sudo apt update 2>/dev/null || true)')
        .replaceAll('apt install', 'sudo apt-get install')
        .replaceAll('/root/android-sdk', '~/Android/Sdk')
        .replaceAll('/root/flutter', '~/flutter')
        .replaceAll('/root/.bashrc', '~/.bashrc')
        .replaceAll('/root/.profile', '~/.profile')
        .replaceAll('/root/projects', '~/QuantumIDEProjects')
        .replaceAll('/root/', '~/');

    final arch = Platform.version.toLowerCase();
    if (!arch.contains('arm') && !arch.contains('aarch64')) {
      translated = translated.replaceAll('arm64', 'x64');
    }

    return translated;
  }

  String _translateCommandForPC(String cmd, {String packageId = ''}) =>
      translateCommandForDesktop(cmd, packageId: packageId);

  Future<void> markPackageInstalled(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final current = (prefs.getStringList(_key) ?? []).toSet();
    current.add(id);
    await prefs.setStringList(_key, current.toList());
    state = [for (final p in state) if (p.id == id) p..isInstalled = true else p];

    try {
      if (id == 'antigravity-cli') await prefs.setString('cli_antigravity-version', '1.3.4');
      if (id == 'claude-code') await prefs.setString('cli_claude-version', '2.1.296');
      if (id == 'deepseek-harness') await prefs.setString('cli_dsh-version', '0.2.0-rc.2');
      _ref.read(cliInstallerProvider.notifier).refreshInstalledAgents();
    } catch (_) {}

    await _checkActualInstallation();
  }

  Future<void> _checkActualInstallation() async {
    if (_isChecking) return;
    _isChecking = true;
    try {
      final runtime = _ref.read(runtimeServiceProvider);
      final isAndroid = Platform.isAndroid;
      String rootfsPath = '';
      if (isAndroid) {
        final candidatePaths = [
          if (runtime.filesDir.isNotEmpty) p.join(runtime.filesDir, 'rootfs', 'ubuntu'),
          if (runtime.filesDir.isNotEmpty) runtime.filesDir,
          '/data/user/0/com.example.quantum_ide/files/rootfs/ubuntu',
          '/data/data/com.example.quantum_ide/files/rootfs/ubuntu',
          '/data/user/0/com.quantum.ide/files/rootfs/ubuntu',
          '/data/data/com.quantum.ide/files/rootfs/ubuntu',
        ];
        for (final cp in candidatePaths) {
          if (await Directory(cp).exists()) {
            rootfsPath = cp;
            break;
          }
        }
        if (rootfsPath.isEmpty && runtime.filesDir.isNotEmpty) {
          rootfsPath = p.join(runtime.filesDir, 'rootfs', 'ubuntu');
        }
        if (rootfsPath.isEmpty) return;
      }

      final prefs = await SharedPreferences.getInstance();
      final installedIds = prefs.getStringList(_key) ?? [];

      final updatedPackages = <OptionalPackage>[];
      final sdkPath = await _getAndroidSdkPathAsync();
      final searchDirs = _getBinarySearchDirs();
      final newlyInstalledIds = <String>{};

      Future<bool> hasCmd(String cmd) => _hasCommandAsync(cmd, searchDirs);
      Future<bool> hasRootfsEntity(String relPath) async {
        if (rootfsPath.isEmpty) return false;
        try {
          final fullPath = p.join(rootfsPath, relPath);
          final type = await FileSystemEntity.type(fullPath, followLinks: false);
          return type != FileSystemEntityType.notFound;
        } catch (_) {
          return false;
        }
      }
      Future<bool> hasRootfsBin(String bin) async {
        return await hasRootfsEntity(p.join('usr', 'bin', bin)) ||
            await hasRootfsEntity(p.join('usr', 'local', 'bin', bin)) ||
            await hasRootfsEntity(p.join('bin', bin)) ||
            await hasRootfsEntity(p.join('usr', 'local', 'lib', 'nodejs', 'bin', bin)) ||
            await hasRootfsEntity(p.join('root', '.local', 'bin', bin)) ||
            await hasRootfsEntity(p.join('root', 'flutter', 'bin', bin)) ||
            await hasRootfsEntity(p.join('usr', 'lib', 'jvm', 'java-17-openjdk-arm64', 'bin', bin)) ||
            await hasRootfsEntity(p.join('usr', 'lib', 'jvm', 'java-21-openjdk-arm64', 'bin', bin));
      }

      for (final pkg in state) {
        bool exists = false;

        if (pkg.id.startsWith('platform-android-')) {
          final version = pkg.id.replaceFirst('platform-android-', '');
          exists = await Directory(p.join(sdkPath, 'platforms', 'android-$version')).exists() ||
              (isAndroid && await hasRootfsEntity(p.join('root', 'android-sdk', 'platforms', 'android-$version')));
        } else if (pkg.id.startsWith('build-tools-')) {
          final version = pkg.id.replaceFirst('build-tools-', '');
          exists = await Directory(p.join(sdkPath, 'build-tools', version)).exists() ||
              (isAndroid && await hasRootfsEntity(p.join('root', 'android-sdk', 'build-tools', version)));
        } else if (pkg.id.startsWith('cmake-')) {
          final version = pkg.id.replaceFirst('cmake-', '');
          final dirName = version == '3.6'
              ? '3.6.4111459'
              : (version == '3.10'
                  ? '3.10.2.4988404'
                  : (version == '3.18'
                      ? '3.18.1'
                      : (version == '3.22'
                          ? '3.22.1'
                          : (version == '3.31' ? '3.31.0' : version))));
          exists = await Directory(p.join(sdkPath, 'cmake', dirName)).exists() ||
              (isAndroid && await hasRootfsEntity(p.join('root', 'android-sdk', 'cmake', dirName))) ||
              (isAndroid ? await hasRootfsBin('cmake') : await hasCmd('cmake'));
        } else if (pkg.id.startsWith('ndk-')) {
          final version = pkg.id.replaceFirst('ndk-', '');
          final dirName = version == 'r21e'
              ? '21.4.7075529'
              : (version == 'r22b'
                  ? '22.1.7171670'
                  : (version == 'r23b'
                      ? '23.1.7779620'
                      : (version == 'r24'
                          ? '24.0.8215888'
                          : (version == 'r25c'
                              ? '25.1.8937393'
                              : (version == 'r26b'
                                  ? '26.1.10909125'
                                  : (version == 'r27b'
                                      ? '27.0.12077973'
                                      : (version == 'r28'
                                          ? '28.0.12433547'
                                          : (version == 'r29' ? '29.0.14206865' : version))))))));
          exists = await Directory(p.join(sdkPath, 'ndk', dirName)).exists() ||
              await Directory(p.join(sdkPath, 'ndk', version)).exists() ||
              await Directory(p.join(sdkPath, 'ndk', 'android-ndk-$version')).exists() ||
              (isAndroid &&
                  (await hasRootfsEntity(p.join('root', 'android-sdk', 'ndk', dirName)) ||
                      await hasRootfsEntity(p.join('root', 'android-sdk', 'ndk', version)) ||
                      await hasRootfsEntity(p.join('root', 'android-sdk', 'ndk', 'android-ndk-$version'))));
        } else if (!isAndroid) {
          switch (pkg.id) {
            case 'android-sdk-tools-arm64':
              exists = await hasCmd('aapt2') && await hasCmd('zipalign');
              break;
            case 'mold-linker':
              exists = await hasCmd('mold');
              break;
            case 'rust-arm64':
              exists = await hasCmd('rustc') || await hasCmd('cargo');
              break;
            case 'python':
              exists = await hasCmd('python3') || await hasCmd('python');
              break;
            case 'nodejs':
              exists = await hasCmd('node');
              break;
            case 'git':
              exists = await hasCmd('git');
              break;
            case 'git-lfs':
              exists = await hasCmd('git-lfs');
              break;
            case 'flutter':
              exists = await hasCmd('flutter');
              break;
            case 'flutter-upgrade-3.47':
              exists = installedIds.contains('flutter-upgrade-3.47');
              break;
            case 'antigravity-cli':
              exists = await hasCmd('agy') || await hasCmd('antigravity');
              break;
            case 'claude-code':
              exists = await hasCmd('claude') ||
                  await Directory('/usr/local/lib/nodejs/lib/node_modules/@anthropic-ai/claude-code').exists() ||
                  await Directory('/usr/local/lib/node_modules/@anthropic-ai/claude-code').exists();
              break;
            case 'deepseek-harness':
              exists = await hasCmd('dsh') ||
                  await hasCmd('deepseek-harness') ||
                  await Directory('/usr/local/lib/nodejs/lib/node_modules/@deepseek-ai/dsh').exists() ||
                  await Directory('/usr/local/lib/node_modules/@deepseek-ai/dsh').exists();
              break;
            case 'ollama-cli':
              exists = await hasCmd('ollama');
              break;
            case 'kilocode-cli':
              exists = await hasCmd('kilocode');
              break;
            case 'opencode-ai':
              exists = await hasCmd('opencode-ai') || await hasCmd('opencode');
              break;
            case 'build-essential':
              exists = await hasCmd('gcc') || await hasCmd('g++');
              break;
            case 'android-sdk':
              exists = await Directory(sdkPath).exists() || await hasCmd('sdkmanager');
              break;
            case 'openjdk-17':
              exists = await hasCmd('java') &&
                  (await Directory('/usr/lib/jvm').exists()
                      ? (await Directory('/usr/lib/jvm').list().any((e) => e.path.contains('17')))
                      : false);
              break;
            case 'openjdk-21':
              exists = await hasCmd('java') &&
                  (await Directory('/usr/lib/jvm').exists()
                      ? (await Directory('/usr/lib/jvm').list().any((e) => e.path.contains('21')))
                      : false);
              break;
            case 'gradle-8.13':
              final homeDirGradle = PlatformUtils.userHomeDir;
              exists = await Directory('/opt/gradle/gradle-8.13').exists() ||
                  await Directory(p.join(homeDirGradle, '.local', 'opt', 'gradle', 'gradle-8.13')).exists() ||
                  await hasCmd('gradle');
              break;
            case 'apk-signing-tools':
              exists = await hasCmd('apksigner') && await hasCmd('zipalign');
              break;
            case 'protobuf-compiler':
              exists = await hasCmd('protoc');
              break;
            case 'sqlite-dev':
              exists = await hasCmd('sqlite3') &&
                  (await File('/usr/include/sqlite3.h').exists() || installedIds.contains('sqlite-dev'));
              break;
            case 'build-fix':
              final homeDir = Platform.environment['HOME'] ?? '/root';
              final marker = File(p.join(homeDir, '.quantum_build_fix_installed'));
              final rootMarker = File('/root/.quantum_build_fix_installed');
              final hasAapt = await hasCmd('aapt') || await hasCmd('aapt2');
              exists = await marker.exists() || await rootMarker.exists() || hasAapt || installedIds.contains('build-fix');
              break;
            case 'flutter-release-engine':
              exists = true;
              break;
            case 'flutter-release-fix':
              final homeDir = Platform.environment['HOME'] ?? '/root';
              final marker = File(p.join(homeDir, '.quantum_flutter_release_fix_installed'));
              final rootMarker = File('/root/.quantum_flutter_release_fix_installed');
              final hasLd = await File('/lib64/ld-linux-x86-64.so.2').exists() ||
                  await File('/lib/x86_64-linux-gnu/ld-linux-x86-64.so.2').exists();
              exists = await marker.exists() || await rootMarker.exists() || hasLd || installedIds.contains('flutter-release-fix');
              break;
            case 'box64-emulator':
              exists = await hasCmd('box64') ||
                  await File('/usr/local/bin/box64').exists() ||
                  await File('/usr/bin/box64').exists() ||
                  installedIds.contains('box64-emulator');
              break;
            case 'vulkan-graphics':
              exists = await hasCmd('vulkaninfo') ||
                  await File('/usr/bin/vulkaninfo').exists() ||
                  installedIds.contains('vulkan-graphics');
              break;
            case 'build-clean':
              exists = installedIds.contains('build-clean');
              break;
            case 'clangd-lsp':
              exists = await hasCmd('clangd');
              break;
            case 'rust-lsp':
              exists = await hasCmd('rust-analyzer') || await hasCmd('rustc');
              break;
            case 'go-lsp':
              exists = await hasCmd('gopls') || await hasCmd('go');
              break;
            case 'ripgrep':
              exists = await hasCmd('rg');
              break;
            case 'gh-cli':
              exists = await hasCmd('gh');
              break;
            case 'java-lsp':
              final homeJdtls = PlatformUtils.userHomeDir;
              exists = await hasCmd('jdtls') ||
                  await Directory('/usr/share/jdtls').exists() ||
                  await Directory(p.join(homeJdtls, '.local', 'share', 'jdtls')).exists();
              break;
            case 'kotlin-lsp':
              final homeKtls = PlatformUtils.userHomeDir;
              exists = await hasCmd('kotlin-language-server') ||
                  await Directory('/usr/share/kotlin-language-server').exists() ||
                  await Directory(p.join(homeKtls, '.local', 'share', 'kotlin-language-server')).exists();
              break;
            case 'typescript-lsp':
              exists = await hasCmd('typescript-language-server');
              break;
            case 'html-css-lsp':
              exists = await hasCmd('html-languageserver') ||
                  await hasCmd('vscode-html-language-server') ||
                  await hasCmd('vscode-html-languageserver');
              break;
            case 'yaml-json-lsp':
              exists = await hasCmd('yaml-language-server');
              break;
            case 'markdown-lsp':
              exists = await hasCmd('marksman');
              break;
            case 'vue-lsp':
              exists = await hasCmd('vue-language-server');
              break;
            case 'php-lsp':
              exists = await hasCmd('intelephense');
              break;
            case 'python-lsp':
              exists = await hasCmd('pyright') || await hasCmd('pyright-langserver');
              break;
            case 'local-ai-qwen':
              exists = await hasCmd('llama-server') || await hasCmd('llama-cli');
              break;
            case 'uv':
              exists = await hasCmd('uv');
              break;
            case 'bun':
              exists = await hasCmd('bun');
              break;
            case 'pnpm':
              exists = await hasCmd('pnpm');
              break;
            case 'desktop-build-tools':
              exists = await hasCmd('clang') && await hasCmd('cmake') && await hasCmd('ninja');
              break;
            case 'flutter-distributor':
              exists = await hasCmd('flutter_distributor');
              break;
          }
        } else {
          // Android rootfs checks (100% async)
          switch (pkg.id) {
            case 'python':
              exists = await hasRootfsBin('python3') || await hasRootfsBin('python');
              break;
            case 'nodejs':
              exists = await hasRootfsBin('node');
              break;
            case 'git':
              exists = await hasRootfsBin('git');
              break;
            case 'git-lfs':
              exists = await hasRootfsBin('git-lfs');
              break;
            case 'flutter':
              exists = await File(p.join(rootfsPath, 'root', 'flutter', 'bin', 'flutter')).exists() ||
                  await hasRootfsBin('flutter');
              break;
            case 'flutter-upgrade-3.47':
              final verFile = File(p.join(rootfsPath, 'root', 'flutter', 'version'));
              final dartVerFile = File(p.join(rootfsPath, 'root', 'flutter', 'bin', 'cache', 'dart-sdk', 'version'));
              if (await verFile.exists()) {
                final content = await verFile.readAsString();
                if (content.contains('3.47') || content.contains('3.48') || content.contains('3.49')) {
                  exists = true;
                }
              }
              if (!exists && await dartVerFile.exists()) {
                final dartContent = await dartVerFile.readAsString();
                if (dartContent.contains('3.13') || dartContent.contains('3.14') || dartContent.contains('3.15')) {
                  exists = true;
                }
              }
              break;
            case 'antigravity-cli':
              exists = await hasRootfsBin('agy') || await hasRootfsBin('antigravity');
              break;
            case 'claude-code':
              exists = await hasRootfsBin('claude') ||
                  await Directory(p.join(rootfsPath, 'usr', 'local', 'lib', 'nodejs', 'lib', 'node_modules', '@anthropic-ai', 'claude-code')).exists() ||
                  await Directory(p.join(rootfsPath, 'usr', 'local', 'lib', 'node_modules', '@anthropic-ai', 'claude-code')).exists();
              break;
            case 'deepseek-harness':
              exists = await hasRootfsBin('dsh') ||
                  await hasRootfsBin('deepseek-harness') ||
                  await Directory(p.join(rootfsPath, 'usr', 'local', 'lib', 'nodejs', 'lib', 'node_modules', '@deepseek-ai', 'dsh')).exists() ||
                  await Directory(p.join(rootfsPath, 'usr', 'local', 'lib', 'node_modules', '@deepseek-ai', 'dsh')).exists();
              break;
            case 'ollama-cli':
              exists = await hasRootfsBin('ollama');
              break;
            case 'kilocode-cli':
              exists = await hasRootfsBin('kilocode');
              break;
            case 'opencode-ai':
              exists = await hasRootfsBin('opencode-ai') || await hasRootfsBin('opencode');
              break;
            case 'build-essential':
              exists = await hasRootfsBin('gcc') || await hasRootfsBin('g++');
              break;
            case 'android-sdk':
              final hasJava = await hasRootfsBin('java') ||
                  await hasRootfsEntity(p.join('usr', 'lib', 'jvm', 'java-17-openjdk-arm64')) ||
                  await hasRootfsEntity(p.join('usr', 'lib', 'jvm', 'java-21-openjdk-arm64')) ||
                  await hasRootfsEntity(p.join('root', 'jdk-17'));
              final hasSdkManager = await File(p.join(sdkPath, 'cmdline-tools', 'latest', 'bin', 'sdkmanager')).exists() ||
                  await hasRootfsEntity(p.join('root', 'android-sdk', 'cmdline-tools', 'latest', 'bin', 'sdkmanager')) ||
                  await hasRootfsBin('sdkmanager');
              exists = hasJava && hasSdkManager;
              break;
            case 'openjdk-21':
              exists = await Directory(p.join(rootfsPath, 'usr', 'lib', 'jvm', 'java-21-openjdk-arm64')).exists() ||
                  await Directory(p.join(rootfsPath, 'usr', 'lib', 'jvm', 'java-21-openjdk-amd64')).exists();
              break;
            case 'gradle-8.13':
              exists = await Directory(p.join(rootfsPath, 'opt', 'gradle', 'gradle-8.13')).exists() ||
                  await hasRootfsBin('gradle');
              break;
            case 'apk-signing-tools':
              exists = await hasRootfsBin('apksigner') && await hasRootfsBin('zipalign');
              break;
            case 'android-sdk-tools-arm64':
              exists = await hasRootfsBin('aapt2') && await hasRootfsBin('zipalign');
              break;
            case 'mold-linker':
              exists = await hasRootfsBin('mold');
              break;
            case 'rust-arm64':
              exists = await hasRootfsBin('rustc') ||
                  await File(p.join(rootfsPath, 'root', '.cargo', 'bin', 'rustc')).exists();
              break;
            case 'protobuf-compiler':
              exists = await hasRootfsBin('protoc');
              break;
            case 'sqlite-dev':
              exists = await hasRootfsBin('sqlite3') &&
                  await File(p.join(rootfsPath, 'usr', 'include', 'sqlite3.h')).exists();
              break;
            case 'build-fix':
              final marker = File(p.join(rootfsPath, 'root', '.quantum_build_fix_installed'));
              final hasAapt = await hasRootfsBin('aapt') || await hasRootfsBin('aapt2');
              exists = (await marker.exists()) || hasAapt || installedIds.contains('build-fix');
              break;
            case 'flutter-release-engine':
              final marker = File(p.join(rootfsPath, 'root', '.quantum_flutter_release_engine_installed'));
              final hasQemu = await hasRootfsBin('qemu-x86_64-static') ||
                  await hasRootfsEntity(p.join('usr', 'bin', 'qemu-x86_64-static')) ||
                  await hasRootfsEntity(p.join('usr', 'local', 'bin', 'qemu-x86_64-static'));
              final hasLd = await hasRootfsEntity(p.join('lib64', 'ld-linux-x86-64.so.2')) ||
                  await hasRootfsEntity(p.join('lib', 'x86_64-linux-gnu', 'ld-linux-x86-64.so.2')) ||
                  await hasRootfsEntity(p.join('lib', 'x86_64-linux-gnu', 'libc.so.6'));
              exists = (await marker.exists()) || (hasQemu && hasLd) || installedIds.contains('flutter-release-engine');
              break;
            case 'flutter-release-fix':
              final marker = File(p.join(rootfsPath, 'root', '.quantum_flutter_release_fix_installed'));
              final hasLd = await hasRootfsEntity(p.join('lib64', 'ld-linux-x86-64.so.2')) ||
                  await hasRootfsEntity(p.join('lib', 'x86_64-linux-gnu', 'ld-linux-x86-64.so.2')) ||
                  await hasRootfsEntity(p.join('lib', 'x86_64-linux-gnu', 'libc.so.6'));
              exists = (await marker.exists()) || hasLd || installedIds.contains('flutter-release-fix');
              break;
            case 'box64-emulator':
              exists = await hasRootfsBin('box64') ||
                  await File(p.join(rootfsPath, 'usr', 'local', 'bin', 'box64')).exists() ||
                  await File(p.join(rootfsPath, 'usr', 'bin', 'box64')).exists() ||
                  installedIds.contains('box64-emulator');
              break;
            case 'vulkan-graphics':
              exists = await hasRootfsBin('vulkaninfo') ||
                  await File(p.join(rootfsPath, 'usr', 'bin', 'vulkaninfo')).exists() ||
                  installedIds.contains('vulkan-graphics');
              break;
            case 'build-clean':
              exists = installedIds.contains('build-clean');
              break;
            case 'clangd-lsp':
              exists = await hasRootfsBin('clangd');
              break;
            case 'rust-lsp':
              exists = await hasRootfsBin('rust-analyzer') ||
                  await File(p.join(rootfsPath, 'root', '.cargo', 'bin', 'rust-analyzer')).exists();
              break;
            case 'go-lsp':
              exists = await hasRootfsBin('gopls') ||
                  await File(p.join(rootfsPath, 'root', 'go', 'bin', 'gopls')).exists();
              break;
            case 'ripgrep':
              exists = await hasRootfsBin('rg');
              break;
            case 'gh-cli':
              exists = await hasRootfsBin('gh');
              break;
            case 'java-lsp':
              exists = await hasRootfsBin('jdtls') ||
                  await Directory(p.join(rootfsPath, 'usr', 'share', 'jdtls')).exists();
              break;
            case 'kotlin-lsp':
              exists = await hasRootfsBin('kotlin-language-server') ||
                  await Directory(p.join(rootfsPath, 'usr', 'share', 'kotlin-language-server')).exists();
              break;
            case 'typescript-lsp':
              exists = await hasRootfsBin('typescript-language-server');
              break;
            case 'html-css-lsp':
              exists = await hasRootfsBin('vscode-html-language-server') ||
                  await hasRootfsBin('vscode-html-languageserver');
              break;
            case 'yaml-json-lsp':
              exists = await hasRootfsBin('yaml-language-server');
              break;
            case 'markdown-lsp':
              exists = await hasRootfsBin('marksman');
              break;
            case 'vue-lsp':
              exists = await hasRootfsBin('vue-language-server');
              break;
            case 'php-lsp':
              exists = await hasRootfsBin('intelephense');
              break;
            case 'python-lsp':
              exists = await hasRootfsBin('pyright-langserver') || await hasRootfsBin('pyright');
              break;
            case 'local-ai-qwen':
              exists = await hasRootfsBin('llama-server') || await hasRootfsBin('llama-cli');
              break;
            case 'uv':
              exists = await hasRootfsBin('uv') ||
                  await File(p.join(rootfsPath, 'root', '.cargo', 'bin', 'uv')).exists();
              break;
            case 'bun':
              exists = await hasRootfsBin('bun') ||
                  await File(p.join(rootfsPath, 'root', '.bun', 'bin', 'bun')).exists();
              break;
            case 'pnpm':
              exists = await hasRootfsBin('pnpm');
              break;
            case 'desktop-build-tools':
              exists = await hasRootfsBin('clang') &&
                  await hasRootfsBin('cmake') &&
                  await hasRootfsBin('ninja');
              break;
            case 'flutter-distributor':
              exists = await File(p.join(rootfsPath, 'root', '.pub-cache', 'bin', 'flutter_distributor')).exists() ||
                  await hasRootfsBin('flutter_distributor');
              break;
          }
        }

        if (exists) {
          pkg.isInstalled = true;
          newlyInstalledIds.add(pkg.id);
        } else {
          if (isAndroid &&
              installedIds.contains(pkg.id) &&
              (pkg.id == 'build-clean' ||
                  pkg.id == 'build-fix' ||
                  pkg.id == 'flutter-release-engine' ||
                  pkg.id == 'flutter-release-fix' ||
                  pkg.id == 'ndk-r28b' ||
                  pkg.id == 'box64-emulator' ||
                  pkg.id == 'vulkan-graphics' ||
                  pkg.id == 'antigravity-cli' ||
                  pkg.id == 'claude-code' ||
                  pkg.id == 'deepseek-harness' ||
                  pkg.id == 'flutter-upgrade-3.47')) {
            pkg.isInstalled = true;
            newlyInstalledIds.add(pkg.id);
          } else {
            pkg.isInstalled = false;
          }
        }
        updatedPackages.add(pkg);
      }

      if (mounted) {
        state = updatedPackages;
      }
      await prefs.setStringList(_key, newlyInstalledIds.toList());
    } finally {
      _isChecking = false;
    }
  }

  Future<void> _loadState() async {
    final prefs = await SharedPreferences.getInstance();
    final installedIds = prefs.getStringList(_key) ?? [];
    
    state = [
      for (final p in state)
        if (installedIds.contains(p.id))
          p..isInstalled = true
        else
          p
    ];
  }

  Future<void> installPackage(OptionalPackage package) async {
    final terminal = _ref.read(terminalTabsProvider.notifier);
    String command = package.command;
    if (!Platform.isAndroid) {
      command = _translateCommandForPC(command, packageId: package.id);
    }

    // Mark as installing — triggers animated spinner in the UI
    state = [for (final p in state) if (p.id == package.id) p..isInstalling = true else p];

    terminal.sendCommand(command);

    // After command dispatched to terminal, reset installing indicator
    // Actual installation status will be picked up by checkActualInstallation()
    await Future.delayed(const Duration(seconds: 3));
    state = [for (final p in state) if (p.id == package.id) p..isInstalling = false else p];
    await checkActualInstallation();
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }
}

final packageServiceProvider = StateNotifierProvider<PackageService, List<OptionalPackage>>((ref) {
  return PackageService(ref);
});
