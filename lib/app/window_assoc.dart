/// Windows shell integration: foreground activation and file
/// association registration. Depends only on crash log, open
/// request helpers and settings.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:window_manager/window_manager.dart';

import '../crash_log.dart';
import '../open_request.dart';
import '../settings_store.dart';

const _windowChannel = MethodChannel('wmp/window');

/// DXGI adapter names + dedicated memory from the Windows runner
/// (diagnostics only; the actual render adapter is not exposed).
Future<List<String>> gpuAdapters() async =>
    await _windowChannel.invokeListMethod<String>('gpuAdapters') ?? const [];

/// Native foreground activation (AttachThreadInput +
/// SetForegroundWindow + BringWindowToTop in the runner).
/// windowManager.focus() alone is refused by the Windows
/// foreground lock when another app (Explorer) is foreground.
/// Falls back to focus() if the channel is unavailable.
Future<void> bringWmpWindowToFront() async {
  try {
    await _windowChannel.invokeMethod<void>('bringToFront');
  } catch (e, st) {
    CrashLog.recordCaught('main.dart:180', e, st);
    try {
      await windowManager.focus();
    } catch (e, st) {
      CrashLog.recordCaught('main.dart:183', e, st);
    }
  }
}

/// Writes the full Windows association registry set (ProgIds,
/// Capabilities, Applications folder) for this exe via one
/// reg.exe import into HKCU. Returns true only after reading the
/// ProgId label back and seeing the expected value — a silent
/// failure here left garbled type names in Explorer for days
/// (2026-12-23), so failures go to the crash log.
Future<bool> registerWindowsAssociations() async {
  try {
    final regFile = File('${Directory.systemTemp.path}\\wmp-associations.reg');
    // UTF-16LE with BOM: a UTF-8 .reg makes reg.exe garble any
    // non-ASCII value (Explorer Details showed mojibake).
    await regFile.writeAsBytes(
        windowsAssociationRegFileBytes(Platform.resolvedExecutable));
    final result = await Process.run('reg.exe', ['import', regFile.path]);
    if (result.exitCode != 0) {
      CrashLog.record('assoc-register',
          'reg import exit ${result.exitCode}: ${result.stderr}');
      return false;
    }
    final check = await Process.run('reg.exe', [
      'query',
      r'HKCU\Software\Classes\WMP.Video',
      '/ve',
    ]);
    if (check.exitCode != 0 || !'${check.stdout}'.contains('WMP Video')) {
      CrashLog.record('assoc-register',
          'readback mismatch exit ${check.exitCode}: ${check.stdout} ${check.stderr}');
      return false;
    }
    // Ask Explorer to refresh association icons/lists.
    unawaited(Process.run('ie4uinit.exe', ['-show']).catchError((e, st) {
      CrashLog.recordCaught('main.dart:219', e, st);
      return ProcessResult(0, 0, '', '');
    }));
    return true;
  } catch (e) {
    CrashLog.record('assoc-register', e);
    return false;
  }
}

/// Register associations once per exe location + registration
/// version. No portable.txt gate: the user runs the portable
/// build only, preview.9 still showed the garbled type label,
/// and a lost marker file or a forwarded launch must not strand
/// stale HKCU values. HKCU needs no admin.
Future<void> autoRegisterWindowsAssociations(SettingsStore settings) async {
  final exe = Platform.resolvedExecutable;
  if (!shouldRegisterWindowsAssociations(
      settings.stringOf('assocRegisteredExe', ''), exe)) {
    return;
  }
  if (await registerWindowsAssociations()) {
    settings.setString('assocRegisteredExe', windowsAssociationMarker(exe));
  }
}
