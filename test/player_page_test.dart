import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wei_modern_player/player_page.dart';
import 'package:wei_modern_player/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Regression (preview.18-20 white/frozen player): overlay bars return
  // Positioned, which must be a direct Stack child. Wrapping them in
  // RepaintBoundary threw a ParentData error and blanked the page.
  testWidgets('Positioned overlay must be direct Stack child',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Stack(children: [
        Positioned(top: 0, left: 0, right: 0, child: Text('top')),
        Positioned(bottom: 0, left: 0, right: 0, child: Text('bottom')),
      ]),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('top'), findsOneWidget);
    expect(find.text('bottom'), findsOneWidget);
  });

  testWidgets('player page builds with controls, no layout error',
      (tester) async {
    try {
      MediaKit.ensureInitialized();
    } catch (_) {
      markTestSkipped('libmpv unavailable in this environment');
      return;
    }
    tester.view.physicalSize = const Size(800, 450);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.load();
    await tester.pumpWidget(MaterialApp(
      home: PlayerPage(
        settings: settings,
        path: '/nonexistent/test.mp4',
        title: 'test.mp4',
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.play_arrow), findsWidgets);
    expect(find.byType(Slider), findsWidgets);
    expect(find.text('test.mp4'), findsWidgets);
  });
}
