import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';

/// Tracks continuous playback of the current track and:
/// 1. Writes a [PlaybackHistoryDB] row once played continuously for at least
///    [_thresholdSeconds] (default `15s`) or [_percentThreshold] (`40%`).
/// 2. Accumulates genuine elapsed listening milliseconds (rejecting pauses and
///    seek jumps) into [ListenStatsStore], flushing every `10s`, on pause, on
///    track switch, on completion, and on dispose.
class RecentlyPlayedTracker {
  final PlayerEngine _engine;
  final Track? Function() _getCurrentTrack;

  static const int _flushIntervalMs = 10000;
  static const double _completionPercent = 0.85;

  int _thresholdSeconds;
  double _percentThreshold;
  StreamSubscription<EngineState>? _stateSub;
  StreamSubscription<Duration>? _positionSub;

  // Tracking state
  String? _trackingMediaId;
  Track? _trackingTrack;
  int? _startPositionMs;
  bool _recordedForCurrent = false;
  bool _completedForCurrent = false;
  int? _lastPositionMs;
  int? _lastPositionTimestampMs;

  // Real listened-time accumulation
  int _sessionElapsedMs = 0;
  int _pendingDeltaMs = 0;
  bool _pendingCompleted = false;

  RecentlyPlayedTracker(
    this._engine,
    this._getCurrentTrack, {
    int thresholdSeconds = 15,
    double percentThreshold = 0.4,
  })  : _thresholdSeconds = thresholdSeconds,
        _percentThreshold = percentThreshold {
    _stateSub = _engine.stateStream.listen(_onEngineState);
    _positionSub = _engine.positionStream.listen(_onPosition);
  }

  void _onEngineState(EngineState state) {
    final isPlaying = _engine.playing;
    final track = _getCurrentTrack();
    final mediaId = track?.id;

    if (isPlaying && state == EngineState.ready) {
      if (track == null) return;
      if (_trackingMediaId != mediaId) {
        _flushPending();
        _trackingMediaId = mediaId;
        _trackingTrack = track;
        _recordedForCurrent = false;
        _completedForCurrent = false;
        _sessionElapsedMs = 0;
        _startPositionMs = _engine.position.inMilliseconds;
        _lastPositionMs = _startPositionMs;
        _lastPositionTimestampMs = DateTime.now().millisecondsSinceEpoch;
      }
      _publishActiveSession(playing: true);
    } else if (state == EngineState.completed) {
      if (_trackingTrack != null && !_completedForCurrent) {
        _completedForCurrent = true;
        _pendingCompleted = true;
      }
      _flushPending();
      _resetTracking();
    } else if (state == EngineState.idle || state == EngineState.error) {
      _flushPending();
      _resetTracking();
    } else {
      // Paused or buffering: flush buffered listen time right away.
      _flushPending();
      _publishActiveSession(playing: false);
    }
  }

  void _resetTracking() {
    _trackingMediaId = null;
    _trackingTrack = null;
    _startPositionMs = null;
    _lastPositionMs = null;
    _lastPositionTimestampMs = null;
    _sessionElapsedMs = 0;
    ListenStatsStore.activeSession.value = ActiveSessionProgress.idle;
  }

  void _publishActiveSession({required bool playing}) {
    final track = _trackingTrack;
    if (track == null) {
      ListenStatsStore.activeSession.value = ActiveSessionProgress.idle;
      return;
    }
    ListenStatsStore.activeSession.value = ActiveSessionProgress(
      trackId: track.id,
      title: track.title,
      elapsedMs: _sessionElapsedMs,
      playing: playing,
    );
  }

  void _flushPending() {
    final track = _trackingTrack;
    final delta = _pendingDeltaMs;
    final completed = _pendingCompleted;
    _pendingDeltaMs = 0;
    _pendingCompleted = false;
    if (track == null || (delta <= 0 && !completed)) return;
    unawaited(ListenStatsStore.recordDelta(
      track: track,
      deltaMs: delta,
      completed: completed,
    ));
  }

  Future<void> _onPosition(Duration position) async {
    if (_trackingMediaId == null) return;

    final track = _getCurrentTrack();
    if (track == null || track.id != _trackingMediaId) {
      _flushPending();
      _resetTracking();
      return;
    }

    final currMs = position.inMilliseconds;
    final nowTs = DateTime.now().millisecondsSinceEpoch;
    final startMs = _startPositionMs ?? currMs;

    if (currMs < startMs) {
      _startPositionMs = currMs;
      _lastPositionMs = currMs;
      _lastPositionTimestampMs = nowTs;
      return;
    }

    if (_lastPositionMs != null && _lastPositionTimestampMs != null) {
      final posDelta = currMs - _lastPositionMs!;
      final timeDelta = nowTs - _lastPositionTimestampMs!;
      if (posDelta > timeDelta + 1000) {
        _startPositionMs = currMs;
        _lastPositionMs = currMs;
        _lastPositionTimestampMs = nowTs;
        return;
      }

      if (_engine.playing) {
        final delta = computeListenDeltaMs(
          prevPosMs: _lastPositionMs!,
          currPosMs: currMs,
          prevWallMs: _lastPositionTimestampMs!,
          currWallMs: nowTs,
        );
        if (delta > 0) {
          _sessionElapsedMs += delta;
          _pendingDeltaMs += delta;
          _publishActiveSession(playing: true);
        }
      }
    }
    _lastPositionMs = currMs;
    _lastPositionTimestampMs = nowTs;

    final durationMs = track.durationMs?.toInt();
    if (!_completedForCurrent &&
        durationMs != null &&
        durationMs > 0 &&
        currMs >= (durationMs * _completionPercent)) {
      _completedForCurrent = true;
      _pendingCompleted = true;
    }

    if (_pendingDeltaMs >= _flushIntervalMs || _pendingCompleted) {
      _flushPending();
    }

    if (_recordedForCurrent) return;

    final elapsedMs = currMs - startMs;
    final bool reachedTimeThreshold = elapsedMs >= _thresholdSeconds * 1000;
    final bool reachedPercentThreshold =
        durationMs != null ? currMs >= (durationMs * _percentThreshold) : false;

    if (reachedTimeThreshold || reachedPercentThreshold) {
      _recordedForCurrent = true;
      try {
        final trackDao = TrackDAO(DBProvider.db);
        final historyDao = HistoryDAO(DBProvider.db, trackDao);
        await historyDao.recordPlay(track);
        ListeningDna.revision.value++;
        log('Tracked play for ${track.id}', name: 'RecentlyPlayedTracker');
      } catch (e) {
        log('Failed to record play: $e', name: 'RecentlyPlayedTracker');
      }
    }
  }

  void setThresholdSeconds(int seconds) {
    if (seconds <= 0) return;
    _thresholdSeconds = seconds;
  }

  void setPercentThreshold(double percent) {
    if (percent <= 0 || percent > 1) return;
    _percentThreshold = percent;
  }

  Future<void> dispose() async {
    _flushPending();
    _resetTracking();
    await _stateSub?.cancel();
    await _positionSub?.cancel();
  }
}
