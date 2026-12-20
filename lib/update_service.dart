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

    // Publish time of the installed build's own release, when it is in
    // the list. Build order follows publish order (versionCode is the
    // monotonic CI run number), so a same-core stable published *before*
    // the installed preview is an older build even though semver ranks
    // a release above its prereleases; never offer it as a downgrade.
    DateTime? publishedOf(Map<String, dynamic> rel) =>
        DateTime.tryParse(rel['published_at'] as String? ?? '') ??
        DateTime.tryParse(rel['created_at'] as String? ?? '');
    DateTime? currentPublished;
    for (final rel in releases) {
      final tag = (rel['tag_name'] as String? ?? '').replaceFirst('v', '');
      if (tag == info.version) currentPublished = publishedOf(rel);
    }

    UpdateInfo? best;
    DateTime? bestPublished;
    for (final rel in releases) {
      if (rel['draft'] == true) continue;
      final isPreview = rel['prerelease'] == true;
      if (channel == UpdateChannel.stable && isPreview) continue;

      final tag = (rel['tag_name'] as String? ?? '').replaceFirst('v', '');
      if (!isNewer(tag, info.version, currentBuild)) continue;
      final published = publishedOf(rel);
      if (currentPublished != null &&
          published != null &&
          !published.isAfter(currentPublished)) {
        continue;
      }
      // Among eligible candidates the latest published is the newest
      // build; this orders same-core stable vs preview by build order
      // instead of semver prerelease ranking.
      if (best != null &&
          published != null &&
          bestPublished != null &&
          !published.isAfter(bestPublished)) {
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
      bestPublished = published;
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
    String win(String path) => path.replaceAll('/', r'\');
    // Batch updater launched via `start` so it fully detaches from this
    // process (a Dart detached child can die with the parent on
    // Windows). Everything is logged for diagnosis.
    final script = File('${zip.parent.path}/wmp-apply-update.bat');
    await script.writeAsString('''
@echo off
set LOG=%TEMP%\\wmp-update.log
echo [%date% %time%] waiting for pid $pid >> "%LOG%"
powershell -NoProfile -Command "Wait-Process -Id $pid -Timeout 30 -ErrorAction SilentlyContinue"
timeout /t 1 /nobreak >nul
robocopy "${win(source)}" "${win(exeDir)}" /E /NFL /NDL /NJH /NJS >> "%LOG%" 2>&1
echo robocopy exit %ERRORLEVEL% >> "%LOG%"
start "" "${win(exeDir)}\\$exeName"
del "%~f0"
''');
    await Process.start(
        'cmd', ['/c', 'start', '', '/min', win(script.path)],
        mode: ProcessStartMode.detached);
    // Give the detached updater a moment to spawn before exiting.
    await Future<void>.delayed(const Duration(milliseconds: 800));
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

  static int? _previewBuild(String tag) {
    final m = RegExp(r'preview\.(\d+)').firstMatch(tag);
    return m == null ? null : int.parse(m.group(1)!);
  }

  /// Whether [remoteTag] is newer than the installed build.
  ///
  /// Same core version: a stable release outranks its previews
  /// (0.1.0 > 0.1.0-preview.35), so preview users are offered the
  /// formal release. A preview outranks an installed stable only when
  /// it was built after it (preview N is the CI run number, same
  /// scale as [currentBuild]).
  static bool isNewer(
      String remoteTag, String currentVersion, int currentBuild) {
    final remote = _parseVersion(remoteTag);
    final current = _parseVersion(currentVersion);
    final cmp = _compare(remote, current);
    if (cmp != 0) return cmp > 0;
    final remotePreview = _previewBuild(remoteTag);
    final currentPreview = _previewBuild(currentVersion);
    if (remotePreview == null) return currentPreview != null;
    if (currentPreview == null) return remotePreview > currentBuild;
    return remotePreview > currentPreview;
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
