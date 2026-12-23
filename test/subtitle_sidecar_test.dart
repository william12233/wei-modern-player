import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/player/subtitle_sidecar.dart';

void main() {
  group('sidecarSubtitlePaths', () {
    test('exact same name, every supported format', () {
      for (final ext in [
        'srt',
        'ass',
        'ssa',
        'vtt',
        'sub',
        'smi',
        'sbv',
        'ttml'
      ]) {
        expect(
          sidecarSubtitlePaths('/v/movie.mkv', ['/v/movie.$ext']),
          ['/v/movie.$ext'],
          reason: ext,
        );
      }
    });

    test('language suffixes match, unrelated names do not', () {
      final found = sidecarSubtitlePaths('/v/movie.mkv', [
        '/v/movie.zh-TW.srt',
        '/v/movie.eng.ass',
        '/v/movie_part2.srt',
        '/v/other.srt',
        '/v/movie.mkv',
        '/v/movie2.zh.srt',
      ]);
      expect(found, ['/v/movie.zh-TW.srt', '/v/movie.eng.ass']);
    });

    test('underscore language suffix matches', () {
      expect(
        sidecarSubtitlePaths('/v/movie.mkv', ['/v/movie_eng.srt']),
        ['/v/movie_eng.srt'],
      );
    });

    test('preferZhTw: Traditional Chinese beats exact name', () {
      final found = sidecarSubtitlePaths('/v/movie.mkv', [
        '/v/movie.srt',
        '/v/movie.en.srt',
        '/v/movie.zh-CN.srt',
        '/v/movie.zh-TW.ass',
      ]);
      expect(found.first, '/v/movie.zh-TW.ass');
      expect(found[1], '/v/movie.zh-CN.srt');
      expect(found[2], '/v/movie.srt');
    });

    test('without preferZhTw exact name wins', () {
      final found = sidecarSubtitlePaths(
        '/v/movie.mkv',
        ['/v/movie.zh-TW.srt', '/v/movie.srt'],
        preferZhTw: false,
      );
      expect(found.first, '/v/movie.srt');
    });

    test('forced ranks last, default first, within a language', () {
      final found = sidecarSubtitlePaths('/v/movie.mkv', [
        '/v/movie.zh-TW.forced.srt',
        '/v/movie.zh-TW.srt',
        '/v/movie.zh-TW.default.srt',
      ]);
      expect(found, [
        '/v/movie.zh-TW.default.srt',
        '/v/movie.zh-TW.srt',
        '/v/movie.zh-TW.forced.srt',
      ]);
    });

    test('case-insensitive stem and extension (Windows names)', () {
      expect(
        sidecarSubtitlePaths(r'C:\v\Movie.MKV', [r'C:\v\movie.ZH-tw.SRT']),
        [r'C:\v\movie.ZH-tw.SRT'],
      );
    });

    test('dotted video names keep their full stem', () {
      final found = sidecarSubtitlePaths('/v/my.movie.2024.mkv', [
        '/v/my.movie.srt',
        '/v/my.movie.2024.zh-TW.srt',
      ]);
      expect(found, ['/v/my.movie.2024.zh-TW.srt']);
    });
  });

  group('findSidecarSubtitle', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('wmp_sidecar');
    });
    tearDown(() async {
      await dir.delete(recursive: true);
    });

    test('finds the best same-name file next to the video', () async {
      await File('${dir.path}/movie.mkv').writeAsBytes([0]);
      await File('${dir.path}/movie.en.srt').writeAsString('x');
      await File('${dir.path}/movie.zh-TW.ass').writeAsString('x');
      expect(
        await findSidecarSubtitle('${dir.path}/movie.mkv'),
        '${dir.path}/movie.zh-TW.ass',
      );
    });

    test('null when no sidecar exists', () async {
      await File('${dir.path}/movie.mkv').writeAsBytes([0]);
      expect(await findSidecarSubtitle('${dir.path}/movie.mkv'), isNull);
    });

    test('null for non-local sources', () async {
      expect(
        await findSidecarSubtitle('https://example.com/movie.mkv'),
        isNull,
      );
      expect(
        await findSidecarSubtitle('content://media/external/video/1'),
        isNull,
      );
    });
  });
}
