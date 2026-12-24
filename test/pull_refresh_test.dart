// Pull-to-refresh at every level: library (folder/tree/all,
// incl. short/empty content), records, remote server list and
// every remote folder depth.
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/library/history_page.dart';
import 'package:wei_modern_player/library/library_page.dart';
import 'package:wei_modern_player/remote/remote_page.dart';
import 'package:wei_modern_player/remote/webdav_client.dart';
import 'package:wei_modern_player/remote/webdav_store.dart';
import 'package:wei_modern_player/settings_store.dart';

Future<void> _pull(WidgetTester tester) async {
  await tester.drag(find.byType(ListView).first, const Offset(0, 320));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('library empty level is pullable', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(home: LibraryPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(RefreshIndicator), findsOneWidget);
    final list = tester.widget<ListView>(find.byType(ListView).first);
    expect(list.physics, isA<AlwaysScrollableScrollPhysics>());
    await _pull(tester); // must not throw / hang
  });

  testWidgets('records pull reloads history', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester
        .pumpWidget(MaterialApp(home: HistoryPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('尚無紀錄'), findsOneWidget);
    // Written behind the page's back; only a reload shows it.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('recentFiles', ['https://x/movie.mkv']);
    await _pull(tester);
    expect(find.text('movie.mkv'), findsOneWidget);
  });

  testWidgets('remote server list pull reloads servers', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    final prefs = await SharedPreferences.getInstance();
    final store = WebDavStore(prefs, vault: _FakeVault());
    await tester.pumpWidget(MaterialApp(
      home: RemotePage(settings: settings, storeOverride: store),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('還沒有伺服器'), findsOneWidget);
    await prefs.setString(
        'webdavServers',
        '[{"id":"srv1","name":"PikPak","url":"https://dav.mypikpak.com/",'
            '"username":"user@example.com"}]');
    await _pull(tester);
    expect(find.text('PikPak'), findsOneWidget);
  });

  testWidgets('remote folder pull relists current depth', (tester) async {
    SharedPreferences.setMockInitialValues({
      'webdavServers':
          '[{"id":"srv1","name":"PikPak","url":"https://dav.mypikpak.com/",'
              '"username":"user@example.com"}]',
      'fieldThumb': false,
    });
    final settings = await SettingsStore.load();
    final prefs = await SharedPreferences.getInstance();
    final store = WebDavStore(prefs, vault: _FakeVault());
    var lists = 0;
    final client = MockClient((_) async {
      lists++;
      return http.Response(_body, 207,
          headers: {'content-type': 'application/xml'});
    });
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
    expect(lists, 1);
    expect(find.text('movie.mkv'), findsOneWidget);
    await _pull(tester);
    expect(lists, 2);
    // One level deeper: pull relists that folder too.
    await tester.tap(find.text('sub'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(lists, 3);
    await _pull(tester);
    expect(lists, 4);
  });
}

const _body = '<?xml version="1.0"?><multistatus xmlns="DAV:">'
    '<response><href>/</href><propstat><prop>'
    '<resourcetype><collection/></resourcetype>'
    '</prop></propstat></response>'
    '<response><href>/sub/</href><propstat><prop>'
    '<displayname>sub</displayname>'
    '<resourcetype><collection/></resourcetype>'
    '</prop></propstat></response>'
    '<response><href>/movie.mkv</href><propstat><prop>'
    '<displayname>movie.mkv</displayname><resourcetype/>'
    '<getcontentlength>1073741824</getcontentlength>'
    '</prop></propstat></response>'
    '</multistatus>';

class _FakeVault implements PasswordVault {
  @override
  Future<String?> read(String serverId) async => 'secret';
  @override
  Future<void> write(String serverId, String password) async {}
  @override
  Future<void> delete(String serverId) async {}
}
