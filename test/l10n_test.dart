import 'dart:ui' show Locale;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/l10n.dart';
import 'package:wei_modern_player/playback_error.dart';

void main() {
  tearDown(() => L10n.setLanguage(AppLanguage.zhTw));

  test('default is Traditional Chinese, English switches', () {
    L10n.setLanguage(AppLanguage.zhTw);
    expect(tr('媒體庫'), '媒體庫');
    L10n.setLanguage(AppLanguage.en);
    expect(tr('媒體庫'), 'Library');
    expect(trf('亮度 {0}%', [3]), 'Brightness 3%');
  });

  test('system resolves English device, else zh-TW', () {
    expect(L10n.resolve(AppLanguage.system, const Locale('en', 'US')),
        AppLanguage.en);
    expect(
        L10n.resolve(AppLanguage.system, const Locale('ja')), AppLanguage.zhTw);
  });

  test('no hard-coded Chinese display strings in lib', () async {
    final r = await Process.run('python3', ['tool/check_l10n.py']);
    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
  });

  test('playback errors classify format/permission/network', () {
    expect(classifyPlaybackError('Invalid data found when processing input'),
        PlaybackErrorKind.format);
    expect(classifyPlaybackError('Permission denied'),
        PlaybackErrorKind.permission);
    expect(
        classifyPlaybackError('Connection timed out',
            source: 'https://example.com/a.mp4'),
        PlaybackErrorKind.network);
    expect(classifyPlaybackError('No such file or directory'),
        PlaybackErrorKind.notFound);
    L10n.setLanguage(AppLanguage.en);
    expect(playbackErrorMessage('Permission denied'),
        'No permission to read this file');
  });
}
