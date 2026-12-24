part of 'duplicate_page.dart';

extension _DuplicateVerify on _DuplicateCheckPageState {
  /// Verify a candidate pair by extracting the longer video at the
  /// shorter video's exact content times. The sample grids of two
  /// cuts can be offset by half a sample interval, so a real
  /// long-contains-short pair with fast-changing scenes may only
  /// match a few grid frames; aligned extraction settles it.
  /// Returns the verified match, or null when aligned frames
  /// conclusively do not match. Inconclusive extraction (too few
  /// frames read) returns the original suspected evidence.
  Future<DuplicateMatch?> _verifyCandidate(
      DuplicateMatch evidence, int generation) async {
    final shorter = evidence.shorter;
    final longer = evidence.longer;
    final usable = shorter.usable;
    if (usable.length < 5) return evidence;
    if (mounted && generation == _generation) {
      _update(() => _currentName = trf('驗證疑似重複：{0}', [shorter.name]));
    }
    final scanner = FingerprintScanner();
    bool cancelled() => _cancelRequested || generation != _generation;

    List<FrameSample> pick(int count) {
      if (usable.length <= count) return usable;
      return [
        for (var i = 0; i < count; i++)
          usable[(i * usable.length / count).floor()],
      ];
    }

    // Refine the offset around the grid estimate with a few anchors.
    final anchors = pick(3);
    final offsets = [
      for (final delta in [-2.0, -1.0, 0.0, 1.0, 2.0])
        evidence.offsetSec + delta,
    ];
    final anchorTimes = [
      for (final offset in offsets)
        for (final anchor in anchors) offset + evidence.scale * anchor.t,
    ];
    final anchorFrames = await scanner.extractAtTimes(longer.path, anchorTimes,
        isCancelled: cancelled);
    if (cancelled()) return evidence;
    var bestOffset = evidence.offsetSec;
    var bestAnchorScore = -1;
    var bestAnchorMean = 128.0;
    for (var i = 0; i < offsets.length; i++) {
      final score = scoreAlignedSamples(anchors,
          anchorFrames.sublist(i * anchors.length, (i + 1) * anchors.length));
      if (score.matched > bestAnchorScore ||
          (score.matched == bestAnchorScore &&
              score.meanDistance < bestAnchorMean)) {
        bestAnchorScore = score.matched;
        bestAnchorMean = score.meanDistance;
        bestOffset = offsets[i];
      }
    }

    final verifySamples = pick(16);
    final verifyTimes = [
      for (final sample in verifySamples)
        bestOffset + evidence.scale * sample.t,
    ];
    final verifyFrames = await scanner.extractAtTimes(longer.path, verifyTimes,
        isCancelled: cancelled);
    if (cancelled()) return evidence;
    final score = scoreAlignedSamples(verifySamples, verifyFrames);
    if (score.attempted < 5) return evidence;
    if (score.matched < 5 || score.coverage < 0.6) return null;
    final durationDiff = longer.durationSec - shorter.durationSec;
    final sameLength =
        durationDiff <= (shorter.durationSec * 0.015).clamp(2, double.infinity);
    return DuplicateMatch(
      shorter: shorter,
      longer: longer,
      kind: evidence.scale != 1
          ? DuplicateKind.speedVariant
          : sameLength
              ? DuplicateKind.sameContent
              : DuplicateKind.contained,
      coverage: score.coverage,
      matched: score.matched,
      usable: score.attempted,
      span: evidence.span,
      offsetSec: bestOffset,
      scale: evidence.scale,
      meanDistance: score.meanDistance,
    );
  }

  /// Candidate pairs inside the folder that grid matching alone did
  /// not confirm, verified with aligned extraction.
  Future<List<DuplicateMatch>> _verifyCurrentCandidates(
      List<VideoFingerprint> records, int generation) async {
    final verified = <DuplicateMatch>[];
    var attempts = 0;
    for (var i = 0; i < records.length && attempts < 40; i++) {
      for (var j = i + 1; j < records.length && attempts < 40; j++) {
        if (_cancelRequested || generation != _generation) return verified;
        if (_history.ignoredPairs
            .contains(duplicatePairKey(records[i], records[j]))) {
          continue;
        }
        if (matchFingerprints(records[i], records[j]) != null) continue;
        final candidate = duplicateCandidate(records[i], records[j]);
        if (candidate == null) continue;
        attempts++;
        final result = await _verifyCandidate(candidate, generation);
        if (result != null && result.confirmed) verified.add(result);
      }
    }
    return verified;
  }

  /// History candidates whose earlier file still exists get the
  /// same aligned verification; conclusively-not-duplicate pairs
  /// are dropped. A gone file cannot be verified, so its suspected
  /// warning stays, labelled as suspected.
  Future<List<HistoryDuplicate>> _verifyHistoryCandidates(
      List<HistoryDuplicate> items, int generation) async {
    final out = <HistoryDuplicate>[];
    for (final item in items) {
      if (_cancelRequested || generation != _generation) {
        out.add(item);
        continue;
      }
      if (item.match.confirmed || !item.historyExists) {
        out.add(item);
        continue;
      }
      final result = await _verifyCandidate(item.match, generation);
      if (result == null) continue;
      out.add(HistoryDuplicate(
        current: item.current,
        history: item.history,
        match: result,
        historyExists: item.historyExists,
      ));
    }
    return out;
  }

  List<HistoryDuplicate> _findHistoryMatches(
    List<VideoFingerprint> current,
    List<VideoFingerprint> snapshot, {
    required Set<String> scannedPaths,
  }) {
    final out = <HistoryDuplicate>[];
    for (final record in current) {
      final candidates = <HistoryDuplicate>[];
      for (final old in snapshot) {
        if (old.path == record.path) continue;
        if (scannedPaths.contains(old.path)) continue;
        if (_deletedThisSession.contains(old.path)) continue;
        if (isMovedCopy(record, old)) continue;
        // Only warn when this file is new relative to the old
        // record; the deliberately kept copy must not warn against
        // the deleted copy on every later scan.
        if (record.effectiveFirstSeenMs <= old.lastSeenMs + 1000) {
          continue;
        }
        if (_history.ignoredPairs.contains(duplicatePairKey(record, old))) {
          continue;
        }
        // Confirmed grid matches, plus weaker candidates: verified
        // later when the old file still exists, otherwise reported
        // as suspected (the shorter filename still gets flagged).
        final match =
            matchFingerprints(record, old) ?? duplicateCandidate(record, old);
        if (match == null) continue;
        candidates.add(HistoryDuplicate(
          current: record,
          history: old,
          match: match,
          historyExists: File(old.path).existsSync(),
        ));
      }
      candidates.sort((a, b) => b.match.coverage.compareTo(a.match.coverage));
      out.addAll(candidates.take(3));
    }
    out.sort((a, b) => b.match.coverage.compareTo(a.match.coverage));
    return out;
  }
}
