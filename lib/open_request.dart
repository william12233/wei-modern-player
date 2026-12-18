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

/// Video extensions WMP registers / accepts. libmpv plays far more
/// than this; these are the ones worth claiming as a default player.
const List<String> videoExtensions = [
  'mp4', 'mkv', 'avi', 'mov', 'webm', 'ts', 'm2ts', 'mts', 'wmv', 'flv',
  'mpg', 'mpeg', 'm4v', '3gp', '3g2', 'rmvb', 'rm', 'vob', 'ogv', 'f4v',
  'asf', 'divx', 'm2v', 'mp2', 'mpv', 'qt', 'amv', 'mxf',
];

/// Audio extensions (audio-only playback is a main-player basic).
const List<String> audioExtensions = [
  'mp3', 'flac', 'wav', 'aac', 'ogg', 'oga', 'opus', 'm4a', 'wma', 'ape',
  'aif', 'aiff', 'mid', 'midi', 'mka', 'ac3', 'dts', 'eac3', 'mp2a', 'ra',
  'wv', 'tta', 'dsf', 'dff',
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
  'srt', 'ass', 'ssa', 'vtt', 'sub', 'smi', 'sbv', 'ttml',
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
  });

  final String source;
  final String title;
  final String? identity;
  final String? mimeType;
  final int? sizeBytes;

  String get resumeKey => identity ?? source;
  OpenSourceKind get kind => classifySource(source);
  bool get isAudio => isAudioSource(source, mimeType: mimeType);

  OpenItem copyWith({String? source, String? title}) => OpenItem(
        source: source ?? this.source,
        title: title ?? this.title,
        identity: identity ?? this.source,
        mimeType: mimeType,
        sizeBytes: sizeBytes,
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
      } catch (_) {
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
  } catch (_) {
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
  for (final match
      in RegExp(r'https?://[^\s<>"' "'" r']+').allMatches(text)) {
    var url = match.group(0)!;
    while (url.isNotEmpty && '.,;:!?)]}\u3002\uff0c'.contains(url[url.length - 1])) {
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
    final source =
        uri.startsWith('file://') ? fileUriToPath(uri) : uri;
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

/// Registry commands (HKCU, no admin needed) that register WMP's
/// ProgIds, OpenWithProgids and Capabilities so Windows Settings >
/// Default apps can offer WMP for every media extension. The Inno
/// Setup installer writes the same keys under HKA; the portable
/// build uses these from Settings. Pure: returns argv lists for
/// reg.exe so the exact keys are unit-testable.
List<List<String>> windowsAssociationRegCommands(String exePath) {
  List<String> add(String key, String? valueName, String data) => [
        'add', key,
        if (valueName == null) ...['/ve'] else ...['/v', valueName],
        '/t', 'REG_SZ', '/d', data, '/f',
      ];
  final commands = <List<String>>[];
  for (final (progId, label) in [
    ('WMP.Video', 'WMP 影片'),
    ('WMP.Audio', 'WMP 音訊'),
  ]) {
    commands.add(add(r'HKCU\Software\Classes\' + progId, null, label));
    commands.add(add(
        r'HKCU\Software\Classes\' + progId + r'\DefaultIcon',
        null,
        '"$exePath",0'));
    commands.add(add(
        r'HKCU\Software\Classes\' + progId + r'\shell\open\command',
        null,
        '"$exePath" "%1"'));
  }
  commands.add(add(r'HKCU\Software\WMP\Capabilities', 'ApplicationName', 'WMP'));
  commands.add(add(r'HKCU\Software\WMP\Capabilities',
      'ApplicationDescription', 'Wei Modern Player 影音播放器'));
  for (final ext in videoExtensions) {
    commands.add(add(
        r'HKCU\Software\Classes\.' + ext + r'\OpenWithProgids',
        'WMP.Video', ''));
    commands.add(add(
        r'HKCU\Software\WMP\Capabilities\FileAssociations',
        '.$ext', 'WMP.Video'));
  }
  for (final ext in audioExtensions) {
    commands.add(add(
        r'HKCU\Software\Classes\.' + ext + r'\OpenWithProgids',
        'WMP.Audio', ''));
    commands.add(add(
        r'HKCU\Software\WMP\Capabilities\FileAssociations',
        '.$ext', 'WMP.Audio'));
  }
  commands.add(add(r'HKCU\Software\RegisteredApplications', 'WMP',
      r'Software\WMP\Capabilities'));
  return commands;
}

/// How the app presents itself for an open request.
///
/// User-locked behaviour (2026-12-18): opening a file from a file
/// manager / gallery / browser must feel like "just the player" —
/// cold start goes straight to playback with no library, and
/// back/close exits cleanly back to the source app instead of
/// dropping into the library. Launching from the app icon is the
/// only way into the library. When WMP is already running as the
/// user's own library session, an external file plays in that
/// session and back returns to the library (closing would destroy
/// the session the user opened themselves); a player-only session
/// stays player-only across forwarded files and exits on close.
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
