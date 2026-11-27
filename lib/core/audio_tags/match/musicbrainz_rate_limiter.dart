import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:path/path.dart' as p;

/// Distributed rate limiter enforcing MusicBrainz official policy of at most 1 request per second.
///
/// Coordinates requests across concurrent callers within an isolate, across background worker isolates,
/// and across multiple application instances/windows using a local filesystem lease lock.
class MusicBrainzRateLimiter {
  static final MusicBrainzRateLimiter instance = MusicBrainzRateLimiter();

  final Duration minInterval;
  final File lockFile;
  Completer<void>? _activeQueueTail;

  /// Safety margin added to the persisted expected execution time to absorb
  /// event-loop scheduling latency that occurs after the delay is computed but
  /// before the action actually runs, keeping the inter-isolate spacing at
  /// least [minInterval] despite that latency variance.
  static const int _executionLatencyMargin = 200;

  MusicBrainzRateLimiter({
    this.minInterval = const Duration(milliseconds: 1050),
    File? customLockFile,
  }) : lockFile =
           customLockFile ??
           File(
             p.join(
               Directory.systemTemp.path,
               'teigi_musicbrainz_throttle.lock',
             ),
           );

  /// Throttles execution of [action] respecting the 1 req/sec policy across all isolates.
  Future<T> throttle<T>(Future<T> Function() action) async {
    // 1. In-isolate asynchronous queue to prevent internal lock contention
    final previousTail = _activeQueueTail;
    final currentCompleter = Completer<void>();
    _activeQueueTail = currentCompleter;

    if (previousTail != null) {
      try {
        await previousTail.future;
      } catch (_) {}
    }

    try {
      // 2. Inter-isolate and inter-process atomic lease via file lock
      final delay = _acquireSlotAndComputeDelay();
      if (delay > Duration.zero) {
        await Future.delayed(delay);
      }

      return await action();
    } finally {
      currentCompleter.complete();
      if (_activeQueueTail == currentCompleter) {
        _activeQueueTail = null;
      }
    }
  }

  /// Synchronously claims a timeline slot via exclusive file lock and returns the delay to wait.
  Duration _acquireSlotAndComputeDelay() {
    try {
      if (!lockFile.existsSync()) {
        lockFile.createSync(recursive: true);
      }

      final raf = lockFile.openSync(mode: FileMode.append);
      int scheduledTime;
      int now;
      try {
        raf.lockSync(FileLock.blockingExclusive);
        final len = raf.lengthSync();
        int lastScheduled = 0;
        if (len > 0) {
          raf.setPositionSync(0);
          final bytes = raf.readSync(len);
          final str = String.fromCharCodes(bytes).trim();
          lastScheduled = int.tryParse(str) ?? 0;
        }

        // Capture the baseline once while the slot is claimed, so the returned
        // delay is computed from the same reference used to reserve the slot.
        now = DateTime.now().millisecondsSinceEpoch;
        scheduledTime = math.max(
          now,
          lastScheduled + minInterval.inMilliseconds,
        );

        // The action executes after the lock is released and the caller waits
        // [delay], so it runs at roughly persistTime + delay. Persist that
        // expected execution time plus a safety margin, not just the claim
        // time, so the next isolate spaces its action minInterval after the
        // previous action's expected execution. The margin absorbs the
        // event-loop scheduling latency that occurs between the delay being
        // computed and the action actually running, keeping that latency out
        // of the inter-isolate gap so spacing stays at least minInterval.
        final persistTime = DateTime.now().millisecondsSinceEpoch;
        final executionTime = persistTime + (scheduledTime - now) + _executionLatencyMargin;

        raf.truncateSync(0);
        raf.setPositionSync(0);
        raf.writeStringSync(executionTime.toString());
        raf.flushSync();
      } finally {
        raf.unlockSync();
        raf.closeSync();
      }

      if (scheduledTime > now) {
        return Duration(milliseconds: scheduledTime - now);
      }
      return Duration.zero;
    } catch (error) {
      throw StateError('Unable to acquire MusicBrainz request slot: $error');
    }
  }

  /// Resets state for clean test isolation.
  void reset() {
    _activeQueueTail = null;
    try {
      if (lockFile.existsSync()) {
        lockFile.deleteSync();
      }
    } catch (_) {}
  }
}
