import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'runtime_service.dart';

class ToolStatus {
  final String name;
  final bool isInstalled;
  final String? version;
  final String? error;

  ToolStatus({
    required this.name,
    required this.isInstalled,
    this.version,
    this.error,
  });
}

class EnvironmentState {
  final List<ToolStatus> tools;
  final bool isChecking;

  EnvironmentState({this.tools = const [], this.isChecking = false});

  EnvironmentState copyWith({List<ToolStatus>? tools, bool? isChecking}) {
    return EnvironmentState(
      tools: tools ?? this.tools,
      isChecking: isChecking ?? this.isChecking,
    );
  }
}

class EnvironmentService extends StateNotifier<EnvironmentState> {
  final Ref _ref;
  EnvironmentService(this._ref) : super(EnvironmentState()) {
    checkEnvironment();
  }

  Future<void> checkEnvironment() async {
    final runtime = _ref.read(runtimeServiceProvider);
    if (!runtime.isInitialized) {
      return;
    }

    state = state.copyWith(isChecking: true);

    // Linux tools are resolved from $PATH / standard system directories — no
    // PRoot container and no Android SDK involved.
    final tools = await Future.wait([
      _checkTool(runtime, 'dart', '--version'),
      _checkTool(runtime, 'git', '--version'),
      _checkTool(runtime, 'flutter', '--version'),
      _checkTool(runtime, 'clang', '--version'),
      _checkTool(runtime, 'cmake', '--version'),
      _checkTool(runtime, 'ninja', '--version'),
    ]);

    state = state.copyWith(tools: tools, isChecking: false);
  }

  Future<void> fixEnvironment() async {
    final runtime = _ref.read(runtimeServiceProvider);
    if (!runtime.isInitialized) return;

    state = state.copyWith(isChecking: true);

    try {
      // Linux toolchain is installed by the distribution package manager.
      // Never run privileged apt commands from the GUI: just re-check $PATH
      // and tell the user which tools are missing.
      await checkEnvironment();
      final missing =
          state.tools.where((t) => !t.isInstalled).map((t) => t.name).toList();
      if (missing.isEmpty) {
        debugPrint('[EnvironmentService] All Linux build tools are available.');
      } else {
        debugPrint(
          '[EnvironmentService] Missing tools: ${missing.join(', ')}. '
          'Install them with scripts/linux/install_deps.sh',
        );
      }
    } catch (e) {
      debugPrint('Failed to fix environment: $e');
    } finally {
      state = state.copyWith(isChecking: false);
    }
  }

  Future<ToolStatus> _checkTool(
    RuntimeService runtime,
    String name,
    String versionArgs,
  ) async {
    try {
      // `timeout` guarantees a hung flutter/dart process cannot block startup.
      final result = await runtime
          .runCommand('timeout 8 $name $versionArgs 2>&1')
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () => '__QI_TIMEOUT__',
          )
          .catchError((e) => '');

      if (result == '__QI_TIMEOUT__') {
        // Kill only our own spawned check process (same UID, no root needed).
        runtime
            .runCommand('pkill -9 -f "$name $versionArgs" 2>/dev/null || true')
            .catchError((_) => '');
        return ToolStatus(
          name: name,
          isInstalled: true,
          version: 'check timed out (possibly slow environment)',
        );
      }
      if (result.isNotEmpty) {
        return ToolStatus(
          name: name,
          isInstalled: true,
          version: result.split('\n').first.trim(),
        );
      } else {
        return ToolStatus(
          name: name,
          isInstalled: false,
          error: 'Not found in PATH',
        );
      }
    } catch (e) {
      return ToolStatus(
        name: name,
        isInstalled: false,
        error: 'Not installed',
      );
    }
  }
}

final environmentProvider =
    StateNotifierProvider<EnvironmentService, EnvironmentState>((ref) {
  // Use ref.listen to react to runtime changes without re-creating the service
  final service = EnvironmentService(ref);

  ref.listen<RuntimeService>(runtimeServiceProvider, (previous, next) {
    if (next.isInitialized && (previous == null || !previous.isInitialized)) {
      service.checkEnvironment();
    }
  }, fireImmediately: true);

  return service;
});
