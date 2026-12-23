import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'settings_store.dart';
import 'l10n.dart';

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
    this.checksumsUrl,
  });

  final String version;
  final bool isPreview;
  final String notes;
  final String downloadUrl;
  final String fileName;

  /// SHA256SUMS.txt asset of the same release. The downloaded file
  /// is only installed after its SHA-256 matches the entry for
  /// [fileName]; a release without checksums is refused (fail
  /// closed) instead of installing an unverified binary.
  final String? checksumsUrl;
}

/// Parse a `sha256sum`-format checksums file into name -> hex digest.
/// Lines are `<64 hex>  <name>` (a leading `*` for binary mode and
/// directory prefixes on the name are tolerated).
Map<String, String> parseChecksums(String body) {
  final out = <String, String>{};
  for (final raw in body.split('\n')) {
    final m = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(raw.trim());
    if (m == null) continue;
    final name = m.group(2)!.trim().split('/').last.split('\\').last;
    out[name] = m.group(1)!.toLowerCase();
  }
  return out;
}

/// True when [bytes] hash to [expectedHex] (case-insensitive).
bool sha256Matches(List<int> bytes, String expectedHex) =>
    sha256.convert(bytes).toString() == expectedHex.toLowerCase();

/// Bullet lines from a GitHub release body, for the update
/// dialog's scrollable list. Headings, blank lines and markdown
/// decoration are dropped; plain non-empty lines (old releases
/// without bullets) are kept as items so nothing is hidden.
List<String> parseReleaseNotes(String body) {
  final items = <String>[];
  for (final raw in body.split('\n')) {
    var line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('- ') || line.startsWith('* ')) {
      line = line.substring(2).trim();
    }
    line = line.replaceAll('**', '').replaceAll('`', '');
    if (line.isNotEmpty) items.add(line);
  }
  return items;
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
      final published = publishedOf(rel);
      if (!isNewer(tag, info.version, currentBuild,
          remotePublished: published, currentPublished: currentPublished)) {
        continue;
      }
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
      String? checksumsUrl;
      for (final a in (rel['assets'] as List).cast<Map<String, dynamic>>()) {
        if ((a['name'] as String).toLowerCase() == 'sha256sums.txt') {
          checksumsUrl = a['browser_download_url'] as String;
        }
      }
      best = UpdateInfo(
        version: tag,
        isPreview: isPreview,
        notes: rel['body'] as String? ?? '',
        downloadUrl: asset['browser_download_url'] as String,
        fileName: asset['name'] as String,
        checksumsUrl: checksumsUrl,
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
      throw StateError(trf('下載不完整：{0} / {1}', [received, total]));
    }
    await _verifyChecksum(update, file);
    if (isPortable) {
      await _applyPortableUpdate(file);
      return;
    }
    final result = await OpenFilex.open(file.path);
    if (result.type != ResultType.done) {
      throw StateError(trf('無法開啟安裝檔：{0}', [result.message]));
    }
  }

  /// Refuse to install anything whose SHA-256 does not match the
  /// release's SHA256SUMS.txt. Missing checksums (old or tampered
  /// release) also refuse: size alone proves nothing.
  static Future<void> _verifyChecksum(UpdateInfo update, File file) async {
    final url = update.checksumsUrl;
    if (url == null) {
      throw StateError(tr('此版本沒有 SHA-256 校驗檔，拒絕安裝未驗證的更新'));
    }
    final res =
        await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw StateError(trf('校驗檔下載失敗：{0}', [res.statusCode]));
    }
    final expected = parseChecksums(res.body)[update.fileName];
    if (expected == null) {
      throw StateError(trf('校驗檔裡沒有 {0}，拒絕安裝', [update.fileName]));
    }
    final digest = await sha256.bind(file.openRead()).first;
    if (digest.toString() != expected) {
      throw StateError(tr('SHA-256 不符，檔案可能損壞或被竄改，已取消安裝'));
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
      throw StateError(trf('解壓更新失敗：{0}', [unzip.stderr]));
    }
    // The zip contains a single top-level folder; flatten it.
    final inner = staging.listSync().whereType<Directory>().firstOrNull;
    final source = inner?.path ?? staging.path;
    final exeName = File(Platform.resolvedExecutable).uri.pathSegments.last;
    // Batch updater launched via `start` so it fully detaches from this
    // process (a Dart detached child can die with the parent on
    // Windows). Everything is logged for diagnosis.
    final script = File('${zip.parent.path}/wmp-apply-update.bat');
    await script.writeAsString(portableUpdateScript(
      processId: pid,
      source: source,
      exeDir: exeDir,
      exeName: exeName,
    ));
    await Process.start('cmd', portableUpdateLaunchArgs(script.path),
        mode: ProcessStartMode.detached);
    // Give the detached updater a moment to spawn before exiting.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    exit(0);
  }

  /// The portable updater batch script.
  ///
  /// The last line must delete the script and exit in one parsed
  /// line: cmd reads a batch file line by line from disk, so a bare
  /// `del "%~f0"` as the final line makes cmd look for the next line
  /// in the now-deleted file, print 「找不到批次檔」, and drop to an
  /// interactive prompt that leaves the console window open after a
  /// successful update. `del ... & exit` is parsed whole before it
  /// runs, so cmd never reads the file again.
  static String portableUpdateScript({
    required int processId,
    required String source,
    required String exeDir,
    required String exeName,
  }) {
    String win(String path) => path.replaceAll('/', r'\');
    return '''
@echo off
set LOG=%TEMP%\\wmp-update.log
echo [%date% %time%] waiting for pid $processId >> "%LOG%"
powershell -NoProfile -Command "Wait-Process -Id $processId -Timeout 30 -ErrorAction SilentlyContinue"
timeout /t 1 /nobreak >nul
robocopy "${win(source)}" "${win(exeDir)}" /E /NFL /NDL /NJH /NJS >> "%LOG%" 2>&1
echo robocopy exit %ERRORLEVEL% >> "%LOG%"
start "" "${win(exeDir)}\\$exeName"
echo [%date% %time%] relaunched, done >> "%LOG%"
del "%~f0" & exit
''';
  }

  /// Launch arguments for the portable updater batch script.
  ///
  /// `start /b` runs it without creating a new console window (the
  /// old `/min` only minimized one, which then lingered on screen);
  /// combined with the script's final `exit`, no window is left
  /// behind once the update finishes.
  static List<String> portableUpdateLaunchArgs(String scriptPath) =>
      ['/c', 'start', '', '/b', scriptPath.replaceAll('/', r'\')];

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
  /// Core version decides first. Same core: build order decides, i.e.
  /// publish time when both are known — preview N restarts at 1 for
  /// every base version (0.1.2-preview.1), so N alone cannot rank a
  /// preview against an installed stable or a legacy preview.38.
  /// A same-core stable published after the installed preview is an
  /// update (0.1.0 over 0.1.0-preview.35); one published before it is
  /// a downgrade and is never offered.
  ///
  /// Without publish times (installed release not in the fetched
  /// list) fall back to the legacy ranking: stable outranks its
  /// previews, and preview N compares on the old CI run-number scale.
  static bool isNewer(
    String remoteTag,
    String currentVersion,
    int currentBuild, {
    DateTime? remotePublished,
    DateTime? currentPublished,
  }) {
    final remote = _parseVersion(remoteTag);
    final current = _parseVersion(currentVersion);
    final cmp = _compare(remote, current);
    if (cmp != 0) return cmp > 0;
    if (remotePublished != null && currentPublished != null) {
      return remotePublished.isAfter(currentPublished);
    }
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
