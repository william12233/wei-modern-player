import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/update_service.dart';

void main() {
  group('SHA-256 update verification', () {
    // sha256("abc") known vector.
    const abc =
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    test('parseChecksums reads sha256sum format', () {
      final m = parseChecksums(
          '$abc  WMP-0.1.5-android-arm64.apk\n'
          '${'0' * 64} *dist/WMP-0.1.5-setup.exe\n'
          'garbage line\n');
      expect(m['WMP-0.1.5-android-arm64.apk'], abc);
      expect(m['WMP-0.1.5-setup.exe'], '0' * 64);
      expect(m.length, 2);
    });
    test('sha256Matches accepts exact, rejects tampered', () {
      expect(sha256Matches('abc'.codeUnits, abc), isTrue);
      expect(sha256Matches('abd'.codeUnits, abc), isFalse);
      expect(sha256Matches('abc'.codeUnits, abc.toUpperCase()), isTrue);
    });
  });

  group('release notes bullets for update dialog', () {
    test('bullets kept, headings and decoration dropped', () {
      expect(
        parseReleaseNotes('## 0.1.4\n\n- 修正**黑邊**\n- 新增 `逐幀`\n\n'),
        ['修正黑邊', '新增 逐幀'],
      );
    });
    test('plain lines from old releases are not hidden', () {
      expect(parseReleaseNotes('舊版說明一行\n第二行'), ['舊版說明一行', '第二行']);
    });
    test('empty body gives empty list', () {
      expect(parseReleaseNotes(''), isEmpty);
      expect(parseReleaseNotes('\n\n'), isEmpty);
    });
  });

  test('same stable version is not an update (no loop)', () {
    expect(UpdateService.isNewer('0.1.0', '0.1.0', 36), isFalse);
  });
  test('higher stable version is an update', () {
    expect(UpdateService.isNewer('0.2.0', '0.1.0', 36), isTrue);
    expect(UpdateService.isNewer('0.1.1', '0.1.0-preview.35', 35), isTrue);
  });
  test('stable of same core is an update over its preview', () {
    // Regression: preview.35 users were never offered formal 0.1.0
    // because the core versions compared equal and a stable tag has
    // no preview number to compare against the build number.
    expect(UpdateService.isNewer('0.1.0', '0.1.0-preview.35', 35), isTrue);
  });
  test('newer preview build is an update', () {
    expect(UpdateService.isNewer('0.1.0-preview.36', '0.1.0-preview.35', 35),
        isTrue);
    expect(UpdateService.isNewer('0.1.0-preview.35', '0.1.0-preview.35', 35),
        isFalse);
    expect(UpdateService.isNewer('0.1.0-preview.34', '0.1.0-preview.35', 35),
        isFalse);
  });
  test('preview built after stable is an update, older preview is not', () {
    // Preview N and the stable build number share the CI run-number
    // scale, so a same-core preview only wins when built later.
    expect(UpdateService.isNewer('0.1.0-preview.37', '0.1.0', 36), isTrue);
    expect(UpdateService.isNewer('0.1.0-preview.35', '0.1.0', 36), isFalse);
  });
  test('lower core version is never an update', () {
    expect(UpdateService.isNewer('0.1.0', '0.2.0-preview.50', 50), isFalse);
    expect(UpdateService.isNewer('0.1.0-preview.99', '0.2.0', 60), isFalse);
  });

  // Preview N restarts at 1 per base version; same-core ranking is by
  // publish (build) order, never by N alone.
  group('per-version preview numbering', () {
    final t0 = DateTime.utc(2026, 12, 20, 4);
    final t1 = DateTime.utc(2026, 12, 20, 6);
    test('preview.1 built after installed stable is an update', () {
      expect(
          UpdateService.isNewer('0.1.1-preview.1', '0.1.1', 40,
              remotePublished: t1, currentPublished: t0),
          isTrue);
    });
    test('preview.2 built after legacy preview.38 is an update', () {
      expect(
          UpdateService.isNewer('0.1.1-preview.2', '0.1.1-preview.38', 38,
              remotePublished: t1, currentPublished: t0),
          isTrue);
    });
    test('same-core stable published before installed preview is not', () {
      expect(
          UpdateService.isNewer('0.1.1', '0.1.1-preview.2', 45,
              remotePublished: t0, currentPublished: t1),
          isFalse);
    });
    test('same-core stable published after installed preview is', () {
      expect(
          UpdateService.isNewer('0.1.2', '0.1.2-preview.1', 50,
              remotePublished: t1, currentPublished: t0),
          isTrue);
    });
    test('own release is not an update', () {
      expect(
          UpdateService.isNewer('0.1.2-preview.1', '0.1.2-preview.1', 50,
              remotePublished: t0, currentPublished: t0),
          isFalse);
    });
  });

  // Portable updater: after a successful update a cmd window stayed
  // open showing 「找不到批次檔」 because the batch script ended with
  // a bare self-delete and no exit, and was launched minimized
  // instead of without a window.
  group('portable updater script', () {
    final script = UpdateService.portableUpdateScript(
      processId: 4242,
      source: r'C:/Temp/wmp-update/WMP-0.1.2',
      exeDir: r'D:/WMP-0.1.0-preview.19',
      exeName: 'WMP.exe',
    );

    test('self-delete and exit are one final parsed line', () {
      final lines = script.trim().split('\n').map((l) => l.trim()).toList();
      expect(lines.last, r'del "%~f0" & exit');
      // No bare self-delete line cmd would try to read past.
      expect(lines.where((l) => l == r'del "%~f0"'), isEmpty);
    });

    test('waits, copies, relaunches, and keeps the log', () {
      expect(script, contains(r'set LOG=%TEMP%\wmp-update.log'));
      expect(script, contains('Wait-Process -Id 4242'));
      expect(
          script,
          contains(r'robocopy "C:\Temp\wmp-update\WMP-0.1.2" '
              r'"D:\WMP-0.1.0-preview.19"'));
      expect(script, contains(r'start "" "D:\WMP-0.1.0-preview.19\WMP.exe"'));
      // Relaunch happens before the script deletes itself.
      expect(
          script.indexOf('start ""'), lessThan(script.indexOf(r'del "%~f0"')));
    });

    test('launches without a console window, not minimized', () {
      final args = UpdateService.portableUpdateLaunchArgs(
          r'C:/Temp/wmp-apply-update.bat');
      expect(args, contains('/b'));
      expect(args, isNot(contains('/min')));
      expect(args.last, r'C:\Temp\wmp-apply-update.bat');
    });
  });

  test('higher core preview.1 over lower stable, lower core never', () {
    final t0 = DateTime.utc(2026, 12, 20, 4);
    final t1 = DateTime.utc(2026, 12, 20, 6);
    expect(
        UpdateService.isNewer('0.1.2-preview.1', '0.1.1', 40,
            remotePublished: t1, currentPublished: t0),
        isTrue);
    expect(
        UpdateService.isNewer('0.1.1-preview.9', '0.1.2', 60,
            remotePublished: t1, currentPublished: t0),
        isFalse);
  });
}
