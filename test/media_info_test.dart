import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wei_modern_player/media_info/media_info.dart';
import 'package:wei_modern_player/media_info/media_info_sheet.dart';

Map<String, String> _props() => {
      'file-format': 'matroska',
      'file-size': '1503238553',
      'duration': '1423.5',
      'chapter-list/count': '12',
      'track-list/count': '4',
      // Video
      'track-list/0/type': 'video',
      'track-list/0/id': '1',
      'track-list/0/codec': 'hevc',
      'track-list/0/codec-desc': 'HEVC',
      'track-list/0/codec-profile': 'Main 10',
      'track-list/0/selected': 'yes',
      'track-list/0/default': 'yes',
      'track-list/0/demux-w': '3840',
      'track-list/0/demux-h': '2160',
      'track-list/0/demux-fps': '23.976',
      'track-list/0/demux-bitrate': '15200000',
      // Audio x2
      'track-list/1/type': 'audio',
      'track-list/1/id': '1',
      'track-list/1/codec': 'aac',
      'track-list/1/lang': 'jpn',
      'track-list/1/title': 'Japanese 5.1',
      'track-list/1/selected': 'yes',
      'track-list/1/default': 'yes',
      'track-list/1/demux-channel-count': '6',
      'track-list/1/demux-channels': '5.1',
      'track-list/1/demux-samplerate': '48000',
      'track-list/1/demux-bitrate': '384000',
      'track-list/2/type': 'audio',
      'track-list/2/id': '2',
      'track-list/2/codec': 'ac3',
      'track-list/2/lang': 'eng',
      'track-list/2/demux-channel-count': '2',
      'track-list/2/demux-samplerate': '48000',
      // Subtitle, external + forced
      'track-list/3/type': 'sub',
      'track-list/3/id': '1',
      'track-list/3/codec': 'subrip',
      'track-list/3/lang': 'zho',
      'track-list/3/external': 'yes',
      'track-list/3/forced': 'yes',
      'track-list/3/selected': 'yes',
      // Selected-video params, real HDR
      'video-params/pixelformat': 'yuv420p10le',
      'video-params/dw': '3840',
      'video-params/dh': '2160',
      'video-params/primaries': 'bt.2020',
      'video-params/gamma': 'pq',
      'video-params/colormatrix': 'bt.2020-ncl',
      'video-params/sig-peak': '10.0',
      'metadata/list/count': '1',
      'metadata/list/0/key': 'title',
      'metadata/list/0/value': 'Sample',
    };

void main() {
  group('parseMediaInfoProps', () {
    test('container, tracks, params, tags all land', () {
      final info = parseMediaInfoProps(_props(),
          title: 'movie.mkv', sourceLabel: '/Movies/movie.mkv');
      expect(info.container, 'matroska');
      expect(info.fileSizeBytes, 1503238553);
      expect(info.durationSec, 1423.5);
      expect(info.chapterCount, 12);
      expect(info.videoTracks, hasLength(1));
      expect(info.audioTracks, hasLength(2));
      expect(info.subtitleTracks, hasLength(1));
      final v = info.videoTracks.single;
      expect(v.codecLabel, 'HEVC · Main 10');
      expect(v.width, 3840);
      expect(v.fps, 23.976);
      expect(v.selected, isTrue);
      expect(info.audioTracks.first.channels, '5.1');
      expect(info.subtitleTracks.single.external, isTrue);
      expect(info.subtitleTracks.single.forced, isTrue);
      expect(info.pixelFormat, 'yuv420p10le');
      expect(info.tags['title'], 'Sample');
      // Overall bitrate is size*8/duration, nothing else.
      expect(info.overallBitrate, (1503238553 * 8 / 1423.5).round());
    });

    test('missing/zero values stay missing, never invented', () {
      final info = parseMediaInfoProps(
        {
          'track-list/count': '1',
          'track-list/0/type': 'video',
          'track-list/0/demux-bitrate': '0',
          'duration': '0',
          'file-size': '',
        },
        title: 'x.mp4',
      );
      expect(info.container, isNull);
      expect(info.durationSec, isNull);
      expect(info.overallBitrate, isNull);
      expect(info.videoTracks.single.bitrate, isNull);
      expect(info.videoTracks.single.codecLabel, isNull);
    });

    test('fallback file size used only when mpv reports none', () {
      final withSize = parseMediaInfoProps(_props(),
          title: 'a', fallbackFileSizeBytes: 123);
      expect(withSize.fileSizeBytes, 1503238553);
      final without = parseMediaInfoProps({'track-list/count': '0'},
          title: 'a', fallbackFileSizeBytes: 123);
      expect(without.fileSizeBytes, 123);
    });
  });

  group('formatting', () {
    test('file size', () {
      expect(formatFileSize(512), '512 B');
      expect(formatFileSize(1536), '1.50 KB');
      expect(formatFileSize(1503238553), '1.40 GB');
    });
    test('bitrate', () {
      expect(formatBitrate(15200000), '15.20 Mb/s');
      expect(formatBitrate(384000), '384 kb/s');
      expect(formatBitrate(800), '800 b/s');
    });
    test('duration', () {
      expect(formatInfoDuration(1423.5), '23:44');
      expect(formatInfoDuration(3725), '1:02:05');
      expect(formatInfoDuration(9), '0:09');
    });
    test('fps keeps real precision, drops fake zeros', () {
      expect(formatInfoFps(23.976), '23.976');
      expect(formatInfoFps(60.0), '60');
      expect(formatInfoFps(29.97), '29.97');
    });
    test('sample rate', () {
      expect(formatSampleRate(48000), '48 kHz');
      expect(formatSampleRate(44100), '44.1 kHz');
    });
  });

  group('source label sanitising', () {
    test('local path shown in full', () {
      expect(mediaInfoSourceLabel('/Movies/a.mkv'), '/Movies/a.mkv');
      expect(mediaInfoSourceLabel(r'D:\Movies\a.mkv'), r'D:\Movies\a.mkv');
    });
    test('signed stream URL reduced to host, token never shown', () {
      final label = mediaInfoSourceLabel(
          'https://cdn.example.com/path/movie.mkv?token=SECRET&exp=1');
      expect(label, 'https://cdn.example.com');
      expect(label, isNot(contains('SECRET')));
    });
    test('fd/content sources omitted', () {
      expect(mediaInfoSourceLabel('fd://42'), isNull);
      expect(mediaInfoSourceLabel('content://media/1'), isNull);
    });
  });

  group('sections + copy text', () {
    test('sections carry real values, HDR only for PQ', () {
      final info = parseMediaInfoProps(_props(),
          title: 'movie.mkv', sourceLabel: '/Movies/movie.mkv');
      final sections = mediaInfoSections(info);
      final titles = sections.map((s) => s.title).toList();
      expect(titles, containsAll(['一般', '影片軌', '音訊軌 1', '音訊軌 2', '字幕軌', '標籤']));
      final video = sections.firstWhere((s) => s.title == '影片軌');
      expect(video.rows, contains(('解析度', '3840×2160')));
      expect(video.rows, contains(('幀率', '23.976 fps')));
      expect(video.rows.any((r) => r.$1 == 'HDR' && r.$2.startsWith('PQ')),
          isTrue);
      final text = mediaInfoText(info);
      expect(text, contains('[一般]'));
      expect(text, contains('封裝格式: matroska'));
    });

    test('SDR gamma produces no HDR row', () {
      final props = _props()
        ..['video-params/gamma'] = 'bt.1886'
        ..['video-params/sig-peak'] = '1.0';
      final info = parseMediaInfoProps(props, title: 'x.mkv');
      final video =
          mediaInfoSections(info).firstWhere((s) => s.title == '影片軌');
      expect(video.rows.any((r) => r.$1 == 'HDR'), isFalse);
    });
  });

  testWidgets('sheet renders sections and copy button', (tester) async {
    final info = parseMediaInfoProps(_props(),
        title: 'movie.mkv', sourceLabel: '/Movies/movie.mkv');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showMediaInfoSheet(context, load: () async => info),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('詳細資訊'), findsOneWidget);
    expect(find.text('matroska'), findsOneWidget);
    expect(find.text('3840×2160'), findsOneWidget);
    expect(find.byKey(const Key('mediaInfoCopy')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sheet shows honest failure with retry', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showMediaInfoSheet(context, load: () async {
              calls++;
              throw StateError('nope');
            }),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('資訊讀取失敗'), findsOneWidget);
    await tester.tap(find.text('重試'));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });
}
