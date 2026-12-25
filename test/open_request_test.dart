import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/open_coordinator.dart';
import 'package:wei_modern_player/open_request.dart';

void main() {
  group('command line parsing (Windows association / multi-select)', () {
    bool exists(String p) => p.startsWith(r'C:\') || p.startsWith('/home/');

    test('single file with spaces, quoted', () {
      final items = parseCommandLineArgs([r'"C:\Users\a b\my movie.mkv"'],
          exists: exists);
      expect(items, hasLength(1));
      expect(items.single.source, r'C:\Users\a b\my movie.mkv');
      expect(items.single.title, 'my movie.mkv');
    });

    test('multi-file becomes a queue in order, deduped', () {
      final items = parseCommandLineArgs(
          [r'C:\v\b.mp4', r'C:\v\a.mp4', r'C:\v\b.mp4'],
          exists: exists);
      expect(items.map((e) => e.title), ['b.mp4', 'a.mp4']);
    });

    test('flags and missing files ignored, stream URL kept', () {
      final items = parseCommandLineArgs(
          ['--flag', r'D:\gone.mkv', 'https://example.com/x.m3u8'],
          exists: exists);
      expect(items, hasLength(1));
      expect(items.single.kind, OpenSourceKind.network);
    });

    test('unlisted extension still opens when the file exists', () {
      final items = parseCommandLineArgs([r'C:\v\clip.xyz'], exists: exists);
      expect(items, hasLength(1));
    });
  });

  group('intent parsing (Android VIEW/SEND)', () {
    test('VIEW content uri keeps identity + display name', () {
      final items = parseIntentMap({
        'action': 'android.intent.action.VIEW',
        'uris': ['content://media/external/video/media/42'],
        'mimeType': 'video/mp4',
        'displayNames': {'content://media/external/video/media/42': '旅行.mp4'},
        'sizes': {'content://media/external/video/media/42': 12345},
      });
      expect(items.single.kind, OpenSourceKind.contentUri);
      expect(items.single.title, '旅行.mp4');
      expect(items.single.resumeKey, 'content://media/external/video/media/42');
      expect(items.single.sizeBytes, 12345);
    });

    test('SEND_MULTIPLE keeps order', () {
      final items = parseIntentMap({
        'action': 'android.intent.action.SEND_MULTIPLE',
        'uris': ['content://a/1', 'content://a/2'],
        'mimeType': 'video/*',
      });
      expect(items, hasLength(2));
    });

    test('SEND shared text with a stream link', () {
      final items = parseIntentMap({
        'action': 'android.intent.action.SEND',
        'uris': <String>[],
        'mimeType': 'text/plain',
        'text': '看這個 https://example.com/live.m3u8。',
      });
      expect(items.single.source, 'https://example.com/live.m3u8');
    });

    test('launcher start is not an open request', () {
      expect(
          parseIntentMap({'action': 'android.intent.action.MAIN', 'uris': []}),
          isEmpty);
      expect(parseIntentMap(null), isEmpty);
    });

    test('file uri becomes a path', () {
      final items = parseIntentMap({
        'action': 'android.intent.action.VIEW',
        'uris': ['file:///storage/emulated/0/Movies/a%20b.mkv'],
      });
      expect(items.single.source, '/storage/emulated/0/Movies/a b.mkv');
    });
  });

  group('classification', () {
    test('audio by extension and by mime', () {
      expect(isAudioSource('/music/song.flac'), isTrue);
      expect(isAudioSource('content://x/9', mimeType: 'audio/mpeg'), isTrue);
      expect(isAudioSource('content://x/9', mimeType: 'video/mp4'), isFalse);
      expect(isAudioSource('/v/movie.mkv'), isFalse);
    });

    test('title from url decodes percent-encoding', () {
      expect(titleForSource('https://h/%E6%97%85%E8%A1%8C.mp4'), '旅行.mp4');
    });
  });

  group('association lists stay in sync across platforms', () {
    test('installer registers every extension + capabilities', () {
      final iss = File('installer/wmp.iss').readAsStringSync();
      for (final ext in mediaExtensions) {
        expect(iss, contains('.$ext\\OpenWithProgids'),
            reason: 'installer missing .$ext');
        expect(
            iss,
            contains('FileAssociations"; ValueType: string; '
                'ValueName: ".$ext"'),
            reason: 'installer capabilities missing .$ext');
      }
      expect(iss, contains('RegisteredApplications'));
      // Per-extension ProgIds: Explorer type column shows the
      // container ("MP4 Video"), not one shared "WMP Video".
      for (final ext in mediaExtensions) {
        expect(iss, contains('Classes\\WMP.$ext"'),
            reason: 'installer missing ProgId WMP.$ext');
        expect(iss, contains('ValueData: "WMP.$ext"'),
            reason: 'installer capabilities must map .$ext to WMP.$ext');
      }
      expect(iss, contains('"MP4 Video"'));
      expect(iss, contains('"MKV Video"'));
      expect(iss, contains('"FLAC Audio"'));
      // Legacy shared ProgIds: shim kept, OpenWithProgids cleaned.
      expect(iss, contains('WMP.Video'));
      expect(iss, contains('deletevalue'));
    });

    test('android patch claims view/send for video+audio', () {
      final patch = File('tool/patch_platforms.py').readAsStringSync();
      for (final token in [
        'android.intent.action.VIEW',
        'android.intent.action.SEND',
        'android.intent.action.SEND_MULTIPLE',
        'video/*',
        'audio/*',
        'content',
        'http',
        'https',
      ]) {
        expect(patch, contains(token), reason: 'patch missing $token');
      }
    });

    test('open-with registration is complete (not just ProgIds)', () {
      // Regression 2026-12-23: right-click > Open with > More apps
      // never offered WMP (portable, D:\WMP-...); user had to
      // browse to the exe. Explorer needs FriendlyAppName +
      // Applications\<exe> SupportedTypes/OpenWithList too.
      final entries =
          windowsAssociationEntries(r'D:\WMP\wei_modern_player.exe');
      bool has(String keyPart, String? name, [String? data]) =>
          entries.any((e) =>
              e.key.contains(keyPart) &&
              e.valueName == name &&
              (data == null || e.data == data));
      expect(has(r'Classes\WMP.Video\shell\open', 'FriendlyAppName', 'WMP'),
          isTrue,
          reason: 'legacy ProgId shim keeps existing defaults opening');
      // Per-extension ProgId + container type name.
      expect(has(r'Classes\WMP.mp4', null, 'MP4 Video'), isTrue);
      // Legacy extension -> ProgId mapping for shell type queries.
      expect(has(r'Classes\.mp4', null, 'WMP.mp4'), isTrue);
      expect(has(r'Classes\.mkv', null, 'WMP.mkv'), isTrue);
      expect(has(r'Classes\WMP.mp4', 'FriendlyTypeName', 'MP4 Video'), isTrue);
      expect(has(r'Classes\WMP.mkv', null, 'MKV Video'), isTrue);
      expect(has(r'Classes\WMP.flac', null, 'FLAC Audio'), isTrue);
      for (final ext in mediaExtensions) {
        expect(has('Classes\\WMP.$ext', null), isTrue,
            reason: 'missing ProgId WMP.$ext');
        expect(has(r'Capabilities\FileAssociations', '.$ext', 'WMP.$ext'),
            isTrue,
            reason: 'capabilities .$ext must map to WMP.$ext');
        expect(has('.$ext\\OpenWithProgids', 'WMP.$ext', ''), isTrue,
            reason: 'OpenWithProgids .$ext must offer WMP.$ext');
      }
      // Old shared OpenWithProgids registrations are deleted so
      // Open with does not list WMP twice.
      expect(
          entries.any((e) =>
              e.key.endsWith(r'.mp4\OpenWithProgids') &&
              e.valueName == 'WMP.Video' &&
              e.data == null),
          isTrue);
      expect(has(r'Capabilities', 'ApplicationIcon'), isTrue);
      // Thumbnail handler: without it Explorer/details view shows
      // the WMP app icon instead of a video frame.
      expect(
          has(r'Classes\WMP.mp4\ShellEx\{e357fccd-a995-4576-b01f-234630154e96}',
              null, '{9DBD2C50-62AD-11D0-B806-00C04FD706EC}'),
          isTrue);
      expect(
          has(r'Classes\Applications\wei_modern_player.exe', 'FriendlyAppName',
              'WMP'),
          isTrue);
      expect(
          has(r'Applications\wei_modern_player.exe\shell\open\command', null,
              r'"D:\WMP\wei_modern_player.exe" "%1"'),
          isTrue);
      for (final ext in mediaExtensions) {
        expect(
            has(r'Applications\wei_modern_player.exe\SupportedTypes', '.$ext'),
            isTrue,
            reason: 'SupportedTypes missing .$ext');
        expect(has('.$ext\\OpenWithList\\wei_modern_player.exe', null), isTrue,
            reason: 'OpenWithList missing .$ext');
      }
      final reg = windowsAssociationRegFile(r'D:\WMP\wei_modern_player.exe');
      expect(reg, startsWith('Windows Registry Editor Version 5.00'));
      expect(reg, contains(r'[HKEY_CURRENT_USER\Software\Classes\WMP.mp4]'));
      expect(reg, contains('"WMP.Video"=-'),
          reason: 'old OpenWithProgids value must be deleted');
      expect(reg, contains(r'@="\"D:\\WMP\\wei_modern_player.exe\" \"%1\""'));
      expect(reg, contains('"FriendlyAppName"="WMP"'));
      // Encoding regression 2026-12-23: the .reg was written as
      // UTF-8 without BOM; reg.exe read it as ANSI and Explorer's
      // Details type column showed garbled "WMP ??". Version 5.00
      // .reg files must be UTF-16LE with BOM.
      final regBytes =
          windowsAssociationRegFileBytes(r'D:\WMP\wei_modern_player.exe');
      expect(regBytes.sublist(0, 2), [0xFF, 0xFE]);
      final units = <int>[];
      for (var i = 2; i + 1 < regBytes.length; i += 2) {
        units.add(regBytes[i] | (regBytes[i + 1] << 8));
      }
      expect(String.fromCharCodes(units), reg);
      // v3: type labels are plain English so no encoding path
      // can garble them again (still garbled on preview.9,
      // 2026-12-23, portable build only).
      expect(reg, contains('@="MP4 Video"'));
      expect(reg, contains('@="MKV Video"'));
      expect(reg, contains('@="FLAC Audio"'));
      expect(RegExp(r'[^\x00-\x7F]').hasMatch(reg), isFalse,
          reason: 'registry values must stay ASCII');
      // Existing installs must re-register over garbled values:
      // the stored marker carries the registration version.
      expect(windowsAssociationMarker(r'D:\WMP\wei_modern_player.exe'),
          isNot(r'D:\WMP\wei_modern_player.exe'));
      // Installer script must keep its UTF-8 BOM or older Inno
      // Setup reads the Chinese labels as ANSI.
      final issBytes = File('installer/wmp.iss').readAsBytesSync();
      expect(issBytes.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      final iss = File('installer/wmp.iss').readAsStringSync();
      for (final token in [
        'FriendlyAppName',
        r'Classes\Applications\{#MyAppExeName}',
        'SupportedTypes',
        'OpenWithList',
        'ApplicationIcon',
        'MP4 Video',
        'MKV Video',
        'FLAC Audio',
        'FriendlyTypeName',
        'ShellEx',
        '{9DBD2C50-62AD-11D0-B806-00C04FD706EC}',
      ]) {
        expect(iss, contains(token), reason: 'installer missing $token');
      }
    });

    test('portable upgrade re-registers over garbled labels', () {
      // Simulate the user's portable-only upgrade path: same exe
      // folder, marker left by the version that wrote garbled
      // (v1) or Chinese (v2) labels. Registration must rerun;
      // only the exact current marker may skip. The decision
      // must not depend on portable.txt surviving the update.
      const exe = r'D:\WMP\wei_modern_player.exe';
      expect(shouldRegisterWindowsAssociations('', exe), isTrue);
      expect(shouldRegisterWindowsAssociations(exe, exe), isTrue);
      expect(shouldRegisterWindowsAssociations('$exe|v1', exe), isTrue);
      expect(shouldRegisterWindowsAssociations('$exe|v2', exe), isTrue);
      expect(shouldRegisterWindowsAssociations('$exe|v3', exe), isTrue,
          reason: 'v4 per-extension ProgIds must re-register');
      expect(
          shouldRegisterWindowsAssociations(
              windowsAssociationMarker(r'D:\WMP-old\wei_modern_player.exe'),
              exe),
          isTrue,
          reason: 'moved portable folder must re-register');
      expect(
          shouldRegisterWindowsAssociations(windowsAssociationMarker(exe), exe),
          isFalse);
      // The launch path must start registration before the
      // single-instance forward exits, or opening a video while
      // WMP runs never reaches it.
      final main = File('lib/main.dart').readAsStringSync();
      expect(main.indexOf('autoRegisterWindowsAssociations(settings)'),
          lessThan(main.indexOf('SingleInstance.forwardIfRunning')));
      expect(main, contains('await associationRegistration'));
    });

    test('portable reg commands cover every extension', () {
      final cmds =
          windowsAssociationRegCommands(r'C:\WMP\wei_modern_player.exe');
      final joined = cmds.map((c) => c.join(' ')).join('\n');
      for (final ext in mediaExtensions) {
        expect(joined, contains('.$ext'));
      }
      expect(joined, contains('RegisteredApplications'));
      expect(joined, contains(r'"C:\WMP\wei_modern_player.exe" "%1"'));
    });
  });
  openModeTests();
  singleInstanceTests();
}

void openModeTests() {
  group('audio focus regression (preview.28 playback pause)', () {
    test('Kotlin uses one focus listener and guards re-request', () {
      final patch = File('tool/patch_platforms.py').readAsStringSync();
      // Exactly one listener definition; requestAudioFocus reuses it
      // and returns early while focus is held. A fresh listener per
      // update made Android send AUDIOFOCUS_LOSS to the previous
      // one, pausing playback seconds after it started.
      expect('OnAudioFocusChangeListener {'.allMatches(patch), hasLength(1));
      expect(patch, contains('if (audioFocusHeld) return'));
      expect(patch, contains('foregroundServiceStarted'));
    });
  });

  group('external open = player-only mode', () {
    test('cold start from file manager: player only, back exits', () {
      final mode = resolveOpenMode(
          coldStartExternal: true, forwardedToPlayerOnly: false);
      expect(mode, OpenMode.playerOnly);
      expect(backActionFor(mode), PlayerBackAction.exitToSource);
    });

    test('icon launch: library', () {
      final mode = resolveOpenMode(
          coldStartExternal: false, forwardedToPlayerOnly: false);
      expect(mode, OpenMode.library);
      expect(backActionFor(mode), PlayerBackAction.backToLibrary);
    });

    test('windows external open never forwards to library', () {
      final launch =
          windowsInstanceKindForLaunch(hasExternalItems: true);
      expect(launch, WindowsInstanceKind.playerOnly);
      expect(
          shouldForwardWindowsLaunch(
              launch: launch, running: WindowsInstanceKind.library),
          isFalse,
          reason: 'closing the video must not surface the library');
      expect(
          shouldForwardWindowsLaunch(
              launch: launch, running: WindowsInstanceKind.playerOnly),
          isTrue);
      final icon = windowsInstanceKindForLaunch(hasExternalItems: false);
      expect(icon, WindowsInstanceKind.library);
      expect(
          shouldForwardWindowsLaunch(
              launch: icon, running: WindowsInstanceKind.playerOnly),
          isFalse);
      expect(
          windowsInstanceStateFileName(WindowsInstanceKind.library),
          isNot(windowsInstanceStateFileName(
              WindowsInstanceKind.playerOnly)));
    });

    test('forwarded to player-only session: stays player-only', () {
      final mode = resolveOpenMode(
          coldStartExternal: false, forwardedToPlayerOnly: true);
      expect(mode, OpenMode.playerOnly);
      expect(backActionFor(mode), PlayerBackAction.exitToSource);
    });
  });
}

void singleInstanceTests() {
  group('single-instance forwarding message', () {
    test('round trip preserves items and identity', () {
      const items = [
        OpenItem(source: r'C:\a b\movie.mkv', title: 'movie.mkv'),
        OpenItem(source: 'https://example.com/live.m3u8', title: 'live.m3u8'),
      ];
      final decoded = SingleInstance.decodeMessage(
          SingleInstance.encodeMessage('tok123', items), 'tok123');
      expect(decoded, hasLength(2));
      expect(decoded!.first.source, r'C:\a b\movie.mkv');
    });

    test('wrong token rejected', () {
      final line = SingleInstance.encodeMessage(
          'tok123', const [OpenItem(source: '/x.mp4', title: 'x.mp4')]);
      expect(SingleInstance.decodeMessage(line, 'other'), isNull);
      expect(SingleInstance.decodeMessage('not json', 'tok123'), isNull);
    });

    test('empty forward means bring to front', () {
      final decoded = SingleInstance.decodeMessage(
          SingleInstance.encodeMessage('tok123', const []), 'tok123');
      expect(decoded, isEmpty);
    });
  });
}
