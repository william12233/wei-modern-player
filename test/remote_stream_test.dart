import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/open_request.dart';
import 'package:wei_modern_player/player/player_engine.dart';
import 'package:wei_modern_player/player/player_page.dart';
import 'package:wei_modern_player/remote/remote_page.dart';
import 'package:wei_modern_player/remote/remote_thumb.dart';
import 'package:wei_modern_player/remote/stream_reconnect.dart';
import 'package:wei_modern_player/remote/webdav_client.dart';
import 'package:wei_modern_player/remote/webdav_store.dart';
import 'package:wei_modern_player/settings_store.dart';

void main() {
  group('RemoteReconnectGuard', () {
    test('one attempt per episode, no loop on immediate failure', () {
      final guard = RemoteReconnectGuard();
      expect(guard.tryBegin(const Duration(minutes: 20)), isTrue);
      // While the reconnect is opening, no second attempt.
      expect(guard.tryBegin(const Duration(minutes: 20)), isFalse);
      guard.endAttempt();
      // It failed again right away: budget spent, error shows.
      expect(guard.tryBegin(const Duration(minutes: 20)), isFalse);
      expect(guard.exhausted, isTrue);
    });

    test('progress past the reconnect point restores the attempt', () {
      final guard = RemoteReconnectGuard();
      expect(guard.tryBegin(const Duration(minutes: 20)), isTrue);
      guard.endAttempt();
      guard.noteProgress(const Duration(minutes: 20, seconds: 10));
      expect(guard.tryBegin(const Duration(minutes: 20)), isFalse);
      // Played on for 15s+: the fresh URL works, a later expiry
      // gets its own single reconnect.
      guard.noteProgress(const Duration(minutes: 20, seconds: 15));
      expect(guard.tryBegin(const Duration(minutes: 55)), isTrue);
    });

    test('reset (new item / manual retry) restores the attempt', () {
      final guard = RemoteReconnectGuard();
      guard.tryBegin(Duration.zero);
      guard.endAttempt();
      expect(guard.tryBegin(Duration.zero), isFalse);
      guard.reset();
      expect(guard.tryBegin(Duration.zero), isTrue);
    });
  });

  group('reconnect eligibility', () {
    test('only http streams with auth headers can re-resolve', () {
      expect(isRemoteStream('https://dav.example/a.mkv', {'A': 'b'}), isTrue);
      expect(isRemoteStream('https://dav.example/a.mkv', const {}), isFalse);
      expect(isRemoteStream('/storage/a.mkv', {'A': 'b'}), isFalse);
      expect(isRemoteStream('fd://42', {'A': 'b'}), isFalse);
    });

    test('expired-signature errors retry, format errors do not', () {
      const src = 'https://dav.example/a.mkv';
      expect(reconnectWorthTrying('HTTP error 403 Forbidden', source: src),
          isTrue);
      expect(reconnectWorthTrying('HTTP error 404', source: src), isTrue);
      expect(reconnectWorthTrying('connection timed out', source: src), isTrue);
      expect(
          reconnectWorthTrying('Failed to open stream', source: src), isTrue);
      expect(reconnectWorthTrying('unsupported codec', source: src), isFalse);
      expect(reconnectWorthTrying('invalid data found', source: src), isFalse);
    });

    test('premature completion means the stream was cut', () {
      expect(
          isPrematureCompletion(
              position: const Duration(minutes: 20),
              duration: const Duration(minutes: 90)),
          isTrue);
      expect(
          isPrematureCompletion(
              position: const Duration(minutes: 89, seconds: 50),
              duration: const Duration(minutes: 90)),
          isFalse);
      expect(
          isPrematureCompletion(
              position: Duration.zero, duration: Duration.zero),
          isFalse);
    });

    test('stall needs playing + buffering + no advance', () {
      bool stalled(
              {bool playing = true,
              bool buffering = true,
              int sinceSec = 31}) =>
          isStreamStalled(
            playing: playing,
            buffering: buffering,
            position: const Duration(minutes: 20),
            duration: const Duration(minutes: 90),
            sinceAdvance: Duration(seconds: sinceSec),
          );
      expect(stalled(), isTrue);
      expect(stalled(sinceSec: 10), isFalse);
      expect(stalled(playing: false), isFalse);
      expect(stalled(buffering: false), isFalse);
    });
  });

  group('remoteThumbCacheKey', () {
    WebDavEntry entry({int? size = 100, DateTime? modified}) => WebDavEntry(
          name: 'a.mkv',
          url: 'https://dav.mypikpak.com/Movies/a.mkv',
          isDirectory: false,
          sizeBytes: size,
          modified: modified,
        );

    test('stable, file-version sensitive, leaks no URL', () {
      final a = remoteThumbCacheKey(serverId: 'srv1', entry: entry());
      expect(remoteThumbCacheKey(serverId: 'srv1', entry: entry()), a);
      expect(remoteThumbCacheKey(serverId: 'srv1', entry: entry(size: 200)),
          isNot(a));
      expect(
          remoteThumbCacheKey(
              serverId: 'srv1', entry: entry(modified: DateTime.utc(2026))),
          isNot(a));
      expect(remoteThumbCacheKey(serverId: 'srv2', entry: entry()), isNot(a));
      expect(a, isNot(contains('mypikpak')));
      expect(a, matches(RegExp(r'^[0-9a-f]{32}$')));
    });
  });

  group('player auto-reconnect', () {
    testWidgets(
        'remote error re-opens once at the same position, '
        'second failure shows the error', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final engine = _ReconnectEngine();
      const source = 'http://127.0.0.1:1/Movies/a.mkv';
      await tester.pumpWidget(MaterialApp(
        home: PlayerPage(
          settings: settings,
          path: source,
          title: 'a.mkv',
          items: const [
            OpenItem(
              source: source,
              title: 'a.mkv',
              identity: 'webdav:srv1:/Movies/a.mkv',
              httpHeaders: {'Authorization': 'Basic xyz'},
            ),
          ],
          engineOverride: engine,
        ),
      ));
      // Initial open: redirect resolution runs against the test
      // HttpClient (400 -> fall back to the original URL); let
      // real async complete, then render.
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(engine.opens, [source]);

      // Signed URL expires at 20:00.
      engine.setPosition(const Duration(minutes: 20));
      engine.errors.add('HTTP error 403 Forbidden');
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(engine.opens, [source, source]);
      expect(engine.seeks, contains(const Duration(minutes: 20)));
      expect(find.text('播放失敗'), findsNothing);

      // The reconnected stream fails immediately too: no third
      // open, the real error is shown.
      engine.errors.add('HTTP error 403 Forbidden');
      await tester.pump(const Duration(milliseconds: 300));
      expect(engine.opens, hasLength(2));
      expect(find.text('播放失敗'), findsOneWidget);
    });

    testWidgets('local file error never reconnects', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      final engine = _ReconnectEngine();
      await tester.pumpWidget(MaterialApp(
        home: PlayerPage(
          settings: settings,
          path: '/storage/a.mkv',
          title: 'a.mkv',
          engineOverride: engine,
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(engine.opens, ['/storage/a.mkv']);
      engine.errors.add('HTTP error 403 Forbidden');
      await tester.pump(const Duration(milliseconds: 300));
      expect(engine.opens, hasLength(1));
      expect(find.text('播放失敗'), findsOneWidget);
    });
  });

  group('remote list thumbnails', () {
    Future<SettingsStore> pumpRemote(WidgetTester tester,
        {required bool thumbs}) async {
      SharedPreferences.setMockInitialValues({
        'webdavServers':
            '[{"id":"srv1","name":"PikPak","url":"https://dav.mypikpak.com/",'
                '"username":"user@example.com"}]',
        'fieldThumb': thumbs,
      });
      final settings = await SettingsStore.load();
      final prefs = await SharedPreferences.getInstance();
      final store = WebDavStore(prefs, vault: _FakeVault());
      final client = MockClient((_) async => http.Response(
            _propfindBody(30),
            207,
            headers: {'content-type': 'application/xml'},
          ));
      await tester.pumpWidget(MaterialApp(
        home: RemotePage(
          settings: settings,
          storeOverride: store,
          clientOverride: (server, password) =>
              WebDavClient(server, password, client: client),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('PikPak'));
      await tester.pump(const Duration(milliseconds: 300));
      return settings;
    }

    testWidgets('only visible rows build thumbnails', (tester) async {
      await pumpRemote(tester, thumbs: true);
      final built = find.byType(RemoteThumb).evaluate().length;
      expect(built, greaterThan(0));
      // 30 videos in the folder, but only a screenful (+ small
      // cache extent) may start grabbing frames.
      expect(built, lessThan(15));
      expect(find.text('movie00.mkv'), findsOneWidget);
    });

    testWidgets('preview toggle off means icon rows, no grabs', (tester) async {
      await pumpRemote(tester, thumbs: false);
      expect(find.byType(RemoteThumb), findsNothing);
      expect(find.text('movie00.mkv'), findsOneWidget);
    });
  });
}

String _propfindBody(int videos) {
  final buf = StringBuffer('<?xml version="1.0"?><multistatus xmlns="DAV:">'
      '<response><href>/</href><propstat><prop>'
      '<resourcetype><collection/></resourcetype>'
      '</prop></propstat></response>');
  for (var i = 0; i < videos; i++) {
    final name = 'movie${i.toString().padLeft(2, '0')}.mkv';
    buf.write('<response><href>/$name</href><propstat><prop>'
        '<displayname>$name</displayname><resourcetype/>'
        '<getcontentlength>1073741824</getcontentlength>'
        '</prop></propstat></response>');
  }
  buf.write('</multistatus>');
  return buf.toString();
}

class _FakeVault implements PasswordVault {
  @override
  Future<String?> read(String serverId) async => 'secret';
  @override
  Future<void> write(String serverId, String password) async {}
  @override
  Future<void> delete(String serverId) async {}
}

/// Fake engine recording opens/seeks, with a drivable error
/// stream and position for reconnect tests.
class _ReconnectEngine extends PlayerEngine {
  final opens = <String>[];
  final seeks = <Duration>[];
  final errors = StreamController<String>.broadcast();
  final _bool = StreamController<bool>.broadcast();
  final _positions = StreamController<Duration>.broadcast();
  final _snap = ValueNotifier(const EngineSnapshot(
    playing: true,
    duration: Duration(minutes: 90),
    videoWidth: 1280,
    videoHeight: 720,
  ));

  void setPosition(Duration pos) =>
      _snap.value = _snap.value.copyWith(position: pos);

  @override
  PlaybackEngine get kind => PlaybackEngine.libmpv;
  @override
  ValueNotifier<EngineSnapshot> get snapshot => _snap;
  @override
  Stream<bool> get playingStream => _bool.stream;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<bool> get completedStream => _bool.stream;
  @override
  Stream<String> get errorStream => errors.stream;
  @override
  Future<void> open(String path,
      {Map<String, String> httpHeaders = const {}}) async {
    opens.add(path);
  }

  @override
  Future<void> seek(Duration position, {bool exact = false}) async => seeks.add(position);
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<void> setVolume(double volume100) async {}
  @override
  Widget buildVideo({required BoxFit fit}) => const SizedBox.expand();
  @override
  void dispose() {}
}
