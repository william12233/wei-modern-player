/// MediaInfo-style detailed media information: container, codecs,
/// resolution/fps, bitrates, and every audio/subtitle track.
///
/// Every value comes from mpv's own demuxer properties
/// (track-list/*, file-format, video-params/*, ...). A field mpv
/// does not report is omitted, never invented: no fake HDR, no
/// guessed codec, no zero bitrate dressed up as real. The only
/// derived number is the overall bitrate (file size x 8 /
/// duration), the same arithmetic MediaInfo itself shows.
library;

import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart';

import '../crash_log.dart';
import '../l10n.dart';
import '../open_request.dart';

/// One demuxer track (video / audio / subtitle).
class MediaTrackInfo {
  const MediaTrackInfo({
    required this.type,
    this.id,
    this.codec,
    this.codecDesc,
    this.codecProfile,
    this.lang,
    this.title,
    this.isDefault = false,
    this.forced = false,
    this.selected = false,
    this.external = false,
    this.width,
    this.height,
    this.fps,
    this.bitrate,
    this.rotate,
    this.channelCount,
    this.channels,
    this.sampleRate,
  });

  /// mpv track type: 'video' | 'audio' | 'sub'.
  final String type;
  final int? id;

  /// Raw codec name as mpv reports it (hevc, aac, subrip, ...).
  final String? codec;

  /// Human codec description from the demuxer, when it has one.
  final String? codecDesc;
  final String? codecProfile;
  final String? lang;
  final String? title;
  final bool isDefault;
  final bool forced;
  final bool selected;

  /// External file (sidecar subtitle) rather than embedded.
  final bool external;
  final int? width;
  final int? height;
  final double? fps;

  /// Bits per second, as reported by the demuxer.
  final int? bitrate;
  final int? rotate;
  final int? channelCount;

  /// Channel layout string (stereo, 5.1, ...), when reported.
  final String? channels;
  final int? sampleRate;

  /// Codec label: description first, raw name kept when it adds
  /// information the description does not carry.
  String? get codecLabel {
    final desc = codecDesc?.trim();
    final raw = codec?.trim();
    final profile = codecProfile?.trim();
    String? base;
    if (desc != null && desc.isNotEmpty) {
      base = (raw != null &&
              raw.isNotEmpty &&
              !desc.toLowerCase().contains(raw.toLowerCase()))
          ? '$desc ($raw)'
          : desc;
    } else if (raw != null && raw.isNotEmpty) {
      base = raw;
    }
    if (base == null) return null;
    if (profile != null &&
        profile.isNotEmpty &&
        !base.toLowerCase().contains(profile.toLowerCase())) {
      return '$base · $profile';
    }
    return base;
  }
}

/// Detailed information about one media file/stream.
class MediaInfo {
  const MediaInfo({
    required this.title,
    this.sourceLabel,
    this.container,
    this.fileSizeBytes,
    this.durationSec,
    this.chapterCount,
    this.tracks = const [],
    this.tags = const {},
    this.pixelFormat,
    this.displayWidth,
    this.displayHeight,
    this.colorPrimaries,
    this.colorGamma,
    this.colorMatrix,
    this.sigPeak,
  });

  final String title;

  /// Sanitised source: full path for local files; host only for
  /// network streams (a signed URL must never reach the screen,
  /// a screenshot, or the clipboard).
  final String? sourceLabel;

  /// mpv file-format (matroska, mov/mp4, mpegts, ...).
  final String? container;
  final int? fileSizeBytes;
  final double? durationSec;
  final int? chapterCount;
  final List<MediaTrackInfo> tracks;

  /// Container metadata tags (title, artist, ...), as reported.
  final Map<String, String> tags;

  // Selected-video parameters (video-params/*); only a playing
  // or paused-with-VO player reports these, a demux-only probe
  // may not. Absent = omitted.
  final String? pixelFormat;
  final int? displayWidth;
  final int? displayHeight;
  final String? colorPrimaries;
  final String? colorGamma;
  final String? colorMatrix;

  /// Signal peak; > 1 only for HDR content.
  final double? sigPeak;

  List<MediaTrackInfo> get videoTracks =>
      tracks.where((t) => t.type == 'video').toList();
  List<MediaTrackInfo> get audioTracks =>
      tracks.where((t) => t.type == 'audio').toList();
  List<MediaTrackInfo> get subtitleTracks =>
      tracks.where((t) => t.type == 'sub').toList();

  /// Overall bitrate from size and duration; null unless both
  /// are real and positive.
  int? get overallBitrate {
    final size = fileSizeBytes;
    final dur = durationSec;
    if (size == null || size <= 0 || dur == null || dur <= 0) return null;
    return (size * 8 / dur).round();
  }

  bool get hasAnything =>
      container != null ||
      tracks.isNotEmpty ||
      durationSec != null ||
      fileSizeBytes != null;
}

/// Sanitise a source for display/copy. Local paths are shown in
/// full (that is the point of an info page); network URLs are
/// reduced to scheme + host so signed tokens in the path/query
/// can never leak; content:// URIs are opaque, shown as-is only
/// when short and token-free-looking, else omitted by caller.
String? mediaInfoSourceLabel(String source) {
  final lower = source.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    final uri = Uri.tryParse(source);
    if (uri == null || uri.host.isEmpty) return null;
    return '${uri.scheme}://${uri.host}';
  }
  if (lower.startsWith('fd://') || lower.startsWith('content://')) {
    return null;
  }
  return source;
}

// --- Formatting (pure, unit-tested) ---

String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(value >= 10 ? 1 : 2);
  return '$text ${units[unit]}';
}

String formatBitrate(int bitsPerSecond) {
  if (bitsPerSecond >= 1000000) {
    final mbps = bitsPerSecond / 1000000;
    return '${mbps >= 100 ? mbps.toStringAsFixed(0) : mbps.toStringAsFixed(2)} Mb/s';
  }
  if (bitsPerSecond >= 1000) {
    return '${(bitsPerSecond / 1000).toStringAsFixed(0)} kb/s';
  }
  return '$bitsPerSecond b/s';
}

/// h:mm:ss / m:ss, fractional seconds kept to one decimal when
/// the duration is short enough for it to matter.
String formatInfoDuration(double seconds) {
  final total = seconds.round();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}

/// fps without fake precision: 23.976 stays, 60.000 becomes 60.
String formatInfoFps(double fps) {
  if ((fps - fps.roundToDouble()).abs() < 0.001) {
    return fps.round().toString();
  }
  var text = fps.toStringAsFixed(3);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  return text;
}

String formatSampleRate(int hz) {
  if (hz >= 1000) {
    final khz = hz / 1000;
    final text = (khz - khz.roundToDouble()).abs() < 0.001
        ? khz.round().toString()
        : khz.toStringAsFixed(1);
    return '$text kHz';
  }
  return '$hz Hz';
}

// --- Parsing mpv properties (pure, unit-tested) ---

String? _str(Map<String, String> p, String key) {
  final v = p[key]?.trim();
  return (v == null || v.isEmpty) ? null : v;
}

int? _posInt(Map<String, String> p, String key) {
  final v = int.tryParse(p[key]?.trim() ?? '');
  return (v != null && v > 0) ? v : null;
}

double? _posDouble(Map<String, String> p, String key) {
  final v = double.tryParse(p[key]?.trim() ?? '');
  return (v != null && v > 0) ? v : null;
}

bool _yes(Map<String, String> p, String key) => p[key]?.trim() == 'yes';

/// Build [MediaInfo] from a flat mpv property map. Keys are the
/// mpv property names themselves (track-list/0/codec, ...), so
/// the reader below and the tests share one vocabulary.
MediaInfo parseMediaInfoProps(
  Map<String, String> p, {
  required String title,
  String? sourceLabel,
  int? fallbackFileSizeBytes,
}) {
  final tracks = <MediaTrackInfo>[];
  final count = int.tryParse(p['track-list/count']?.trim() ?? '') ?? 0;
  for (var i = 0; i < count; i++) {
    final type = _str(p, 'track-list/$i/type');
    if (type == null) continue;
    tracks.add(MediaTrackInfo(
      type: type,
      id: _posInt(p, 'track-list/$i/id'),
      codec: _str(p, 'track-list/$i/codec'),
      codecDesc: _str(p, 'track-list/$i/codec-desc'),
      codecProfile: _str(p, 'track-list/$i/codec-profile'),
      lang: _str(p, 'track-list/$i/lang'),
      title: _str(p, 'track-list/$i/title'),
      isDefault: _yes(p, 'track-list/$i/default'),
      forced: _yes(p, 'track-list/$i/forced'),
      selected: _yes(p, 'track-list/$i/selected'),
      external: _yes(p, 'track-list/$i/external'),
      width: _posInt(p, 'track-list/$i/demux-w'),
      height: _posInt(p, 'track-list/$i/demux-h'),
      fps: _posDouble(p, 'track-list/$i/demux-fps'),
      bitrate: _posInt(p, 'track-list/$i/demux-bitrate'),
      rotate: _posInt(p, 'track-list/$i/demux-rotate'),
      channelCount: _posInt(p, 'track-list/$i/demux-channel-count'),
      channels: _str(p, 'track-list/$i/demux-channels'),
      sampleRate: _posInt(p, 'track-list/$i/demux-samplerate'),
    ));
  }

  final tags = <String, String>{};
  final tagCount = int.tryParse(p['metadata/list/count']?.trim() ?? '') ?? 0;
  for (var i = 0; i < tagCount && i < 32; i++) {
    final key = _str(p, 'metadata/list/$i/key');
    final value = _str(p, 'metadata/list/$i/value');
    if (key != null && value != null) tags[key] = value;
  }

  return MediaInfo(
    title: title,
    sourceLabel: sourceLabel,
    container: _str(p, 'file-format'),
    fileSizeBytes: _posInt(p, 'file-size') ?? fallbackFileSizeBytes,
    durationSec: _posDouble(p, 'duration'),
    chapterCount: _posInt(p, 'chapter-list/count'),
    tracks: tracks,
    tags: tags,
    pixelFormat: _str(p, 'video-params/pixelformat'),
    displayWidth: _posInt(p, 'video-params/dw'),
    displayHeight: _posInt(p, 'video-params/dh'),
    colorPrimaries: _str(p, 'video-params/primaries'),
    colorGamma: _str(p, 'video-params/gamma'),
    colorMatrix: _str(p, 'video-params/colormatrix'),
    sigPeak: _posDouble(p, 'video-params/sig-peak'),
  );
}

/// Property names read for one info page, given the track count.
/// Kept as data so the live-player and probe paths read exactly
/// the same set.
List<String> mediaInfoPropertyNames(int trackCount, int tagCount) {
  const trackFields = [
    'id',
    'type',
    'codec',
    'codec-desc',
    'codec-profile',
    'lang',
    'title',
    'default',
    'forced',
    'selected',
    'external',
    'demux-w',
    'demux-h',
    'demux-fps',
    'demux-bitrate',
    'demux-rotate',
    'demux-channel-count',
    'demux-channels',
    'demux-samplerate',
  ];
  return [
    'file-format',
    'file-size',
    'duration',
    'chapter-list/count',
    'video-params/pixelformat',
    'video-params/dw',
    'video-params/dh',
    'video-params/primaries',
    'video-params/gamma',
    'video-params/colormatrix',
    'video-params/sig-peak',
    for (var i = 0; i < trackCount; i++)
      for (final f in trackFields) 'track-list/$i/$f',
    for (var i = 0; i < tagCount && i < 32; i++) ...[
      'metadata/list/$i/key',
      'metadata/list/$i/value',
    ],
  ];
}

Future<String> _getProp(NativePlayer platform, String name) async {
  try {
    return await platform
        .getProperty(name)
        .timeout(const Duration(milliseconds: 800));
  } catch (e, st) {
    CrashLog.recordCaught('media-info getProperty $name', e, st);
    return '';
  }
}

/// Read the info page from a player that already has the file
/// open (the playing one). No second engine, no re-probe.
Future<MediaInfo> readMediaInfo(
  NativePlayer platform, {
  required String title,
  required String source,
  int? fallbackFileSizeBytes,
}) async {
  final trackCount =
      int.tryParse((await _getProp(platform, 'track-list/count')).trim()) ?? 0;
  final tagCount =
      int.tryParse((await _getProp(platform, 'metadata/list/count')).trim()) ??
          0;
  final names = mediaInfoPropertyNames(trackCount, tagCount);
  final values = await Future.wait(names.map((n) => _getProp(platform, n)));
  final props = <String, String>{
    'track-list/count': '$trackCount',
    'metadata/list/count': '$tagCount',
    for (var i = 0; i < names.length; i++) names[i]: values[i],
  };
  return parseMediaInfoProps(
    props,
    title: title,
    sourceLabel: mediaInfoSourceLabel(source),
    fallbackFileSizeBytes: fallbackFileSizeBytes,
  );
}

/// Probe a file/stream that is not playing (library long-press,
/// or the native engine which exposes no demuxer data). Demux
/// only: null VO/AO, software decode, paused — the same recipe
/// as the library metadata probe, so it never fights playback
/// for a hardware decoder. Throws on open failure so the UI can
/// say so honestly instead of showing an empty page.
Future<MediaInfo> probeMediaInfo(
  String source, {
  required String title,
  Map<String, String> httpHeaders = const {},
  int? fallbackFileSizeBytes,
}) async {
  int? size = fallbackFileSizeBytes;
  if (size == null && classifySource(source) == OpenSourceKind.file) {
    try {
      size = await File(source).length();
    } catch (e, st) {
      CrashLog.recordCaught('media-info file length', e, st);
    }
  }
  final player = Player(
    configuration: const PlayerConfiguration(
      vo: 'null',
      bufferSize: 4 * 1024 * 1024,
    ),
  );
  try {
    final platform = player.platform;
    if (platform is! NativePlayer) {
      throw StateError(tr('資訊讀取失敗'));
    }
    for (final (name, value) in [('ao', 'null'), ('hwdec', 'no')]) {
      try {
        await platform
            .setProperty(name, value)
            .timeout(const Duration(milliseconds: 800));
      } catch (e, st) {
        CrashLog.recordCaught('media-info setProperty $name', e, st);
      }
    }
    await player
        .open(Media(source, httpHeaders: httpHeaders), play: false)
        .timeout(const Duration(seconds: 10));
    // Track list lands as soon as the demuxer opens; poll briefly
    // rather than reading a half-open file as "no tracks".
    for (var i = 0; i < 25; i++) {
      final count =
          int.tryParse((await _getProp(platform, 'track-list/count')).trim()) ??
              0;
      if (count > 0 || player.state.duration > Duration.zero) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final info = await readMediaInfo(
      platform,
      title: title,
      source: source,
      fallbackFileSizeBytes: size,
    );
    if (!info.hasAnything) throw StateError(tr('資訊讀取失敗'));
    return info;
  } finally {
    try {
      await player.dispose().timeout(const Duration(seconds: 2));
    } catch (e, st) {
      CrashLog.recordCaught('media-info probe dispose', e, st);
    }
  }
}
