import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wei_modern_player/legacy_cleanup.dart';

void main() {
  test('deletes only the legacy fingerprint cache and its temp file', () async {
    final dir = await Directory.systemTemp.createTemp('wmp-legacy-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = File('${dir.path}/wmp_fingerprints_v1.json');
    final tmp = File('${dir.path}/wmp_fingerprints_v1.json.tmp');
    final backup = File('${dir.path}/wmp_fingerprints_v1.json.bak');
    final video = File('${dir.path}/movie.mp4');
    final cropOut = File('${dir.path}/裁切結果/movie_直立.mp4');
    await cache.writeAsString('{}');
    await tmp.writeAsString('{}');
    await backup.writeAsString('{}');
    await video.writeAsString('video');
    await cropOut.parent.create();
    await cropOut.writeAsString('video');

    await deleteLegacyFingerprintCacheIn(dir);

    expect(await cache.exists(), isFalse);
    expect(await tmp.exists(), isFalse);
    // Nothing else is touched: not other app files, not user
    // videos, not earlier crop-export output.
    expect(await backup.exists(), isTrue);
    expect(await video.exists(), isTrue);
    expect(await cropOut.exists(), isTrue);

    // Idempotent: a second startup with nothing to delete is fine.
    await deleteLegacyFingerprintCacheIn(dir);
  });
}
