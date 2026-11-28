import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:quantum_ide/core/services/package_service.dart';
import 'package:quantum_ide/core/services/runtime_service.dart';
import 'package:quantum_ide/core/utils/platform_utils.dart';
import 'package:quantum_ide/models/optional_package.dart';

class PackageInstallDialog extends ConsumerStatefulWidget {
  final OptionalPackage package;
  final bool isUpdate;

  const PackageInstallDialog({
    super.key,
    required this.package,
    this.isUpdate = false,
  });

  static Future<void> show(BuildContext context, OptionalPackage package, {bool isUpdate = false}) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PackageInstallDialog(package: package, isUpdate: isUpdate),
    );
  }

  @override
  ConsumerState<PackageInstallDialog> createState() => _PackageInstallDialogState();
}

class _PackageInstallDialogState extends ConsumerState<PackageInstallDialog> {
  final List<String> _logs = [];
  final ScrollController _scrollController = ScrollController();
  Process? _process;
  StreamingCommand? _streamingCommand;
  bool _isRunning = true;
  bool _isSuccess = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _startProcess();
  }

  @override
  void dispose() {
    _process?.kill(ProcessSignal.sigkill);
    _streamingCommand?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _isNoisyLog(String text) {
    final lower = text.toLowerCase();
    if (lower.contains("proot warning: can't sanitize binding")) return true;
    if (lower.contains('apt does not have a stable cli interface')) return true;
    if (lower.contains('debconf: delaying package configuration')) return true;
    if (lower.contains('/proc/self/fd/')) return true;
    if (lower.contains('scanning processes')) return true;
    if (lower.contains('unable to resolve host')) return true;
    return false;
  }

  bool _isHarmlessInfo(String text) {
    final lower = text.toLowerCase();
    return lower.contains('get:') ||
        lower.contains('hit:') ||
        lower.contains('unpacking') ||
        lower.contains('setting up') ||
        lower.contains('selecting previously') ||
        lower.contains('progress:') ||
        lower.contains('picked up _java_options') ||
        lower.contains('update-alternatives') ||
        lower.contains('processing triggers') ||
        lower.contains('updating certificates') ||
        lower.contains('running hooks') ||
        lower.contains('done.');
  }

  static final _ansiRegex = RegExp(r'\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07]*\x07|[()][A-Za-z0-9])');
  String _cleanAnsi(String text) => text.replaceAll(_ansiRegex, '');

  String _adaptCommandForNativeRoot(String command, String filesDir) {
    final nativeHome = '$filesDir/home';
    final nativeTmp = '$filesDir/tmp';
    final nativeBin = '$filesDir/bin';

    var adapted = command;
    const lockMarker = 'ca-certificates 2>/dev/null || true ; ';
    if (adapted.contains(lockMarker)) {
      adapted = adapted.substring(adapted.indexOf(lockMarker) + lockMarker.length);
    } else if (adapted.contains('kill -9 \$(pgrep')) {
      final parts = adapted.split(' ; ');
      adapted = parts
          .where((part) =>
              !part.contains('pgrep') &&
              !part.contains('/var/lib/') &&
              !part.contains('/var/cache/') &&
              !part.contains('dpkg --configure') &&
              !part.contains('dpkg --remove') &&
              !part.contains('apt-get install -f') &&
              !part.contains('export HOME=/root') &&
              !part.contains('export USER=root'))
          .join(' ; ');
    }

    adapted = adapted
        .replaceAll('(/bin/bash /root/setup-arm64.sh 2>/dev/null || true)', 'true')
        .replaceAll('/bin/bash /root/setup-arm64.sh', 'true')
        .replaceAll('/root/setup-arm64.sh', 'true')
        .replaceAll('/root/', '$nativeHome/')
        .replaceAll('/root', nativeHome)
        .replaceAll('/tmp/', '$nativeTmp/')
        .replaceAll('/usr/local/bin/', '$nativeBin/')
        .replaceAll('/usr/local/bin', nativeBin);

    // Replace `apt update && apt install ...` or `apt-get install ...` with a Termux/AGY `pkg` or tool-check shim
    adapted = adapted.replaceAllMapped(
      RegExp(r'(?:apt-get|apt)\s+update\s*&&\s*(?:apt-get|apt)\s+install\s+(?:--reinstall\s+)?(?:-y\s+)?[^;&|]+'),
      (_) => '_q_native_pkg_check',
    );
    adapted = adapted.replaceAllMapped(
      RegExp(r'(?:apt-get|apt)\s+install\s+(?:--reinstall\s+)?(?:-y\s+)?(?:--no-install-recommends\s+)?[^;&|]+'),
      (_) => '_q_native_pkg_check',
    );

    final prelude =
        'mkdir -p "$filesDir/home" "$filesDir/tmp" "$filesDir/bin" 2>/dev/null || true; '
        'export HOME="$filesDir/home" TMPDIR="$filesDir/tmp" TEMP="$filesDir/tmp"; '
        '_q_native_pkg_check() { '
        'if command -v pkg >/dev/null 2>&1; then return 0; fi; '
        'if command -v git >/dev/null 2>&1 && command -v curl >/dev/null 2>&1; then return 0; fi; '
        'echo "⚠️ В режиме Native Root Kernel (без Ubuntu) пакетный менеджер apt недоступен."; '
        'echo "💡 Установите Termux или переключитесь на Ubuntu 24.04 PRoot в настройках среды."; '
        'return 1; '
        '}; ';

    return '$prelude$adapted';
  }

  Future<void> _startProcess() async {
    setState(() {
      _isRunning = true;
      _isSuccess = false;
      _errorMessage = null;
      _logs.clear();
      _logs.add('🚀 [QuantumIDE] Запуск установки: ${widget.package.name}...');
      if (widget.isUpdate) {
        _logs.add('🔄 Режим: Обновление / переустановка пакета');
      }
    });

    final runtime = ref.read(runtimeServiceProvider);
    String command = widget.package.command;

    if (widget.isUpdate) {
      if (widget.package.id == 'antigravity-cli') {
        command = 'agy update || (ARCH=\$(uname -m) && if [ "\$ARCH" = "aarch64" ] || [ "\$ARCH" = "arm64" ]; then URL="https://storage.googleapis.com/antigravity-public/antigravity-cli/1.1.27-5211191891591168/linux-arm/cli_linux_arm64.tar.gz"; else URL="https://storage.googleapis.com/antigravity-public/antigravity-cli/1.1.27-5211191891591168/linux-x64/cli_linux_x64.tar.gz"; fi && mkdir -p /tmp/agy_dl && (curl -k -fL --retry 3 "\$URL" || wget --no-check-certificate -qO- "\$URL") | tar -xz -C /tmp/agy_dl && mkdir -p /usr/local/bin && mv /tmp/agy_dl/antigravity /usr/local/bin/agy && ln -sf /usr/local/bin/agy /usr/local/bin/antigravity && chmod +x /usr/local/bin/agy && rm -rf /tmp/agy_dl && echo "Antigravity CLI updated successfully")';
      } else if (widget.package.id == 'claude-code') {
        command = 'npm install -g @anthropic-ai/claude-code@latest';
      } else if (widget.package.id == 'deepseek-harness') {
        command = 'npm install -g @deepseek-ai/dsh@latest';
      } else if (widget.package.id == 'kilocode-cli') {
        command = 'npm install -g @kilocode/cli@latest';
      } else if (widget.package.id == 'opencode-ai') {
        command = 'npm install -g opencode-ai@latest';
      } else if (widget.package.id == 'flutter') {
        command = 'if [ -d /root/flutter/.git ]; then cd /root/flutter && git pull && /root/flutter/bin/flutter precache; else ${widget.package.command}; fi';
      } else if (widget.package.id == 'python') {
        command = 'export HOME=/root ; export USER=root ; apt update && apt install --reinstall -y python3 python3-pip python-is-python3';
      } else if (widget.package.id == 'git') {
        command = 'export HOME=/root ; export USER=root ; apt update && apt install --reinstall -y git ca-certificates';
      } else if (widget.package.id == 'nodejs') {
        command = 'export HOME=/root ; export USER=root ; curl -4 -fsSL https://deb.nodesource.com/setup_20.x | bash - && apt install -y --reinstall nodejs';
      } else if (widget.package.id == 'build-essential') {
        command = 'export HOME=/root ; export USER=root ; apt update && apt install --reinstall -y build-essential';
      } else if (widget.package.id == 'uv') {
        command = 'uv self update || (curl -LsSf https://astral.sh/uv/install.sh | sh)';
      } else if (widget.package.id == 'bun') {
        command = 'bun upgrade || (curl -fsSL https://bun.sh/install | bash)';
      } else if (widget.package.id == 'pnpm') {
        command = 'npm install -g pnpm@latest';
      } else if (widget.package.id == 'flutter-distributor') {
        command = 'dart pub global activate flutter_distributor';
      } else {
        // Run full package command for SDK components, LSPs, etc.
        command = widget.package.command;
      }
    }

    try {
      if (Platform.isAndroid || Platform.isIOS) {
        final isNativeRoot = Platform.isAndroid && runtime.useNativeRootMode;
        if (isNativeRoot) {
          command = _adaptCommandForNativeRoot(command, runtime.filesDir);
          _logs.add('📦 Окружение: Android Native Root Kernel (su)');
        } else {
          _logs.add('📦 Окружение: Android PRoot userspace');
        }
        _logs.add('\$ $command\n');

        _streamingCommand = runtime.runCommandStream(
          command,
          onLine: (line, {bool isError = false, bool replace = false}) {
            if (mounted) {
              final cleaned = _cleanAnsi(line);
              if (cleaned.trim().isNotEmpty && !_isNoisyLog(cleaned)) {
                final markAsError = isError && !_isHarmlessInfo(cleaned);
                setState(() {
                  if (replace && _logs.isNotEmpty) {
                    _logs[_logs.length - 1] = markAsError ? '⚠️ $cleaned' : cleaned;
                  } else {
                    _logs.add(markAsError ? '⚠️ $cleaned' : cleaned);
                  }
                });
                _scrollToBottom();
              }
            }
          },
        );

        final exitCode = await _streamingCommand!.exitCode;
        _streamingCommand = null;

        if (mounted) {
          setState(() {
            _isRunning = false;
            if (exitCode == 0) {
              _isSuccess = true;
              _logs.add('✨ [QuantumIDE] Пакет ${widget.package.name} успешно установлен!');
            } else {
              _isSuccess = false;
              _errorMessage = 'Процесс завершился с кодом $exitCode';
              _logs.add('❌ Ошибка: $_errorMessage');
            }
          });
          _scrollToBottom();

          if (_isSuccess) {
            await ref.read(packageServiceProvider.notifier).markPackageInstalled(widget.package.id);
          }
        }
      } else {
        // Desktop Linux/macOS/Windows
        _logs.add('💻 Окружение: Нативная система (${Platform.operatingSystem})');

        final desktopCmd = PackageService.translateCommandForDesktop(
          command,
          packageId: widget.package.id,
          isUpdate: widget.isUpdate,
        );

        final env = Map<String, String>.from(Platform.environment);
        final pathParts = <String>{
          ...PlatformUtils.commonBinaryDirs,
          if ((env['PATH'] ?? '').isNotEmpty) ...env['PATH']!.split(':'),
        };
        env['PATH'] = pathParts.join(':');

        _logs.add('\$ $desktopCmd\n');

        final isRoot = (Platform.environment['USER'] == 'root') ||
            (Platform.environment['HOME'] == '/root');
        final needsSudo = Platform.isLinux &&
            !isRoot &&
            RegExp(r'(^|\s|&&|\|)sudo\s').hasMatch(desktopCmd);

        String? sudoPassword;
        bool usePkexec = false;
        if (needsSudo) {
          bool hasPasswordlessSudo = false;
          try {
            final check = await Process.run('sudo', ['-n', 'true']);
            hasPasswordlessSudo = check.exitCode == 0;
          } catch (_) {}

          if (!hasPasswordlessSudo) {
            if (await File('/usr/bin/pkexec').exists()) {
              usePkexec = true;
            } else if (mounted) {
              sudoPassword = await _promptSudoPassword();
              if (sudoPassword == null) {
                if (mounted) {
                  setState(() {
                    _isRunning = false;
                    _isSuccess = false;
                    _errorMessage = 'Установка отменена пользователем (требуется пароль sudo)';
                    _logs.add('🛑 $_errorMessage');
                  });
                }
                return;
              }
            }
          }
        }

        if (usePkexec) {
          final stripped = desktopCmd.replaceAll(RegExp(r'\bsudo\s+(-E\s+)?'), '');
          _process = await Process.start(
            'pkexec',
            ['bash', '-c', stripped],
            environment: env,
          );
        } else if (sudoPassword != null) {
          final withStdinSudo = desktopCmd.replaceAll(
            RegExp(r'\bsudo\s+'),
            'sudo -S -p "" ',
          );
          _process = await Process.start(
            'bash',
            ['-c', withStdinSudo],
            environment: env,
          );
          _process!.stdin.writeln(sudoPassword);
          await _process!.stdin.flush();
        } else {
          _process = await Process.start(
            'bash',
            ['-c', desktopCmd],
            environment: env,
          );
        }

        _process!.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          if (mounted) {
            setState(() {
              _logs.add(_cleanAnsi(line));
            });
            _scrollToBottom();
          }
        });

        _process!.stderr
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          if (mounted) {
            final cleaned = _cleanAnsi(line);
            if (cleaned.trim().isNotEmpty && !_isNoisyLog(cleaned)) {
              final markAsError = !_isHarmlessInfo(cleaned);
              setState(() {
                _logs.add(markAsError ? '⚠️ $cleaned' : cleaned);
              });
              _scrollToBottom();
            }
          }
        });

        final exitCode = await _process!.exitCode;
        _process = null;

        if (mounted) {
          setState(() {
            _isRunning = false;
            if (exitCode == 0) {
              _isSuccess = true;
              _logs.add('✨ [QuantumIDE] Пакет ${widget.package.name} успешно установлен!');
            } else {
              _isSuccess = false;
              _errorMessage = 'Процесс завершился с кодом $exitCode';
              _logs.add('❌ Ошибка: $_errorMessage');
            }
          });
          _scrollToBottom();

          if (_isSuccess) {
            await ref.read(packageServiceProvider.notifier).markPackageInstalled(widget.package.id);
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRunning = false;
          _isSuccess = false;
          _errorMessage = e.toString();
          _logs.add('❌ Критическая ошибка выполнения: $e');
        });
        _scrollToBottom();
      }
    }
  }

  Future<String?> _promptSudoPassword() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161B26),
        title: Text(
          'Требуются права администратора (sudo)',
          style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Для установки системного пакета «${widget.package.name}» введите пароль пользователя:',
              style: GoogleFonts.inter(fontSize: 12.5, color: Colors.white70),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              obscureText: true,
              autofocus: true,
              style: GoogleFonts.jetBrainsMono(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Пароль sudo',
                hintStyle: const TextStyle(color: Colors.white38),
                filled: true,
                fillColor: const Color(0xFF0D1017),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onSubmitted: (val) => Navigator.of(ctx).pop(val),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Продолжить'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  void _stopProcess() {
    _streamingCommand?.cancel();
    _streamingCommand = null;
    _process?.kill(ProcessSignal.sigterm);
    Future.delayed(const Duration(milliseconds: 300), () {
      _process?.kill(ProcessSignal.sigkill);
      _process = null;
    });
    setState(() {
      _isRunning = false;
      _logs.add('🛑 Установка прервана пользователем.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.of(context).size;
    final isDesktop = size.width >= 720;
    final maxHeight = (size.height * 0.88).clamp(320.0, 680.0);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 32 : 16,
        vertical: isDesktop ? 32 : 16,
      ),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: 680,
          maxHeight: maxHeight,
        ),
        width: isDesktop ? 680 : double.infinity,
        height: isDesktop ? 540 : maxHeight,
        decoration: BoxDecoration(
          color: const Color(0xFF10141D),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: _isRunning
                ? Colors.cyanAccent.withValues(alpha: 0.3)
                : (_isSuccess ? Colors.greenAccent.withValues(alpha: 0.3) : Colors.redAccent.withValues(alpha: 0.3)),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.6),
              blurRadius: 30,
              spreadRadius: 4,
            ),
          ],
        ),
        child: Column(
          children: [
            // Top Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF161B26),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(widget.package.icon, color: theme.colorScheme.primary, size: 20),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isUpdate ? 'Обновление: ${widget.package.name}' : 'Установка: ${widget.package.name}',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.package.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(fontSize: 11, color: Colors.white60),
                        ),
                      ],
                    ),
                  ),
                  if (_isRunning)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.cyanAccent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.cyanAccent),
                          ),
                          const SizedBox(width: 8),
                          Text('Выполняется...', style: GoogleFonts.inter(fontSize: 11, color: Colors.cyanAccent, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    )
                  else if (_isSuccess)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.greenAccent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.greenAccent.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(LucideIcons.circle_check, size: 14, color: Colors.greenAccent),
                          const SizedBox(width: 6),
                          Text('Установлено', style: GoogleFonts.inter(fontSize: 11, color: Colors.greenAccent, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(LucideIcons.circle_alert, size: 14, color: Colors.redAccent),
                          const SizedBox(width: 6),
                          Text('Ошибка', style: GoogleFonts.inter(fontSize: 11, color: Colors.redAccent, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                ],
              ),
            ),

            if (_isRunning)
              const LinearProgressIndicator(
                backgroundColor: Color(0xFF161B26),
                valueColor: AlwaysStoppedAnimation<Color>(Colors.cyanAccent),
                minHeight: 2,
              ),

            // Console Log Box
            Expanded(
              child: Container(
                color: const Color(0xFF0D1017),
                padding: const EdgeInsets.all(16),
                child: SelectionArea(
                  child: ListView.builder(
                    controller: _scrollController,
                    itemCount: _logs.length,
                    itemBuilder: (context, index) {
                      final line = _logs[index];
                      Color color = Colors.white70;
                      if (line.startsWith('🚀') || line.startsWith('📦') || line.startsWith('💻')) {
                        color = Colors.cyanAccent;
                      } else if (line.startsWith('✨') || line.startsWith('✅')) {
                        color = Colors.greenAccent;
                      } else if (line.startsWith('❌') || line.startsWith('⚠️')) {
                        color = Colors.redAccent;
                      } else if (line.startsWith('\$')) {
                        color = Colors.amberAccent;
                      }

                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1.5),
                        child: Text(
                          line,
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11.5,
                            color: color,
                            height: 1.35,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),

            // Bottom Actions Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF161B26),
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(20)),
                border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (_isRunning)
                    TextButton.icon(
                      icon: const Icon(LucideIcons.square, size: 14, color: Colors.redAccent),
                      label: Text('Остановить', style: GoogleFonts.inter(fontSize: 12, color: Colors.redAccent, fontWeight: FontWeight.w600)),
                      onPressed: _stopProcess,
                    )
                  else if (!_isSuccess)
                    TextButton.icon(
                      icon: const Icon(LucideIcons.rotate_ccw, size: 14, color: Colors.cyanAccent),
                      label: Text('Повторить', style: GoogleFonts.inter(fontSize: 12, color: Colors.cyanAccent, fontWeight: FontWeight.w600)),
                      onPressed: _startProcess,
                    )
                  else
                    const SizedBox.shrink(),

                  Row(
                    children: [
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isSuccess ? Colors.greenAccent.withValues(alpha: 0.2) : Colors.white12,
                          foregroundColor: _isSuccess ? Colors.greenAccent : Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _isRunning ? null : () => Navigator.pop(context),
                        child: Text(
                          _isSuccess ? 'Готово' : 'Закрыть',
                          style: GoogleFonts.inter(fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
