import 'dart:io';

import '../open_request.dart';

/// Sidecar subtitle discovery: a subtitle file sitting next to the
/// video with the same base name, optionally carrying a language
/// suffix (`movie.srt`, `movie.zh-TW.ass`, `movie_eng.srt`).
///
/// This is the only subtitle-file mechanism WMP promises: pick a
/// file manually, or the same-name file next to the video loads by
/// default. No online subtitles, no dual subtitles.

const _zhTwTokens = {
  'zh-tw',
  'zh-hant',
  'zh-hant-tw',
  'cht',
  'tw',
  'tc',
  'big5',
  'zh-cht',
};
const _zhTokens = {
  'zh',
  'chi',
  'zho',
  'zh-cn',
  'zh-hans',
  'zh-hans-cn',
  'chs',
  'cn',
  'gb',
};
const _enTokens = {'en', 'eng', 'en-us', 'en-gb'};
const _knownLangTokens = {..._zhTwTokens, ..._zhTokens, ..._enTokens};

/// Preferred format order when several sidecars tie otherwise.
const _extPriority = {
  'ass': 0,
  'srt': 1,
  'vtt': 2,
  'ssa': 3,
  'sub': 4,
  'smi': 5,
  'sbv': 6,
  'ttml': 7,
};

String _basename(String path) => path.split(RegExp(r'[/\\]')).last;

String _stemOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// Language class of a suffix token list: 0 zh-TW, 1 other zh,
/// 2 English, 3 unknown / none.
int _langClass(List<String> tokens) {
  for (final t in tokens) {
    if (_zhTwTokens.contains(t)) return 0;
  }
  for (final t in tokens) {
    if (_zhTokens.contains(t)) return 1;
  }
  for (final t in tokens) {
    if (_enTokens.contains(t)) return 2;
  }
  return 3;
}

/// Suffix tokens of [candidateName] relative to [videoStem], or
/// null when the candidate is not a same-name sidecar. Exact match
/// returns an empty list. Dot suffixes accept any token
/// (`movie.zh-TW.forced.srt`); underscore suffixes only accept a
/// known language token (`movie_eng.srt`), so an unrelated
/// `movie_part2.srt` never matches `movie.mkv`.
List<String>? _suffixTokens(String videoStem, String candidateName) {
  final stem = _stemOf(candidateName);
  final lowerStem = stem.toLowerCase();
  final lowerVideo = videoStem.toLowerCase();
  if (lowerStem == lowerVideo) return const [];
  for (final sep in const ['.', '_']) {
    final prefix = '$lowerVideo$sep';
    if (!lowerStem.startsWith(prefix)) continue;
    final rest = lowerStem.substring(prefix.length);
    if (rest.isEmpty) return null;
    final tokens = rest
        .split('.')
        .map((t) => t.replaceAll('_', '-'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty || tokens.length > 3) return null;
    if (!tokens.every((t) => RegExp(r'^[a-z0-9-]+$').hasMatch(t))) {
      return null;
    }
    if (sep == '_' && !_knownLangTokens.contains(tokens.first)) {
      return null;
    }
    return tokens;
  }
  return null;
}

/// All same-name sidecar subtitles among [candidates] (file names
/// or full paths in the video's folder), best first.
///
/// With [preferZhTw], a Traditional Chinese sidecar beats the
/// exact-name one; otherwise the exact-name file wins. `forced`
/// tracks rank last within their language, `default` first.
List<String> sidecarSubtitlePaths(
  String videoPath,
  Iterable<String> candidates, {
  bool preferZhTw = true,
}) {
  final videoStem = _stemOf(_basename(videoPath));
  if (videoStem.isEmpty) return const [];
  final scored = <(List<int>, String)>[];
  for (final candidate in candidates) {
    final name = _basename(candidate);
    final ext = extensionOf(name);
    if (!isSubtitleExtension(ext)) continue;
    final tokens = _suffixTokens(videoStem, name);
    if (tokens == null) continue;
    final exact = tokens.isEmpty;
    final lang = exact ? 3 : _langClass(tokens);
    final langRank = preferZhTw
        ? (exact ? 2 : [0, 1, 3, 4][lang])
        : (exact ? 0 : [2, 3, 1, 4][lang]);
    final modifier = tokens.contains('forced')
        ? 2
        : tokens.contains('default')
            ? 0
            : 1;
    scored.add((
      [langRank, modifier, _extPriority[ext] ?? 9, tokens.length],
      candidate,
    ));
  }
  scored.sort((a, b) {
    for (var i = 0; i < a.$1.length; i++) {
      final c = a.$1[i].compareTo(b.$1[i]);
      if (c != 0) return c;
    }
    return a.$2.toLowerCase().compareTo(b.$2.toLowerCase());
  });
  return [for (final s in scored) s.$2];
}

/// The best same-name sidecar subtitle next to a local video file,
/// or null when there is none / the source is not a local file
/// (content://, network, fd:// have no sibling folder to look in).
Future<String?> findSidecarSubtitle(
  String videoPath, {
  bool preferZhTw = true,
}) async {
  var path = videoPath;
  if (path.toLowerCase().startsWith('file://')) {
    path = Uri.parse(path).toFilePath();
  }
  if (classifySource(path) != OpenSourceKind.file) return null;
  final sep = path.lastIndexOf(RegExp(r'[/\\]'));
  if (sep < 0) return null;
  final dir = Directory(path.substring(0, sep == 0 ? 1 : sep));
  final names = <String>[];
  await for (final entity in dir.list(followLinks: false)) {
    if (entity is File) names.add(entity.path);
  }
  final found = sidecarSubtitlePaths(path, names, preferZhTw: preferZhTw);
  return found.isEmpty ? null : found.first;
}
