import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:quantum_ide/core/services/android_app_installer_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppUpdateInfo {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final String sha256;
  final int sizeBytes;
  final String notes;

  const AppUpdateInfo({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.sha256,
    required this.sizeBytes,
    required this.notes,
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    final rootCode = json['versionCode'] is int
        ? json['versionCode'] as int
        : int.tryParse(json['versionCode']?.toString() ?? '0') ?? 0;
    final rootName = json['versionName']?.toString() ?? '$rootCode';
    final notes = json['notes']?.toString() ?? '';

    // Find artifact (prefer Linux x64/arm64 on Linux desktop)
    final artifacts = json['artifacts'] as Map<String, dynamic>?;
    Map<String, dynamic>? artifact;
    if (artifacts != null) {
      if (Platform.isLinux) {
        final isArm = Platform.version.toLowerCase().contains('arm64') ||
            Platform.version.toLowerCase().contains('aarch64');
        artifact = (isArm
                ? (artifacts['linux_arm64'] ?? artifacts['deb_arm64'])
                : (artifacts['linux_x64'] ?? artifacts['deb_amd64']))
            as Map<String, dynamic>?;
      }
      artifact ??= (artifacts['online'] ??
          artifacts['default'] ??
          artifacts.values.firstOrNull) as Map<String, dynamic>?;
    }
    final effective = artifact ?? json;

    final url = (effective['url'] ?? effective['apkUrl'])?.toString() ?? '';
    final sha256 = (effective['sha256'] ?? '')?.toString().toLowerCase() ?? '';
    final size = effective['sizeBytes'] is int
        ? effective['sizeBytes'] as int
        : int.tryParse(effective['sizeBytes']?.toString() ?? '0') ?? 0;

    return AppUpdateInfo(
      versionCode: rootCode,
      versionName: rootName,
      apkUrl: url,
      sha256: sha256,
      sizeBytes: size,
      notes: notes,
    );
  }
}

class AppUpdateState {
  final bool isChecking;
  final AppUpdateInfo? updateInfo;
  final bool isDownloading;
  final double downloadProgress;
  final int downloadedBytes;
  final int totalBytes;
  final int speedBytesPerSec;
  final String? errorMessage;
  final String? statusMessage;
  final String? downloadedApkPath;
  final String currentVersion;
  final String currentBuildNumber;

  const AppUpdateState({
    this.isChecking = false,
    this.updateInfo,
    this.isDownloading = false,
    this.downloadProgress = 0.0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.speedBytesPerSec = 0,
    this.errorMessage,
    this.statusMessage,
    this.downloadedApkPath,
    this.currentVersion = '1.0.0',
    this.currentBuildNumber = '1',
  });

  bool get hasUpdate => updateInfo != null;

  AppUpdateState copyWith({
    bool? isChecking,
    AppUpdateInfo? updateInfo,
    bool clearUpdateInfo = false,
    bool? isDownloading,
    double? downloadProgress,
    int? downloadedBytes,
    int? totalBytes,
    int? speedBytesPerSec,
    String? errorMessage,
    bool clearError = false,
    String? statusMessage,
    String? downloadedApkPath,
    String? currentVersion,
    String? currentBuildNumber,
  }) {
    return AppUpdateState(
      isChecking: isChecking ?? this.isChecking,
      updateInfo: clearUpdateInfo ? null : (updateInfo ?? this.updateInfo),
      isDownloading: isDownloading ?? this.isDownloading,
      downloadProgress: downloadProgress ?? this.downloadProgress,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      statusMessage: statusMessage ?? this.statusMessage,
      downloadedApkPath: downloadedApkPath ?? this.downloadedApkPath,
      currentVersion: currentVersion ?? this.currentVersion,
      currentBuildNumber: currentBuildNumber ?? this.currentBuildNumber,
    );
  }
}

class AppUpdateService extends StateNotifier<AppUpdateState> {
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 30),
    headers: {
      'User-Agent': 'QuantumIDE-Updater',
    },
  ));

  static const String githubApiLatestRelease =
      'https://api.github.com/repos/Lesorub361/quantum_ide_linux/releases/latest';

  static const String githubWebLatestRelease =
      'https://github.com/Lesorub361/quantum_ide_linux/releases/latest';

  static const String defaultManifestUrl =
      'https://raw.githubusercontent.com/Lesorub361/quantum_ide_linux/main/quantum-ide-update.json';

  static bool get _isArm64 {
    final ver = Platform.version.toLowerCase();
    return ver.contains('arm64') || ver.contains('aarch64');
  }

  static String _defaultAssetUrlForTag(String tag) {
    final cleanVersion = tag.replaceFirst(RegExp(r'^[vV]'), '');
    if (Platform.isLinux) {
      final debArch = _isArm64 ? 'arm64' : 'amd64';
      return 'https://github.com/Lesorub361/quantum_ide_linux/releases/download/$tag/quantum-ide_${cleanVersion}_$debArch.deb';
    }
    return 'https://github.com/Lesorub361/quantum_ide_linux/releases/download/$tag/quantum_ide-linux-x64-v$cleanVersion.tar.gz';
  }

  AppUpdateService() : super(const AppUpdateState()) {
    _initCurrentVersion();
  }

  Future<void> _initCurrentVersion() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      state = state.copyWith(
        currentVersion: packageInfo.version,
        currentBuildNumber: packageInfo.buildNumber,
      );
    } catch (_) {}
  }

  static bool isNewerVersion(String latest, String current) {
    try {
      final cleanLatest = latest.replaceAll(RegExp(r'[^0-9.]'), '');
      final cleanCurrent = current.replaceAll(RegExp(r'[^0-9.]'), '');
      final v1 = cleanLatest.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      final v2 = cleanCurrent.split('.').map((e) => int.tryParse(e) ?? 0).toList();
      for (int i = 0; i < math.max(v1.length, v2.length); i++) {
        final num1 = i < v1.length ? v1[i] : 0;
        final num2 = i < v2.length ? v2[i] : 0;
        if (num1 > num2) return true;
        if (num1 < num2) return false;
      }
    } catch (_) {}
    return false;
  }

  Future<AppUpdateInfo?> checkForUpdates({String? customManifestUrl, bool silent = false}) async {
    state = state.copyWith(
      isChecking: true,
      clearError: true,
      statusMessage: silent ? null : 'Проверка обновлений QuantumIDE...',
    );

    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;
      final currentCode = int.tryParse(packageInfo.buildNumber) ?? 1;

      state = state.copyWith(
        currentVersion: currentVersion,
        currentBuildNumber: packageInfo.buildNumber,
      );

      // 1. Try GitHub Web Releases Redirect (NEVER rate-limited by GitHub API!)
      try {
        final redirectResponse = await _dio.get(
          githubWebLatestRelease,
          options: Options(
            followRedirects: false,
            validateStatus: (status) => status != null && status >= 200 && status < 400,
          ),
        );
        String? targetUrl;
        if (redirectResponse.statusCode == 302 || redirectResponse.statusCode == 301) {
          targetUrl = redirectResponse.headers.value('location');
        } else {
          targetUrl = redirectResponse.realUri.toString();
        }
        if (targetUrl != null && targetUrl.contains('/releases/tag/')) {
          final tag = targetUrl.split('/releases/tag/').last.trim();
          final cleanVersion = tag.replaceFirst(RegExp(r'^[vV]'), '');
          if (isNewerVersion(cleanVersion, currentVersion)) {
            final assetUrl = _defaultAssetUrlForTag(tag);

            String detailedNotes = '';
            int sizeBytes = 40 * 1024 * 1024;

            // Try to load detailed release notes from raw manifest (never rate-limited)
            try {
              final manifestRes = await _dio.get(defaultManifestUrl);
              if (manifestRes.statusCode == 200 && manifestRes.data != null) {
                final mData = manifestRes.data is Map<String, dynamic>
                    ? manifestRes.data as Map<String, dynamic>
                    : jsonDecode(manifestRes.data.toString()) as Map<String, dynamic>;
                final mNotes = mData['notes']?.toString();
                if (mNotes != null && mNotes.isNotEmpty) {
                  detailedNotes = mNotes;
                }
                final mSize = mData['artifacts']?['online']?['sizeBytes'];
                if (mSize is int && mSize > 0) {
                  sizeBytes = mSize;
                }
              }
            } catch (_) {}

            // Fallback: try GitHub release API body
            if (detailedNotes.isEmpty) {
              try {
                final ghRes = await _dio.get(githubApiLatestRelease);
                if (ghRes.statusCode == 200 && ghRes.data is Map<String, dynamic>) {
                  final body = ghRes.data['body']?.toString() ?? '';
                  if (body.isNotEmpty) {
                    detailedNotes = body;
                  }
                }
              } catch (_) {}
            }

            final finalNotes = detailedNotes.isNotEmpty
                ? detailedNotes
                : 'Доступно обновление QuantumIDE v$cleanVersion.\n'
                    'Нажмите «Скачать и установить» для обновления в 1 клик.';

            final info = AppUpdateInfo(
              versionCode: currentCode + 1,
              versionName: cleanVersion,
              apkUrl: assetUrl,
              sha256: '',
              sizeBytes: sizeBytes,
              notes: finalNotes,
            );
            state = state.copyWith(
              isChecking: false,
              updateInfo: info,
              statusMessage: 'Доступна новая версия $cleanVersion!',
            );
            return info;
          }
        }
      } catch (redirectError) {
        debugPrint('[AppUpdateService] Web redirect check fallback: $redirectError');
      }

      // 2. Try GitHub Releases API (provides exact release notes & sizes when not rate-limited)
      try {
        final ghResponse = await _dio.get(githubApiLatestRelease);
        if (ghResponse.statusCode == 200 && ghResponse.data is Map<String, dynamic>) {
          final data = ghResponse.data as Map<String, dynamic>;
          final tagName = data['tag_name']?.toString() ?? '';
          final cleanVersion = tagName.replaceFirst(RegExp(r'^[vV]'), '');
          final notes = data['body']?.toString() ?? '';
          final assets = (data['assets'] as List<dynamic>?) ?? [];

          // Look for Linux package in assets (.deb preferred, then .tar.gz)
          final debArch = _isArm64 ? 'arm64' : 'amd64';
          final tarArch = _isArm64 ? 'arm64' : 'x64';
          String assetUrl = '';
          int sizeBytes = 0;
          for (final a in assets) {
            if (a is Map<String, dynamic>) {
              final name = a['name']?.toString() ?? '';
              if (name.endsWith('_$debArch.deb')) {
                assetUrl = a['browser_download_url']?.toString() ?? '';
                sizeBytes = (a['size'] is int) ? a['size'] as int : 0;
                break;
              } else if (assetUrl.isEmpty && name.contains(tarArch) && name.endsWith('.tar.gz')) {
                assetUrl = a['browser_download_url']?.toString() ?? '';
                sizeBytes = (a['size'] is int) ? a['size'] as int : 0;
              }
            }
          }

          if (isNewerVersion(cleanVersion, currentVersion) && assetUrl.isNotEmpty) {
            final info = AppUpdateInfo(
              versionCode: currentCode + 1,
              versionName: cleanVersion,
              apkUrl: assetUrl,
              sha256: '',
              sizeBytes: sizeBytes,
              notes: notes,
            );
            state = state.copyWith(
              isChecking: false,
              updateInfo: info,
              statusMessage: 'Доступна новая версия $cleanVersion!',
            );
            return info;
          }
        }
      } catch (ghError) {
        debugPrint('[AppUpdateService] GitHub API rate-limited or unavailable, falling back to raw manifest');
      }

      // 2. Fallback to raw manifest if GitHub API failed or rate-limited
      final prefs = await SharedPreferences.getInstance();
      final manifestUrl = customManifestUrl ??
          prefs.getString('app_update_manifest_url') ??
          defaultManifestUrl;

      final response = await _dio.get(manifestUrl);
      if (response.statusCode == 200 && response.data != null) {
        final data = response.data is Map<String, dynamic>
            ? response.data as Map<String, dynamic>
            : jsonDecode(response.data.toString()) as Map<String, dynamic>;

        final info = AppUpdateInfo.fromJson(data);
        if ((info.versionCode > currentCode || isNewerVersion(info.versionName, currentVersion)) &&
            info.apkUrl.isNotEmpty) {
          state = state.copyWith(
            isChecking: false,
            updateInfo: info,
            statusMessage: 'Доступна новая версия ${info.versionName}!',
          );
          return info;
        } else {
          state = state.copyWith(
            isChecking: false,
            clearUpdateInfo: true,
            statusMessage: 'Установлена последняя версия ($currentVersion)',
          );
          return null;
        }
      } else {
        throw Exception('HTTP ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('[AppUpdateService] Check update error: $e');
      state = state.copyWith(
        isChecking: false,
        errorMessage: silent ? null : 'Не удалось проверить обновления: $e',
        statusMessage: null,
      );
      return null;
    }
  }

  Future<void> downloadAndInstallUpdate(AppUpdateInfo info) async {
    state = state.copyWith(
      isDownloading: true,
      downloadProgress: 0.0,
      downloadedBytes: 0,
      totalBytes: info.sizeBytes,
      clearError: true,
      statusMessage: 'Загрузка обновления ${info.versionName}...',
    );

    try {
      final dir = await getApplicationDocumentsDirectory();
      final updatesDir = Directory(p.join(dir.path, 'updates'));
      if (!await updatesDir.exists()) {
        await updatesDir.create(recursive: true);
      }

      final parsedUri = Uri.tryParse(info.apkUrl);
      final rawName = parsedUri != null && parsedUri.pathSegments.isNotEmpty
          ? parsedUri.pathSegments.last
          : '';
      final fileName = rawName.isNotEmpty
          ? rawName
          : (Platform.isLinux
              ? 'quantum-ide-${info.versionName}.tar.gz'
              : 'quantum-ide-${info.versionName}.apk');
      final targetFile = File(p.join(updatesDir.path, fileName));
      final partFile = File('${targetFile.path}.part');

      if (await partFile.exists()) {
        await partFile.delete();
      }

      int lastSampleTime = DateTime.now().millisecondsSinceEpoch;
      int lastSampleBytes = 0;

      await _dio.download(
        info.apkUrl,
        partFile.path,
        onReceiveProgress: (received, total) {
          final effectiveTotal = total > 0 ? total : info.sizeBytes;
          final fraction = effectiveTotal > 0 ? (received / effectiveTotal).clamp(0.0, 1.0) : 0.0;
          final now = DateTime.now().millisecondsSinceEpoch;
          final elapsed = now - lastSampleTime;

          int speed = state.speedBytesPerSec;
          if (elapsed >= 500) {
            final bytesDelta = received - lastSampleBytes;
            speed = (bytesDelta * 1000 ~/ elapsed.clamp(1, 100000));
            lastSampleTime = now;
            lastSampleBytes = received;
          }

          state = state.copyWith(
            downloadProgress: fraction,
            downloadedBytes: received,
            totalBytes: effectiveTotal,
            speedBytesPerSec: speed,
            statusMessage: 'Загрузка: ${(fraction * 100).toStringAsFixed(1)}% (${(received / 1024 / 1024).toStringAsFixed(1)} MB)',
          );
        },
      );

      // Verify SHA256 if provided
      if (info.sha256.isNotEmpty) {
        state = state.copyWith(statusMessage: 'Проверка целостности SHA-256...');
        final bytes = await partFile.readAsBytes();
        final actualSha = sha256.convert(bytes).toString().toLowerCase();
        if (actualSha != info.sha256.toLowerCase()) {
          await partFile.delete();
          throw Exception('Ошибка проверки SHA-256 (ожидалось: ${info.sha256}, получено: $actualSha)');
        }
      }

      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      await partFile.rename(targetFile.path);

      state = state.copyWith(
        isDownloading: false,
        downloadProgress: 1.0,
        downloadedApkPath: targetFile.path,
        statusMessage: Platform.isLinux
            ? 'Обновление загружено: ${targetFile.path}'
            : 'Обновление загружено. Открытие установщика...',
      );

      // 1. First attempt native direct install on Android
      if (Platform.isAndroid) {
        final installResult = await AndroidAppInstallerService().installApk(
          targetFile.path,
          launchAfterInstall: true,
        );
        if (!installResult.success) {
          await OpenFilex.open(targetFile.path);
        }
      } else if (Platform.isLinux) {
        if (targetFile.path.endsWith('.deb')) {
          await OpenFilex.open(targetFile.path);
        } else {
          await Process.start('xdg-open', [updatesDir.path], mode: ProcessStartMode.detached);
        }
      } else {
        await OpenFilex.open(targetFile.path);
      }
    } catch (e) {
      debugPrint('[AppUpdateService] Download update error: $e');
      state = state.copyWith(
        isDownloading: false,
        errorMessage: 'Ошибка загрузки обновления: $e',
        statusMessage: null,
      );
    }
  }
}

final appUpdateServiceProvider =
    StateNotifierProvider<AppUpdateService, AppUpdateState>((ref) {
  return AppUpdateService();
});
