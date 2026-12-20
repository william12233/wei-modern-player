import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/main.dart';
import 'package:wei_modern_player/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app shows library and history, no tooltips', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(WmpApp(settings: settings));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('媒體庫'), findsWidgets);
    expect(find.byIcon(Icons.history), findsWidgets);
    // NavigationDestination labels become internal Tooltip messages;
    // the theme suppresses display (manual trigger, 365-day wait).
    for (final w in tester.widgetList<Tooltip>(find.byType(Tooltip))) {
      expect(w.message ?? '', isIn(['', '媒體庫', '紀錄']));
    }
  });

  testWidgets('settings has categories, no tooltip', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester
        .pumpWidget(MaterialApp(home: SettingsPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('外觀'), findsWidgets);
    for (final w in tester.widgetList<Tooltip>(find.byType(Tooltip))) {
      expect(w.message ?? '', isEmpty);
    }
  });

  testWidgets('history page pumps without layout error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester
        .pumpWidget(MaterialApp(home: HistoryPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('紀錄'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history entry delete with undo, and delete-all entry',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'recentFiles': [
        'content://media/external/video/Alpha.mkv',
        'content://media/external/video/Beta.mkv',
      ],
      'resumePositions': ['content://media/external/video/Alpha.mkv|42'],
      'resumeDurations': ['content://media/external/video/Alpha.mkv|100'],
    });
    final settings = await SettingsStore.load();
    await tester
        .pumpWidget(MaterialApp(home: HistoryPage(settings: settings)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('全部刪除'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
    await tester.tap(find.byKey(
        const Key('historyDelete:content://media/external/video/Alpha.mkv')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(settings.recentFiles,
        ['content://media/external/video/Beta.mkv']);
    expect(settings.resumePositions, isEmpty);
    expect(find.text('已刪除紀錄'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('復原'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(settings.recentFiles.first,
        'content://media/external/video/Alpha.mkv');
    expect(settings.resumePositions.values, [42]);
    expect(tester.takeException(), isNull);
  });
}
