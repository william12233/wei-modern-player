/// Shared "open this media" logic for every entry point:
/// Android VIEW/SEND intents, Windows file association / command line,
/// single-instance forwarding, drag-and-drop and the in-app picker.
///
/// Pure Dart on purpose: parsing and classification are unit-tested
/// without a device, and the same extension lists drive the Android
/// intent-filters (tool/patch_platforms.py) and the Windows registry
/// associations (installer/wmp.iss). A test cross-checks all three
/// lists so they can never silently drift apart.
library;

import 'crash_log.dart';

/// Video extensions WMP registers / accepts. libmpv plays far more
/// than this; these are the ones worth claiming as a default player.
const List<String> videoExtensions = [
  'mp4',
  'mkv',
  'avi',
  'mov',
  'webm',
  'ts',
  'm2ts',
  'mts',
  'wmv',
  'flv',
  'mpg',
  'mpeg',
  'm4v',
  '3gp',
  '3g2',
  'rmvb',
  'rm',
  'vob',
  'ogv',
  'f4v',
  'asf',
  'divx',
  'm2v',
  'mp2',
  'mpv',
  'qt',
  'amv',
  'mxf',
];

/// Audio extensions (audio-only playback is a main-player basic).
const List<String> audioExtensions = [
  'mp3',
  'flac',
  'wav',
  'aac',
  'ogg',
  'oga',
  'opus',
  'm4a',
  'wma',
  'ape',
  'aif',
  'aiff',
  'mid',
  'midi',
  'mka',
  'ac3',
  'dts',
  'eac3',
  'mp2a',
  'ra',
  'wv',
  'tta',
  'dsf',
  'dff',
];

const List<String> mediaExtensions = [...videoExtensions, ...audioExtensions];

const Set<String> _videoExtSet = {...videoExtensions};
const Set<String> _audioExtSet = {...audioExtensions};

/// MIME types claimed in Android intent-filters. Wildcards cover the
/// gallery/file-manager case; the explicit list covers senders that
/// use concrete or legacy types (e.g. application/x-matroska).
const List<String> videoMimeTypes = [
  'video/*',
  'application/x-matroska',
  'application/mxf',
  'video/x-matroska',
];

const List<String> audioMimeTypes = [
  'audio/*',
  'application/ogg',
  'application/x-flac',
];

/// Subtitle sidecar extensions (drag-drop / picker, not association).
const List<String> subtitleExtensions = [
  'srt',
  'ass',
  'ssa',
  'vtt',
  'sub',
  'smi',
  'sbv',
  'ttml',
];

enum OpenSourceKind { file, contentUri, network, unknown }

/// One item to play. [source] is what the engine opens (a path, an
/// http(s) URL, or — after native preparation — an fd:// URI or a
/// cache copy). [identity] is the stable key for resume/history:
/// for content:// it stays the original URI even when [source] is a
/// temporary fd or cache file, so resume survives across sessions.
class OpenItem {
  const OpenItem({
    required this.source,
    required this.title,
    this.identity,
    this.mimeType,
    this.sizeBytes,
    this.httpHeaders = const {},
    this.subtitleSource,
  });

  final String source;
  final String title;
  final String? identity;
  final String? mimeType;
  final int? sizeBytes;

  /// Auth headers for network streaming (WebDAV). In-memory only:
  /// never serialised (toJson omits them), never part of the
  /// resume/history identity, so a password cannot leak into
  /// preferences or logs through an open item.
  final Map<String, String> httpHeaders;

  /// Same-name remote subtitle URL resolved by the remote browser
  /// (the local sidecar scan cannot see a server folder). Loaded
  /// by the player under the same auto-load setting as local
  /// sidecars.
  final String? subtitleSource;

  String get resumeKey => identity ?? source;
  OpenSourceKind get kind => classifySource(source);
  bool get isAudio => isAudioSource(source, mimeType: mimeType);

  OpenItem copyWith({String? source, String? title}) => OpenItem(
        source: source ?? this.source,
        title: title ?? this.title,
        identity: identity ?? this.source,
        mimeType: mimeType,
        sizeBytes: sizeBytes,
        httpHeaders: httpHeaders,
        subtitleSource: subtitleSource,
      );

  Map<String, Object?> toJson() => {
        'source': source,
        'title': title,
        'identity': identity,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
      };

  static OpenItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final source = raw['source'];
    if (source is! String || source.isEmpty) return null;
    return OpenItem(
      source: source,
      title: (raw['title'] as String?) ?? titleForSource(source),
      identity: raw['identity'] as String?,
      mimeType: raw['mimeType'] as String?,
      sizeBytes: (raw['sizeBytes'] as num?)?.toInt(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is OpenItem && other.resumeKey == resumeKey;
  @override
  int get hashCode => resumeKey.hashCode;
  @override
  String toString() => 'OpenItem($source)';
}

String extensionOf(String source) {
  // Strip query/fragment for URLs; keep Windows paths intact.
  var s = source;
  final q = s.indexOf('?');
  if (q >= 0 && (s.startsWith('http://') || s.startsWith('https://'))) {
    s = s.substring(0, q);
  }
  final name = s.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

bool isVideoExtension(String ext) => _videoExtSet.contains(ext.toLowerCase());
bool isAudioExtension(String ext) => _audioExtSet.contains(ext.toLowerCase());
bool isMediaExtension(String ext) =>
    isVideoExtension(ext) || isAudioExtension(ext);
bool isSubtitleExtension(String ext) =>
    subtitleExtensions.contains(ext.toLowerCase());

bool isAudioSource(String source, {String? mimeType}) {
  if (mimeType != null) {
    if (mimeType.startsWith('audio/')) return true;
    if (mimeType.startsWith('video/')) return false;
  }
  return isAudioExtension(extensionOf(source));
}

OpenSourceKind classifySource(String source) {
  final lower = source.toLowerCase();
  if (lower.startsWith('content://')) return OpenSourceKind.contentUri;
  if (lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('rtsp://') ||
      lower.startsWith('rtmp://')) {
    return OpenSourceKind.network;
  }
  if (lower.startsWith('file://')) return OpenSourceKind.file;
  if (source.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(source)) {
    return OpenSourceKind.file;
  }
  return OpenSourceKind.unknown;
}

/// Human title for a source when the sender gave no display name.
String titleForSource(String source) {
  if (source.startsWith('http://') ||
      source.startsWith('https://') ||
      source.startsWith('content://')) {
    final uri = Uri.tryParse(source);
    final last = uri?.pathSegments.lastOrNull;
    if (last != null && last.isNotEmpty) {
      // pathSegments is already percent-decoded; a literal % in the
      // name must not throw here.
      try {
        return Uri.decodeComponent(last);
      } catch (e, st) {
        CrashLog.recordCaught('open_request.dart:226', e, st);
        return last;
      }
    }
    return uri?.host ?? source;
  }
  final name = source.split(RegExp(r'[/\\]')).last;
  return name.isEmpty ? source : name;
}

/// file:// URI -> plain path (Windows drive letters included).
String fileUriToPath(String uri) {
  final parsed = Uri.tryParse(uri);
  if (parsed == null || parsed.scheme != 'file') return uri;
  try {
    return parsed.toFilePath();
  } catch (e, st) {
    CrashLog.recordCaught('open_request.dart:242', e, st);
    return Uri.decodeComponent(parsed.path);
  }
}

/// Parse Windows command-line arguments into open items.
/// [exists] is injected so this stays pure/testable; the app passes
/// File(...).existsSync. Rules:
/// - surrounding quotes stripped (some launchers double-quote),
/// - flags (-x, /x) ignored, except a lone path that exists,
/// - existing files accepted even with an unlisted extension
///   (libmpv decides; the user explicitly opened it),
/// - http(s) URLs accepted (stream links from browsers/shortcuts),
/// - duplicates removed, order preserved (multi-select = queue).
List<OpenItem> parseCommandLineArgs(
  List<String> args, {
  required bool Function(String path) exists,
}) {
  final items = <OpenItem>[];
  final seen = <String>{};
  for (var raw in args) {
    var arg = raw.trim();
    if (arg.length >= 2 && arg.startsWith('"') && arg.endsWith('"')) {
      arg = arg.substring(1, arg.length - 1);
    }
    if (arg.isEmpty) continue;
    final kind = classifySource(arg);
    if (kind == OpenSourceKind.network) {
      if (seen.add(arg)) {
        items.add(OpenItem(source: arg, title: titleForSource(arg)));
      }
      continue;
    }
    if (kind == OpenSourceKind.contentUri) continue; // Android-only.
    final path = kind == OpenSourceKind.file && arg.startsWith('file://')
        ? fileUriToPath(arg)
        : arg;
    if ((path.startsWith('-') || path.startsWith('/')) &&
        classifySource(path) == OpenSourceKind.unknown) {
      continue;
    }
    if (!exists(path)) continue;
    if (seen.add(path)) {
      items.add(OpenItem(source: path, title: titleForSource(path)));
    }
  }
  return items;
}

/// Extract playable URLs from shared text (browser "share link",
/// chat messages). Only http(s); trailing punctuation trimmed.
List<String> extractUrlsFromText(String text) {
  final urls = <String>[];
  for (final match in RegExp(r'https?://[^\s<>"' "'" r']+').allMatches(text)) {
    var url = match.group(0)!;
    while (url.isNotEmpty &&
        '.,;:!?)]}\u3002\uff0c'.contains(url[url.length - 1])) {
      url = url.substring(0, url.length - 1);
    }
    if (url.length > 8 && !urls.contains(url)) urls.add(url);
  }
  return urls;
}

/// Parse the map the Android side sends for VIEW / SEND /
/// SEND_MULTIPLE intents:
/// {action, uris: [..], mimeType, displayNames: {uri: name},
///  sizes: {uri: bytes}, text}
/// Returns [] for a plain launcher start (no data), which is how
/// cold start distinguishes "opened by another app" from "tapped
/// the icon".
List<OpenItem> parseIntentMap(Map<Object?, Object?>? raw) {
  if (raw == null) return const [];
  final action = raw['action'] as String?;
  if (action == null || action.endsWith('.MAIN')) return const [];
  final mime = raw['mimeType'] as String?;
  final names = raw['displayNames'];
  final sizes = raw['sizes'];
  final items = <OpenItem>[];
  final seen = <String>{};

  void add(String uri) {
    if (uri.isEmpty || !seen.add(uri)) return;
    String? name;
    int? size;
    if (names is Map) name = names[uri] as String?;
    if (sizes is Map) size = (sizes[uri] as num?)?.toInt();
    final source = uri.startsWith('file://') ? fileUriToPath(uri) : uri;
    items.add(OpenItem(
      source: source,
      title: (name != null && name.isNotEmpty) ? name : titleForSource(uri),
      identity: uri,
      mimeType: mime,
      sizeBytes: size,
    ));
  }

  final uris = raw['uris'];
  if (uris is List) {
    for (final u in uris) {
      if (u is String) add(u);
    }
  }
  if (items.isEmpty) {
    final text = raw['text'];
    if (text is String) {
      for (final url in extractUrlsFromText(text)) {
        add(url);
      }
    }
  }
  return items;
}

/// One registry value WMP writes for Windows file associations.
/// [data] null means delete that value (used to clean the old
/// shared WMP.Video/WMP.Audio OpenWithProgids registrations).
typedef WindowsRegEntry = ({String key, String? valueName, String? data});

/// Per-extension ProgId, e.g. WMP.mp4. Explorer's Details type
/// column shows the default ProgId's friendly type name, so one
/// shared WMP.Video ProgId made every container read "WMP Video";
/// per-extension ProgIds read "MP4 Video", "MKV Video", ...
String windowsProgIdForExtension(String ext) => 'WMP.$ext';

/// Friendly type name for [ext], e.g. "MP4 Video" / "FLAC Audio".
/// Plain ASCII so no registry encoding path can garble it.
String windowsTypeNameForExtension(String ext, {required bool video}) =>
    '${ext.toUpperCase()} ${video ? 'Video' : 'Audio'}';

/// Every registry value that makes WMP appear in Explorer's
/// "Open with" list and in Settings > Default apps, for both the
/// installer (HKA in installer/wmp.iss) and the portable build
/// (HKCU, no admin). OpenWithProgids alone was not enough: the
/// portable build never showed up under "More apps" and the user
/// had to browse to the exe by hand. The full set Windows looks
/// at is ProgId + FriendlyAppName, Capabilities +
/// RegisteredApplications, and Applications\<exe> with
/// SupportedTypes / OpenWithList. Pure and unit-tested.
List<WindowsRegEntry> windowsAssociationEntries(String exePath) {
  final exeName = exePath.split(RegExp(r'[\\/]')).last;
  final entries = <WindowsRegEntry>[];
  void add(String key, String? valueName, String? data) =>
      entries.add((key: key, valueName: valueName, data: data));
  void addProgId(String progId, String label, {required bool video}) {
    final base = r'HKCU\Software\Classes\' + progId;
    add(base, null, label);
    add(base, 'FriendlyTypeName', label);
    add(base + r'\DefaultIcon', null, '"$exePath",0');
    add(base + r'\shell\open', 'FriendlyAppName', 'WMP');
    add(base + r'\shell\open\command', null, '"$exePath" "%1"');
    if (video) {
      // Point Explorer at Windows' built-in media thumbnail
      // provider for our ProgId; without a thumbnail handler the
      // Shell falls back to DefaultIcon, so Explorer (and any
      // IThumbnailCache consumer) showed the WMP app icon instead
      // of a video frame. {e357fccd-...} is the IThumbnailProvider
      // handler slot; {9DBD2C50-...} is the in-box Windows Media
      // thumbnail/preview provider.
      add(base + r'\ShellEx\{e357fccd-a995-4576-b01f-234630154e96}', null,
          '{9DBD2C50-62AD-11D0-B806-00C04FD706EC}');
    }
  }

  for (final ext in videoExtensions) {
    addProgId(windowsProgIdForExtension(ext),
        windowsTypeNameForExtension(ext, video: true),
        video: true);
  }
  for (final ext in audioExtensions) {
    addProgId(windowsProgIdForExtension(ext),
        windowsTypeNameForExtension(ext, video: false),
        video: false);
  }
  // Legacy shared ProgIds stay defined (open command + icon +
  // thumbnail) so extensions the user already set to WMP keep
  // opening: their UserChoice still names WMP.Video/WMP.Audio and
  // Windows will not let an app rewrite UserChoice. They are no
  // longer offered in OpenWithProgids/Capabilities (deleted below);
  // re-picking WMP as default switches to the per-extension
  // ProgId and its container type name.
  addProgId('WMP.Video', 'WMP Video', video: true);
  addProgId('WMP.Audio', 'WMP Audio', video: false);
  add(r'HKCU\Software\WMP\Capabilities', 'ApplicationName', 'WMP');
  add(r'HKCU\Software\WMP\Capabilities', 'ApplicationDescription',
      'Wei Modern Player');
  add(r'HKCU\Software\WMP\Capabilities', 'ApplicationIcon', '"$exePath",0');
  // Applications\<exe> is what Explorer's Open-with picker lists
  // by name; without it WMP only appears via "choose another app"
  // and browsing to the folder.
  final appBase = r'HKCU\Software\Classes\Applications\' + exeName;
  add(appBase, 'FriendlyAppName', 'WMP');
  add(appBase + r'\DefaultIcon', null, '"$exePath",0');
  add(appBase + r'\shell\open', 'FriendlyAppName', 'WMP');
  add(appBase + r'\shell\open\command', null, '"$exePath" "%1"');
  for (final (exts, legacyProgId) in [
    (videoExtensions, 'WMP.Video'),
    (audioExtensions, 'WMP.Audio'),
  ]) {
    for (final ext in exts) {
      final progId = windowsProgIdForExtension(ext);
      // Legacy extension -> ProgId mapping (Microsoft's file-type
      // registration step). UserChoice still governs which app
      // opens the file; this gives Explorer/shell queries that
      // resolve the type through the extension key the
      // per-extension ProgId ("MP4 Video") instead of falling
      // back to the legacy shared WMP.Video label.
      add(r'HKCU\Software\Classes\.' + ext, null, progId);
      add(r'HKCU\Software\Classes\.' + ext + r'\OpenWithProgids', progId, '');
      // Clean the old shared-ProgId registration so Open with does
      // not list WMP twice for the same extension.
      add(r'HKCU\Software\Classes\.' + ext + r'\OpenWithProgids',
          legacyProgId, null);
      add(r'HKCU\Software\Classes\.' + ext + r'\OpenWithList\' + exeName, null,
          '');
      add(r'HKCU\Software\WMP\Capabilities\FileAssociations', '.$ext', progId);
      add(appBase + r'\SupportedTypes', '.$ext', '');
    }
  }
  add(r'HKCU\Software\RegisteredApplications', 'WMP',
      r'Software\WMP\Capabilities');
  return entries;
}

/// reg.exe argv lists for [windowsAssociationEntries] (kept for
/// tests and as a fallback path).
List<List<String>> windowsAssociationRegCommands(String exePath) => [
      for (final e in windowsAssociationEntries(exePath))
        if (e.data == null)
          [
            'delete',
            e.key,
            if (e.valueName == null) ...['/ve'] else ...['/v', e.valueName!],
            '/f',
          ]
        else
          [
            'add',
            e.key,
            if (e.valueName == null) ...['/ve'] else ...['/v', e.valueName!],
            '/t',
            'REG_SZ',
            '/d',
            e.data!,
            '/f',
          ],
    ];

/// Bump when the written registry set changes in a way existing
/// installs must re-register even though the exe path is unchanged
/// (v2: .reg encoding fix — v1 wrote UTF-8 without BOM, reg.exe
/// read the Chinese labels as ANSI and Explorer showed garbled
/// type names like "WMP ??" in Details view. v3: labels are
/// plain English ("WMP Video") so no encoding can garble them,
/// and registration no longer depends on detecting the portable
/// build — the user runs portable only, and preview.9 still showed
/// garble, so the portable-detection gate / launch path could not
/// be trusted to reach the overwrite.)
// v4: per-extension ProgIds (WMP.mp4 = "MP4 Video") so Explorer's
// type column shows the container, not "WMP Video" for everything.
// v5: also write the legacy extension -> ProgId mapping and notify
// the shell (SHCNE_ASSOCCHANGED) after registering, so Explorer
// drops its cached "WMP Video" type name without a restart.
// NOTE: v4/v5 were written after stable 0.2.0 shipped; a user on
// 0.2.0 re-picking WMP as default still gets UserChoice=WMP.Video
// because that build's Capabilities map every extension to the
// shared ProgId. The fix only takes effect from the first build
// containing it: open that build once (auto-register), then
// re-pick WMP in Default apps; if WMP is already the default and
// tapping it again is a no-op, pick another app and then WMP
// again to force Windows to rewrite UserChoice with WMP.<ext>.
const int windowsAssociationVersion = 5;

/// Marker stored after a successful registration; auto-register
/// reruns when the exe moves OR the registration version bumps.
String windowsAssociationMarker(String exePath) =>
    '$exePath|v$windowsAssociationVersion';

/// Whether auto-registration must run for [exePath] given the
/// stored marker. Any older marker (v1 garbled UTF-8 write, v2
/// Chinese label, a moved portable folder, or none) re-registers;
/// only the exact current marker skips. Deliberately independent
/// of portable.txt detection: losing that file in a manual
/// extract/update must not strand stale registry values.
bool shouldRegisterWindowsAssociations(String storedMarker, String exePath) =>
    storedMarker != windowsAssociationMarker(exePath);

/// A .reg file importing every association entry in one reg.exe
/// call (hundreds of values; spawning reg.exe per value was slow
/// enough to notice). HKCU keys become HKEY_CURRENT_USER.
String windowsAssociationRegFile(String exePath) {
  String esc(String v) => v.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  final byKey = <String, List<WindowsRegEntry>>{};
  for (final e in windowsAssociationEntries(exePath)) {
    byKey.putIfAbsent(e.key, () => []).add(e);
  }
  final b = StringBuffer('Windows Registry Editor Version 5.00\r\n');
  for (final entry in byKey.entries) {
    final key = entry.key.replaceFirst('HKCU', 'HKEY_CURRENT_USER');
    b.write('\r\n[$key]\r\n');
    for (final e in entry.value) {
      final name = e.valueName == null ? '@' : '"${esc(e.valueName!)}"';
      if (e.data == null) {
        b.write('$name=-\r\n');
      } else {
        b.write('$name="${esc(e.data!)}"\r\n');
      }
    }
  }
  return b.toString();
}

/// Bytes of [windowsAssociationRegFile] as reg.exe expects them:
/// "Windows Registry Editor Version 5.00" files are UTF-16LE with
/// BOM. Writing UTF-8 (Dart's writeAsString default) made reg.exe
/// decode the bytes as the system ANSI codepage, garbling every
/// Chinese value (the old type label showed as mojibake in Explorer's
/// Details type column). ASCII-only values survived, which hid it.
List<int> windowsAssociationRegFileBytes(String exePath) {
  final text = windowsAssociationRegFile(exePath);
  final bytes = <int>[0xFF, 0xFE]; // UTF-16LE BOM
  for (final unit in text.codeUnits) {
    bytes.add(unit & 0xFF);
    bytes.add((unit >> 8) & 0xFF);
  }
  return bytes;
}

/// How the app presents itself for an open request.
///
/// User-locked behaviour (2026-12-18): opening a file from a file
/// manager / gallery / browser must feel like "just the player" —
/// cold start goes straight to playback with no library, and
/// back/close exits cleanly back to the source app instead of
/// dropping into the library. Launching from the app icon is the
/// only way into the library. On Windows an external file never
/// hijacks a running library session: it plays in its own
/// player-only window/process, so closing it leaves the library
/// window exactly where it was (foreground or background) instead
/// of pulling it to the front. A player-only session stays
/// player-only across forwarded files and exits on close.
enum OpenMode { library, playerOnly }

enum PlayerBackAction { exitToSource, backToLibrary }

OpenMode resolveOpenMode({
  /// Items arrived with process start (Android VIEW/SEND cold
  /// start, Windows file-association command line).
  required bool coldStartExternal,

  /// A player-only session is already running and this request was
  /// forwarded to it (Windows single instance / Android onNewIntent).
  required bool forwardedToPlayerOnly,
}) {
  if (coldStartExternal || forwardedToPlayerOnly) {
    return OpenMode.playerOnly;
  }
  return OpenMode.library;
}

PlayerBackAction backActionFor(OpenMode mode) => switch (mode) {
      OpenMode.playerOnly => PlayerBackAction.exitToSource,
      OpenMode.library => PlayerBackAction.backToLibrary,
    };

/// Windows runs two independent single-instance domains: the
/// library (icon launch) and the external-open player. A launch
/// only forwards to a running instance of the SAME kind — an
/// Explorer double-click must not be swallowed by the library
/// window (closing the video would then surface the library),
/// and an icon launch must not surface the player window.
enum WindowsInstanceKind { library, playerOnly }

WindowsInstanceKind windowsInstanceKindForLaunch(
        {required bool hasExternalItems}) =>
    hasExternalItems
        ? WindowsInstanceKind.playerOnly
        : WindowsInstanceKind.library;

bool shouldForwardWindowsLaunch({
  required WindowsInstanceKind launch,
  required WindowsInstanceKind running,
}) =>
    launch == running;

/// Per-kind rendezvous file, so library and player processes can
/// run side by side without overwriting each other's endpoint.
String windowsInstanceStateFileName(WindowsInstanceKind kind) =>
    switch (kind) {
      WindowsInstanceKind.library => 'wmp_instance_library.json',
      WindowsInstanceKind.playerOnly => 'wmp_instance_player.json',
    };
