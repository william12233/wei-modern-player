/// One-time cleanup of files left behind by removed features.
///
/// The duplicate-video check (removed in 0.2.0) kept its scan
/// history in the app support directory. Delete exactly that
/// cache and its temp file on startup — never user videos and
/// never earlier crop-export output folders.
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'crash_log.dart';

const legacyFingerprintFileNames = [
  'wmp_fingerprints_v1.json',
  'wmp_fingerprints_v1.json.tmp',
];

/// Delete the legacy fingerprint cache inside [supportDir].
/// Missing files are fine; failures are logged, never thrown,
/// so cleanup can never block or break startup.
Future<void> deleteLegacyFingerprintCacheIn(Directory supportDir) async {
  for (final name in legacyFingerprintFileNames) {
    try {
      final file = File('${supportDir.path}/$name');
      if (await file.exists()) await file.delete();
    } catch (e, st) {
      CrashLog.recordCaught('legacy-cleanup:$name', e, st);
    }
  }
}

Future<void> deleteLegacyFingerprintCache() async {
  try {
    await deleteLegacyFingerprintCacheIn(
        await getApplicationSupportDirectory());
  } catch (e, st) {
    CrashLog.recordCaught('legacy-cleanup', e, st);
  }
}
