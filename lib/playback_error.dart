import 'l10n.dart';

/// Playback failure categories shown to the user instead of a
/// raw engine error string.
enum PlaybackErrorKind { format, permission, network, notFound, unknown }

PlaybackErrorKind classifyPlaybackError(Object error, {String? source}) {
  final text = '$error'.toLowerCase();
  final src = (source ?? '').toLowerCase();
  bool has(List<String> needles) => needles.any(text.contains);
  if (has([
    'permission',
    'denied',
    'unauthorized',
    'forbidden',
    'securityexception',
    'operation not permitted',
    'access is denied',
    '未授權',
    '權限',
  ])) {
    return PlaybackErrorKind.permission;
  }
  if (src.startsWith('http://') ||
      src.startsWith('https://') ||
      has([
        'network',
        'socket',
        'connection',
        'timed out',
        'timeout',
        'dns',
        'host lookup',
        'http error',
        '404',
        '403',
        '502',
        '503',
        '網路',
        '連線',
      ])) {
    // A local file whose engine error merely mentions a number is
    // not a network failure; only classify network for streams or
    // explicit network wording.
    if (src.startsWith('http') ||
        has([
          'network',
          'socket',
          'connection',
          'timed out',
          'timeout',
          'dns',
          'host lookup',
          '網路',
          '連線'
        ])) {
      return PlaybackErrorKind.network;
    }
  }
  if (has([
    'no such file',
    'not found',
    'does not exist',
    '找不到',
    '不存在',
  ])) {
    return PlaybackErrorKind.notFound;
  }
  if (has([
    'format',
    'codec',
    'unsupported',
    'invalid data',
    'moov atom not found',
    'unrecognized',
    'demuxer',
    'no video',
    'no audio',
    '格式',
    '不支援',
    '解碼',
  ])) {
    return PlaybackErrorKind.format;
  }
  return PlaybackErrorKind.unknown;
}

/// Localized, plain-language message for a playback failure.
/// The raw error stays in the crash log / diagnostics.
String playbackErrorMessage(Object error, {String? source}) {
  return switch (classifyPlaybackError(error, source: source)) {
    PlaybackErrorKind.format => tr('格式不支援或檔案損壞，無法播放'),
    PlaybackErrorKind.permission => tr('沒有讀取這個檔案的權限'),
    PlaybackErrorKind.network => tr('網路連線失敗，無法播放串流'),
    PlaybackErrorKind.notFound => tr('找不到這個檔案，可能已被移動或刪除'),
    PlaybackErrorKind.unknown => tr('無法播放這個檔案'),
  };
}
