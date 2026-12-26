import 'dart:async';

/// Count consecutive samples with no position change, rather than wall time.
/// A suspended isolate cannot accumulate missed samples while asleep.
class PlaybackWatchdog {
  PlaybackWatchdog(this.onStall);
  final void Function() onStall;
  Timer? _timer;
  Duration? _previous;
  int _unchanged = 0;

  void start(Duration? Function() sample) {
    stop();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      final position = sample();
      if (position == null || position != _previous) {
        _unchanged = 0;
        _previous = position;
        return;
      }
      if (++_unchanged >= 9) {
        stop();
        onStall();
      }
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _previous = null;
    _unchanged = 0;
  }
}
