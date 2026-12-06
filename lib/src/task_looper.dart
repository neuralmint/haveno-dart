import 'dart:async';

/// Runs an async task in a fixed period loop.
///
/// Port of `TaskLooper` from haveno-ts. The loop awaits [fn] on every
/// iteration, then waits for the remaining part of the period. When
/// [targetFixedPeriod] is true the execution time of [fn] is subtracted from
/// the wait so iterations start at a fixed rate.
class TaskLooper {
  TaskLooper(this._fn);

  final Future<void> Function() _fn;
  Timer? _timer;
  Completer<void>? _waitCompleter;
  bool _isStarted = false;
  bool _isLooping = false;

  /// Whether the loop is currently started.
  bool get isStarted => _isStarted;

  /// Whether the loop body is currently executing.
  bool get isLooping => _isLooping;

  /// Starts the loop, invoking [fn] every [periodInMs] milliseconds.
  ///
  /// Throws [ArgumentError] if [periodInMs] is not positive. Calling [start]
  /// twice is a no-op.
  void start(int periodInMs, {bool targetFixedPeriod = false}) {
    if (periodInMs <= 0) {
      throw ArgumentError.value(
        periodInMs,
        'periodInMs',
        'Looper period must be greater than 0 ms',
      );
    }
    if (_isStarted) return;
    _isStarted = true;
    unawaited(_runLoop(periodInMs, targetFixedPeriod));
  }

  /// Stops the loop.
  ///
  /// Throws [StateError] if the loop was never started.
  void stop() {
    if (!_isStarted) {
      throw StateError("Cannot stop TaskLooper because it's not started");
    }
    _isStarted = false;
    _timer?.cancel();
    _timer = null;
    final completer = _waitCompleter;
    _waitCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  Future<void> _runLoop(int periodInMs, bool targetFixedPeriod) async {
    _isLooping = true;
    while (_isStarted) {
      final stopwatch = Stopwatch()..start();
      await _fn();
      if (!_isStarted) break;
      final elapsedMs = targetFixedPeriod ? stopwatch.elapsedMilliseconds : 0;
      final remainingMs = periodInMs - elapsedMs;
      await _wait(remainingMs > 0 ? remainingMs : 0);
    }
    _isLooping = false;
  }

  Future<void> _wait(int durationMs) {
    final completer = Completer<void>();
    _waitCompleter = completer;
    _timer = Timer(Duration(milliseconds: durationMs), () {
      _waitCompleter = null;
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }
}
