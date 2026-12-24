import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/open_request.dart';
import 'package:wei_modern_player/remote/webdav_client.dart';
import 'package:wei_modern_player/remote/webdav_store.dart';
import 'package:wei_modern_player/settings_backup.dart';
import 'package:wei_modern_player/settings_store.dart';

const _server = WebDavServer(
  id: 'srv1',
  name: 'PikPak',
  url: 'https://dav.mypikpak.com/',
  username: 'user@example.com',
);

class _FakeVault implements PasswordVault {
  final Map<String, String> values = {};
  bool fail = false;

  @override
  Future<String?> read(String serverId) async {
    if (fail) throw StateError('vault unavailable');
    return values[serverId];
  }

  @override
  Future<void> write(String serverId, String password) async {
    if (fail) throw StateError('vault unavailable');
    values[serverId] = password;
  }

  @override
  Future<void> delete(String serverId) async => values.remove(serverId);
}

void main() {
  group('normalizeWebDavUrl', () {
    test('bare PikPak host becomes https root', () {
      expect(
          normalizeWebDavUrl('dav.mypikpak.com'), 'https://dav.mypikpak.com/');
      expect(normalizeWebDavUrl(' https://dav.mypikpak.com '),
          'https://dav.mypikpak.com/');
    });

    test('legacy wrong PikPak host is corrected', () {
      expect(normalizeWebDavUrl('dav.pikpak.com'), 'https://dav.mypikpak.com/');
      expect(normalizeWebDavUrl('https://dav.pikpak.com/'),
          'https://dav.mypikpak.com/');
    });

    test('path gains trailing slash, query/fragment dropped', () {
      expect(normalizeWebDavUrl('https://nas.local:5006/dav?x=1#y'),
          'https://nas.local:5006/dav/');
    });

    test('rejects non-http, empty and embedded credentials', () {
      expect(normalizeWebDavUrl(''), isNull);
      expect(normalizeWebDavUrl('ftp://example.com/'), isNull);
      expect(normalizeWebDavUrl('https://user:pass@example.com/'), isNull);
    });
  });

  group('parsePropfind', () {
    const body = '''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/</d:href>
    <d:propstat><d:prop><d:displayname></d:displayname>
      <d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/Movies/</d:href>
    <d:propstat><d:prop><d:displayname>Movies</d:displayname>
      <d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/Movies/My%20Movie%202026.mkv</d:href>
    <d:propstat><d:prop>
      <d:getcontentlength>1234567</d:getcontentlength>
      <d:getlastmodified>Wed, 24 Dec 2026 03:00:00 GMT</d:getlastmodified>
      <d:getcontenttype>video/x-matroska</d:getcontenttype>
      <d:resourcetype/></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>https://dav.mypikpak.com/Movies/My%20Movie%202026.zh-TW.srt</d:href>
    <d:propstat><d:prop><d:resourcetype/></d:prop></d:propstat>
  </d:response>
  <d:response>
    <d:href>/Movies/A%20%26%20B.mp4</d:href>
    <d:propstat><d:prop><d:displayname>A &amp; B.mp4</d:displayname>
      <d:resourcetype/></d:prop></d:propstat>
  </d:response>
</d:multistatus>''';

    test('drops self, decodes names, sorts folders first', () {
      final entries =
          parsePropfind(body, requestUrl: 'https://dav.mypikpak.com/');
      expect(entries.map((e) => e.name), [
        'Movies',
        'A & B.mp4',
        'My Movie 2026.mkv',
        'My Movie 2026.zh-TW.srt',
      ]);
      final movie = entries[2];
      expect(
          movie.url, 'https://dav.mypikpak.com/Movies/My%20Movie%202026.mkv');
      expect(movie.isMedia, isTrue);
      expect(movie.sizeBytes, 1234567);
      expect(movie.modified, DateTime.utc(2026, 12, 24, 3));
      expect(entries[3].isSubtitle, isTrue);
      expect(entries.first.isDirectory, isTrue);
    });

    test('subfolder listing drops only itself', () {
      final entries = parsePropfind(
          body.replaceAll('<d:href>/</d:href>', '<d:href>/Movies/</d:href>'),
          requestUrl: 'https://dav.mypikpak.com/Movies/');
      expect(entries.where((e) => e.name == 'Movies'), isEmpty);
      expect(entries.length, 3);
    });
  });

  group('auth', () {
    test('basic header and stream headers', () {
      expect(basicAuthHeader('u', 'p'),
          'Basic ${base64Encode(utf8.encode('u:p'))}');
      expect(webDavStreamHeaders(_server, 'secret'),
          {'Authorization': basicAuthHeader('user@example.com', 'secret')});
      const anon = WebDavServer(
          id: 'a', name: 'A', url: 'https://example.com/', username: '');
      expect(webDavStreamHeaders(anon, ''), isEmpty);
    });

    test('digest header matches RFC 7616 example shape', () {
      final header = digestAuthHeader(
        challenge:
            'Digest realm="testrealm@host.com", qop="auth", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41"',
        method: 'GET',
        uri: '/dir/index.html',
        username: 'Mufasa',
        password: 'Circle Of Life',
        cnonce: '0a4f113b',
      );
      // RFC 2617 worked example response value.
      expect(header, contains('response="6629fae49393a05397450978507c4ef1"'));
      expect(header, contains('qop=auth'));
    });

    test('identity carries no password and round-trips', () {
      final identity = webDavIdentity(
          'srv1', 'https://dav.mypikpak.com/Movies/My%20Movie.mkv');
      expect(identity, 'webdav:srv1:/Movies/My%20Movie.mkv');
      final parsed = parseWebDavIdentity(identity)!;
      expect(parsed.serverId, 'srv1');
      expect(webDavUrlForPath(_server, parsed.path),
          'https://dav.mypikpak.com/Movies/My%20Movie.mkv');
      expect(parseWebDavIdentity('https://example.com/x.mkv'), isNull);
    });
  });

  group('WebDavClient', () {
    test('PROPFIND sends Depth 1 and Basic auth', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(
            '<d:multistatus xmlns:d="DAV:"></d:multistatus>', 207);
      });
      await WebDavClient(_server, 'secret', client: client).list();
      expect(seen.method, 'PROPFIND');
      expect(seen.headers['Depth'], '1');
      expect(seen.headers['Authorization'],
          basicAuthHeader('user@example.com', 'secret'));
    });

    test('401 with digest challenge retries with Digest', () async {
      final auths = <String?>[];
      final client = MockClient((request) async {
        auths.add(request.headers['Authorization']);
        if (auths.length == 1) {
          return http.Response('', 401, headers: {
            'www-authenticate':
                'Digest realm="dav", nonce="abc123", qop="auth"',
          });
        }
        return http.Response(
            '<d:multistatus xmlns:d="DAV:"></d:multistatus>', 207);
      });
      await WebDavClient(_server, 'secret', client: client).list();
      expect(auths.first, startsWith('Basic '));
      expect(auths.last, startsWith('Digest '));
    });

    test('errors map to plain kinds, never leak credentials', () async {
      for (final (status, kind) in [
        (401, WebDavErrorKind.auth),
        (403, WebDavErrorKind.auth),
        (404, WebDavErrorKind.notFound),
        (500, WebDavErrorKind.server),
      ]) {
        final client = MockClient((_) async => http.Response('', status));
        await expectLater(
          WebDavClient(_server, 'secret', client: client).list(),
          throwsA(isA<WebDavException>()
              .having((e) => e.kind, 'kind', kind)
              .having((e) => e.message, 'message', isNot(contains('secret')))),
        );
      }
      final offline = MockClient((_) async => throw http.ClientException('x'));
      await expectLater(
        WebDavClient(_server, 'secret', client: offline).list(),
        throwsA(isA<WebDavException>()
            .having((e) => e.kind, 'kind', WebDavErrorKind.network)),
      );
    });
  });

  group('WebDavStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('password goes to vault only, metadata to prefs', () async {
      final vault = _FakeVault();
      final store = await WebDavStore.load(vault: vault);
      await store.upsert(_server, password: 'secret');
      expect(vault.values['srv1'], 'secret');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('webdavServers'), isNot(contains('secret')));
      expect(store.servers, [_server]);
      expect(await store.passwordFor('srv1'), 'secret');
    });

    test('edit with null password keeps it; empty clears; remove deletes',
        () async {
      final vault = _FakeVault();
      final store = await WebDavStore.load(vault: vault);
      await store.upsert(_server, password: 'secret');
      await store.upsert(_server.copyWith(name: 'Renamed'));
      expect(await store.passwordFor('srv1'), 'secret');
      await store.upsert(_server, password: '');
      expect(await store.passwordFor('srv1'), '');
      await store.upsert(_server, password: 'again');
      await store.remove('srv1');
      expect(store.servers, isEmpty);
      expect(vault.values, isEmpty);
    });

    test('corrupt stored list reads as empty, does not throw', () async {
      SharedPreferences.setMockInitialValues({'webdavServers': 'not json {'});
      final store = await WebDavStore.load(vault: _FakeVault());
      expect(store.servers, isEmpty);
      SharedPreferences.setMockInitialValues(
          {'webdavServers': '{"not":"a list"}'});
      final store2 = await WebDavStore.load(vault: _FakeVault());
      expect(store2.servers, isEmpty);
    });

    test('vault failure persists nothing', () async {
      final vault = _FakeVault()..fail = true;
      final store = await WebDavStore.load(vault: vault);
      await expectLater(
          store.upsert(_server, password: 'secret'), throwsStateError);
      expect(store.servers, isEmpty);
    });
  });

  group('integration guards', () {
    test('open item headers never serialise', () {
      const item = OpenItem(
        source: 'https://dav.mypikpak.com/a.mkv',
        title: 'a.mkv',
        identity: 'webdav:srv1:/a.mkv',
        httpHeaders: {'Authorization': 'Basic c2VjcmV0'},
      );
      expect(jsonEncode(item.toJson()), isNot(contains('c2VjcmV0')));
      expect(jsonEncode(item.toJson()), isNot(contains('Authorization')));
    });

    test('settings backup carries only the remote toggle', () {
      final backup = encodeSettingsBackup({
        'remoteEnabled': false,
        'webdavServers': '[{"id":"srv1"}]',
      });
      expect(backup, contains('remoteEnabled'));
      expect(backup, isNot(contains('webdavServers')));
    });

    test('remoteEnabled defaults on and persists', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await SettingsStore.load();
      expect(settings.remoteEnabled, isTrue);
      settings.remoteEnabled = false;
      expect(settings.remoteEnabled, isFalse);
    });
  });

  group('resolveStreamUrl', () {
    test('follows cross-host redirect, drops auth, keeps signed URL', () async {
      final seenAuth = <String?>[];
      final client = MockClient((request) async {
        seenAuth.add(request.headers['Authorization']);
        if (request.url.host == 'dav.mypikpak.com') {
          return http.Response('', 302, headers: {
            'location':
                'https://dl-1.mypikpak.com/download/?fid=abc&expire=999',
          });
        }
        return http.Response('', 206);
      });
      final resolved = await resolveStreamUrl(
        'https://dav.mypikpak.com/Movies/a.mkv',
        {'Authorization': 'Basic xyz'},
        client: client,
      );
      expect(resolved.url,
          'https://dl-1.mypikpak.com/download/?fid=abc&expire=999');
      expect(resolved.headers, isEmpty);
      expect(seenAuth, ['Basic xyz', null]);
    });

    test('direct 206 keeps original URL and headers', () async {
      final client = MockClient((_) async => http.Response('', 206));
      final resolved = await resolveStreamUrl(
        'https://nas.local/dav/a.mkv',
        {'Authorization': 'Basic xyz'},
        client: client,
      );
      expect(resolved.url, 'https://nas.local/dav/a.mkv');
      expect(resolved.headers, {'Authorization': 'Basic xyz'});
    });

    test('failure falls back to original URL and headers', () async {
      final client =
          MockClient((_) async => throw http.ClientException('down'));
      final resolved = await resolveStreamUrl(
        'https://dav.mypikpak.com/a.mkv',
        {'Authorization': 'Basic xyz'},
        client: client,
      );
      expect(resolved.url, 'https://dav.mypikpak.com/a.mkv');
      expect(resolved.headers, {'Authorization': 'Basic xyz'});
    });
  });
}
