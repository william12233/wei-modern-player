import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'settings_store.dart';

/// In-app updates from GitHub Releases.
///
/// Channels:
/// - stable: only formal releases (tag `vX.Y.Z`)
/// - preview: formal + preview prereleases (tag `vX.Y.Z-preview.N`)
///
/// Overlay-update guarantee: stable and preview builds share the same
/// applicationId and the same formal signing key, and every build gets a
/// monotonic versionCode (CI run number). A preview build can therefore be
/// installed over a stable build and vice versa. Debug-signed local builds
/// are the only exception and must be uninstalled first.
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.isPreview,
    required this.notes,
    required this.downloadUrl,
    required this.fileName,
  });

  final String version;
  final bool isPreview;
  final String notes;
  final String downloadUrl;
  final String fileName;
}

class UpdateService {
  static const _repo = 'william12233/wei-modern-player';

  /// Returns update info when a newer build exists on [channel], else null.
  static Future<UpdateInfo?> check(UpdateChannel channel) async {
    final info = await PackageInfo.fromPlatform();
    final currentBuild = int.tryParse(info.buildNumber) ?? 0;

    final res = await http.get(
      Uri.parse('https://api.github.com/repos/$_repo/releases?per_page=50'),
      headers: {'Accept': 'application/vnd.github+json'},
    ).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw HttpException('GitHub API ${res.statusCode}');
    }
    final releases =
        (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();

    UpdateInfo? best;
    for (final rel in releases) {
      if (rel['draft'] == true) continue;
      final isPreview = rel['prerelease'] == true;
      if (channel == UpdateChannel.stable && isPreview) continue;

      final tag = (rel['tag_name'] as String? ?? '').replaceFirst('v', '');
      if (!isNewer(tag, info.version, currentBuild)) continue;
      if (best != null &&
          !isNewer(tag, best.version, _previewBuild(best.version))) {
        continue;
      }

      final asset =
          _pickAsset((rel['assets'] as List).cast<Map<String, dynamic>>());
      if (asset == null) continue;
      best = UpdateInfo(
        version: tag,
        isPreview: isPreview,
        notes: rel['body'] as String? ?? '',
        downloadUrl: asset['browser_download_url'] as String,
        fileName: asset['name'] as String,
      );
    }
    return best;
  }

  /// True when running the Windows portable build (marker file shipped
  /// in the portable zip, absent from the installed build).
  static bool get isPortable =>
      Platform.isWindows &&
      File('${File(Platform.resolvedExecutable).parent.path}\\portable.txt')
          .existsSync();

  /// Downloads the update and hands it to the OS installer.
  /// Android: opens the APK (system installer performs the overlay upgrade).
  /// Windows installed: launches the setup exe, which upgrades in place
  /// (same Inno Setup AppId, settings in AppData are kept).
  /// Windows portable: downloads the zip, then a small batch script waits
  /// for this process to exit, swaps the files, and relaunches.
  static Future<void> downloadAndInstall(
    UpdateInfo update, {
    void Function(double progress)? onProgress,
  }) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${update.fileName}');
    final req = http.Request('GET', Uri.parse(update.downloadUrl));
    final res = await req.send();
    if (res.statusCode != 200) {
      throw HttpException('Download ${res.statusCode}');
    }
    final total = res.contentLength ?? 0;
    var received = 0;
    final sink = file.openWrite();
    await for (final chunk in res.stream) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0) onProgress?.call(received / total);
    }
    await sink.close();
    if (total > 0 && received != total) {
      throw StateError('下載不完整：$received / $total');
    }
    if (isPortable) {
      await _applyPortableUpdate(file);
      return;
    }
    final result = await OpenFilex.open(file.path);
    if (result.type != ResultType.done) {
      throw StateError('無法開啟安裝檔：${result.message}');
    }
  }

  static Future<void> _applyPortableUpdate(File zip) async {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final staging = Directory('${zip.parent.path}/wmp-update');
    if (staging.existsSync()) staging.deleteSync(recursive: true);
    final unzip = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      "Expand-Archive -LiteralPath '${zip.path}' "
          "-DestinationPath '${staging.path}' -Force",
    ]);
    if (unzip.exitCode != 0) {
      throw StateError('解壓更新失敗：${unzip.stderr}');
    }
    // The zip contains a single top-level folder; flatten it.
    final inner = staging.listSync().whereType<Directory>().firstOrNull;
    final source = inner?.path ?? staging.path;
    final exeName = File(Platform.resolvedExecutable).uri.pathSegments.last;
    // Wait for this process by exact PID via PowerShell. The old batch
    // version grepped tasklist output for the PID digits, which also
    // matched memory-usage numbers and looped forever.
    final script = File('${zip.parent.path}/wmp-apply-update.ps1');
    await script.writeAsString('''
\$ErrorActionPreference = 'SilentlyContinue'
Wait-Process -Id $pid -Timeout 30
Start-Sleep -Milliseconds 500
robocopy "$source" "$exeDir" /E /NFL /NDL /NJH /NJS | Out-Null
if (\$LASTEXITCODE -ge 8) {
  # Copy failed: relaunch the old build instead of a half-swapped one.
  Start-Process "$exeDir\\$exeName"
  Remove-Item \$MyInvocation.MyCommand.Path -Force
  exit 1
}
Start-Process "$exeDir\\$exeName"
Remove-Item \$MyInvocation.MyCommand.Path -Force
''');
    await Process.start(
        'powershell',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-File',
          script.path
        ],
        mode: ProcessStartMode.detached);
    exit(0);
  }

  static Map<String, dynamic>? _pickAsset(List<Map<String, dynamic>> assets) {
    bool match(String name) {
      final n = name.toLowerCase();
      if (Platform.isAndroid) return n.endsWith('.apk') && n.contains('arm64');
      if (Platform.isWindows) {
        return isPortable
            ? n.endsWith('-portable.zip')
            : n.endsWith('-setup.exe');
      }
      return false;
    }

    for (final a in assets) {
      if (match(a['name'] as String)) return a;
    }
    return null;
  }

  static int _previewBuild(String tag) {
    final m = RegExp(r'preview\.(\d+)').firstMatch(tag);
    return m == null ? 0 : int.parse(m.group(1)!);
  }

  /// Whether [remoteTag] is newer than the installed build.
  static bool isNewer(
      String remoteTag, String currentVersion, int currentBuild) {
    final remote = _parseVersion(remoteTag);
    final current = _parseVersion(currentVersion);
    final cmp = _compare(remote, current);
    if (cmp != 0) return cmp > 0;
    final m = RegExp(r'preview\.(\d+)').firstMatch(remoteTag);
    if (m == null) return false;
    return int.parse(m.group(1)!) > currentBuild;
  }

  static List<int> _parseVersion(String v) {
    final core = v.split('-').first;
    return core.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  }

  static int _compare(List<int> a, List<int> b) {
    for (var i = 0; i < 3; i++) {
      final d = (i < a.length ? a[i] : 0) - (i < b.length ? b[i] : 0);
      if (d != 0) return d;
    }
    return 0;
  }
}
