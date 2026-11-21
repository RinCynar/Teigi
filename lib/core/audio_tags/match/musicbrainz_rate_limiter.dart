import 'dart:async';

/// Global rate limiter enforcing MusicBrainz official policy of at most 1 request per second.
class MusicBrainzRateLimiter {
  static final MusicBrainzRateLimiter instance = MusicBrainzRateLimiter();

  final Duration minInterval;
  DateTime? _lastRequestTime;
  Completer<void>? _activeQueueTail;

  MusicBrainzRateLimiter({
    this.minInterval = const Duration(milliseconds: 1000),
  });

  /// The timestamp of the most recent executed request.
  DateTime? get lastRequestTime => _lastRequestTime;

  /// Schedules an action to execute respecting the minimum inter-request interval.
  Future<T> schedule<T>(Future<T> Function() action) async {
    final previousTail = _activeQueueTail;
    final currentCompleter = Completer<void>();
    _activeQueueTail = currentCompleter;

    if (previousTail != null) {
      try {
        await previousTail.future;
      } catch (_) {}
    }

    try {
      if (_lastRequestTime != null) {
        final elapsed = DateTime.now().difference(_lastRequestTime!);
        if (elapsed < minInterval) {
          final waitDuration = minInterval - elapsed;
          await Future.delayed(waitDuration);
        }
      }

      _lastRequestTime = DateTime.now();
      return await action();
    } finally {
      currentCompleter.complete();
      if (_activeQueueTail == currentCompleter) {
        _activeQueueTail = null;
      }
    }
  }

  /// Resets state for clean test isolation.
  void reset() {
    _lastRequestTime = null;
    _activeQueueTail = null;
  }
}
