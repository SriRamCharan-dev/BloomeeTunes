import 'dart:convert';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:flutter/foundation.dart';

/// Live ticking progress for the currently playing track session (in memory,
/// updated smoothly without hitting storage on every position tick).
@immutable
class ActiveSessionProgress {
  final String trackId;
  final String title;
  final int elapsedMs;
  final bool playing;

  const ActiveSessionProgress({
    this.trackId = '',
    this.title = '',
    this.elapsedMs = 0,
    this.playing = false,
  });

  static const idle = ActiveSessionProgress();
}

/// Computes the legitimate elapsed playback delta (ms) between two position
/// observations, returning `0` for pauses, backward seeks, and forward seek
/// jumps (`posDelta > wallDelta + 1000`).
int computeListenDeltaMs({
  required int prevPosMs,
  required int currPosMs,
  required int prevWallMs,
  required int currWallMs,
}) {
  final posDelta = currPosMs - prevPosMs;
  final wallDelta = currWallMs - prevWallMs;
  if (posDelta <= 0 || wallDelta < 0) return 0;
  if (posDelta > wallDelta + 1000) return 0;
  return posDelta.clamp(0, 2000);
}

/// Daily rollup bucket keyed by local `yyyy-MM-dd`.
@immutable
class ListenDayBucket {
  final int listenedMs;
  final int completedPlays;
  final Map<String, int> trackMs;
  final Map<String, int> artistMs;

  const ListenDayBucket({
    this.listenedMs = 0,
    this.completedPlays = 0,
    this.trackMs = const {},
    this.artistMs = const {},
  });

  Map<String, Object?> toJson() => {
        'ms': listenedMs,
        if (completedPlays > 0) 'c': completedPlays,
        if (trackMs.isNotEmpty) 't': trackMs,
        if (artistMs.isNotEmpty) 'a': artistMs,
      };

  static ListenDayBucket fromJson(Object? raw) {
    if (raw is! Map) return const ListenDayBucket();
    Map<String, int> readIntMap(Object? obj) {
      if (obj is! Map) return const {};
      final out = <String, int>{};
      for (final entry in obj.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k is String && v is int && v > 0) {
          out[k] = v;
        }
      }
      return out;
    }

    return ListenDayBucket(
      listenedMs: raw['ms'] is int ? (raw['ms'] as int).clamp(0, 1 << 50) : 0,
      completedPlays:
          raw['c'] is int ? (raw['c'] as int).clamp(0, 1 << 30) : 0,
      trackMs: readIntMap(raw['t']),
      artistMs: readIntMap(raw['a']),
    );
  }
}

/// Immutable snapshot queried by [ListeningDna.compute] for accurate tracked
/// listening time and completion stats.
@immutable
class ListenStatsSnapshot {
  final int? trackedSinceMs;
  final Map<String, ListenDayBucket> days;
  final int allTimeMs;
  final int allTimeCompleted;
  final Map<String, int> allTimeTrackMs;
  final Map<String, int> allTimeArtistMs;

  const ListenStatsSnapshot({
    this.trackedSinceMs,
    this.days = const {},
    this.allTimeMs = 0,
    this.allTimeCompleted = 0,
    this.allTimeTrackMs = const {},
    this.allTimeArtistMs = const {},
  });

  static const empty = ListenStatsSnapshot();

  DateTime? get trackedSince => trackedSinceMs == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(trackedSinceMs!).toLocal();

  int totalListenedMsSince(DateTime? cutoff) {
    if (cutoff == null) return allTimeMs;
    final cutKey = ListenStatsStore.dayKey(cutoff);
    var sum = 0;
    for (final entry in days.entries) {
      if (entry.key.compareTo(cutKey) >= 0) {
        sum += entry.value.listenedMs;
      }
    }
    return sum;
  }

  int completedPlaysSince(DateTime? cutoff) {
    if (cutoff == null) return allTimeCompleted;
    final cutKey = ListenStatsStore.dayKey(cutoff);
    var sum = 0;
    for (final entry in days.entries) {
      if (entry.key.compareTo(cutKey) >= 0) {
        sum += entry.value.completedPlays;
      }
    }
    return sum;
  }

  int dayListenedMs(DateTime localDay) =>
      days[ListenStatsStore.dayKey(localDay)]?.listenedMs ?? 0;

  int trackMsSince(String trackKey, DateTime? cutoff) {
    if (cutoff == null) return allTimeTrackMs[trackKey] ?? 0;
    final cutKey = ListenStatsStore.dayKey(cutoff);
    var sum = 0;
    for (final entry in days.entries) {
      if (entry.key.compareTo(cutKey) >= 0) {
        sum += entry.value.trackMs[trackKey] ?? 0;
      }
    }
    return sum;
  }

  int artistMsSince(String artistKey, DateTime? cutoff) {
    if (cutoff == null) return allTimeArtistMs[artistKey] ?? 0;
    final cutKey = ListenStatsStore.dayKey(cutoff);
    var sum = 0;
    for (final entry in days.entries) {
      if (entry.key.compareTo(cutKey) >= 0) {
        sum += entry.value.artistMs[artistKey] ?? 0;
      }
    }
    return sum;
  }
}

/// Zero-Isar-migration JSON rollup store tracking genuine elapsed listening
/// duration and completed plays inside `SettingsDAO` (`dna.listenStats.v1`).
///
/// Survives `historyClearTime` purges automatically and stays compact via
/// bounded daily retention (`400` days) and top-K map pruning.
class ListenStatsStore {
  ListenStatsStore._();

  static const String prefKey = 'dna.listenStats.v1';
  static const int maxDays = 400;
  static const int _maxDayTracks = 60;
  static const int _maxDayArtists = 40;
  static const int _maxAllTimeTracks = 200;
  static const int _maxAllTimeArtists = 150;

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static final ValueNotifier<ActiveSessionProgress> activeSession =
      ValueNotifier<ActiveSessionProgress>(ActiveSessionProgress.idle);

  static bool _loaded = false;
  static int? _trackedSinceMs;
  static final Map<String, ListenDayBucket> _days = {};
  static int _allTimeMs = 0;
  static int _allTimeCompleted = 0;
  static final Map<String, int> _allTimeTrackMs = {};
  static final Map<String, int> _allTimeArtistMs = {};

  static Future<String?> Function(String key) _readPref =
      (key) => SettingsDAO(DBProvider.db).getSettingStr(key);
  static Future<void> Function(String key, String value) _writePref =
      (key, value) => SettingsDAO(DBProvider.db).putSettingStr(key, value);

  static String dayKey(DateTime time) {
    final local = time.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Canonical track key shared with [ListeningDna].
  static String trackKeyOf(Track track) {
    final artist = track.artists.isEmpty
        ? ''
        : track.artists.first.name.trim().toLowerCase();
    final title = track.title.trim().toLowerCase();
    return artist.isEmpty ? track.id : '$artist|$title';
  }

  /// Canonical artist keys (all credited artists, deduplicated).
  static Set<String> artistKeysOf(Track track) {
    final out = <String>{};
    for (final a in track.artists) {
      final norm = a.name.trim().toLowerCase();
      if (norm.isNotEmpty) out.add(norm);
    }
    if (out.isEmpty) out.add('track:${track.id}');
    return out;
  }

  @visibleForTesting
  static void configureForTest({
    Future<String?> Function(String key)? readPref,
    Future<void> Function(String key, String value)? writePref,
  }) {
    _loaded = false;
    _trackedSinceMs = null;
    _days.clear();
    _allTimeMs = 0;
    _allTimeCompleted = 0;
    _allTimeTrackMs.clear();
    _allTimeArtistMs.clear();
    revision.value = 0;
    activeSession.value = ActiveSessionProgress.idle;
    _readPref =
        readPref ?? (key) => SettingsDAO(DBProvider.db).getSettingStr(key);
    _writePref = writePref ??
        (key, value) => SettingsDAO(DBProvider.db).putSettingStr(key, value);
  }

  static Future<ListenStatsSnapshot> load() async {
    if (!_loaded) {
      _loaded = true;
      try {
        final raw = await _readPref(prefKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            _trackedSinceMs = decoded['since'] is int
                ? decoded['since'] as int
                : null;
            _allTimeMs = decoded['allMs'] is int ? decoded['allMs'] as int : 0;
            _allTimeCompleted =
                decoded['allC'] is int ? decoded['allC'] as int : 0;
            if (decoded['allT'] is Map) {
              for (final e in (decoded['allT'] as Map).entries) {
                if (e.key is String && e.value is int && (e.value as int) > 0) {
                  _allTimeTrackMs[e.key as String] = e.value as int;
                }
              }
            }
            if (decoded['allA'] is Map) {
              for (final e in (decoded['allA'] as Map).entries) {
                if (e.key is String && e.value is int && (e.value as int) > 0) {
                  _allTimeArtistMs[e.key as String] = e.value as int;
                }
              }
            }
            if (decoded['days'] is Map) {
              for (final e in (decoded['days'] as Map).entries) {
                if (e.key is String) {
                  _days[e.key as String] = ListenDayBucket.fromJson(e.value);
                }
              }
            }
          }
        }
      } catch (_) {
        // Corrupt rollup degrades cleanly to an empty snapshot.
      }
    }
    return snapshot();
  }

  static ListenStatsSnapshot snapshot() => ListenStatsSnapshot(
        trackedSinceMs: _trackedSinceMs,
        days: {
          for (final e in _days.entries)
            e.key: ListenDayBucket(
              listenedMs: e.value.listenedMs,
              completedPlays: e.value.completedPlays,
              trackMs: Map.unmodifiable(e.value.trackMs),
              artistMs: Map.unmodifiable(e.value.artistMs),
            ),
        },
        allTimeMs: _allTimeMs,
        allTimeCompleted: _allTimeCompleted,
        allTimeTrackMs: Map.unmodifiable(_allTimeTrackMs),
        allTimeArtistMs: Map.unmodifiable(_allTimeArtistMs),
      );

  static Map<String, int> _pruneTop(Map<String, int> source, int limit) {
    if (source.length <= limit) return source;
    final sorted = source.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {
      for (final e in sorted.take(limit)) e.key: e.value,
    };
  }

  static Future<void> recordDelta({
    required Track track,
    required int deltaMs,
    bool completed = false,
    DateTime? at,
  }) async {
    if (deltaMs <= 0 && !completed) return;
    if (!_loaded) await load();

    final now = (at ?? DateTime.now()).toLocal();
    final key = dayKey(now);
    final tKey = trackKeyOf(track);
    final aKeys = artistKeysOf(track);

    if (deltaMs > 0 && _trackedSinceMs == null) {
      _trackedSinceMs = now.millisecondsSinceEpoch;
    }

    final existing = _days[key] ?? const ListenDayBucket();
    final nextDayTracks = Map<String, int>.from(existing.trackMs);
    final nextDayArtists = Map<String, int>.from(existing.artistMs);

    if (deltaMs > 0) {
      _allTimeMs += deltaMs;
      nextDayTracks[tKey] = (nextDayTracks[tKey] ?? 0) + deltaMs;
      _allTimeTrackMs[tKey] = (_allTimeTrackMs[tKey] ?? 0) + deltaMs;
      for (final ak in aKeys) {
        nextDayArtists[ak] = (nextDayArtists[ak] ?? 0) + deltaMs;
        _allTimeArtistMs[ak] = (_allTimeArtistMs[ak] ?? 0) + deltaMs;
      }
    }

    if (completed) {
      _allTimeCompleted++;
    }

    _days[key] = ListenDayBucket(
      listenedMs: existing.listenedMs + (deltaMs > 0 ? deltaMs : 0),
      completedPlays: existing.completedPlays + (completed ? 1 : 0),
      trackMs: _pruneTop(nextDayTracks, _maxDayTracks),
      artistMs: _pruneTop(nextDayArtists, _maxDayArtists),
    );

    if (_days.length > maxDays) {
      final keys = _days.keys.toList()..sort();
      for (final oldKey in keys.take(_days.length - maxDays)) {
        _days.remove(oldKey);
      }
    }

    if (_allTimeTrackMs.length > _maxAllTimeTracks) {
      final kept = _pruneTop(_allTimeTrackMs, _maxAllTimeTracks);
      _allTimeTrackMs
        ..clear()
        ..addAll(kept);
    }
    if (_allTimeArtistMs.length > _maxAllTimeArtists) {
      final kept = _pruneTop(_allTimeArtistMs, _maxAllTimeArtists);
      _allTimeArtistMs
        ..clear()
        ..addAll(kept);
    }

    revision.value++;
    try {
      final payload = jsonEncode({
        if (_trackedSinceMs != null) 'since': _trackedSinceMs,
        'allMs': _allTimeMs,
        if (_allTimeCompleted > 0) 'allC': _allTimeCompleted,
        if (_allTimeTrackMs.isNotEmpty) 'allT': _allTimeTrackMs,
        if (_allTimeArtistMs.isNotEmpty) 'allA': _allTimeArtistMs,
        'days': {
          for (final e in _days.entries) e.key: e.value.toJson(),
        },
      });
      await _writePref(prefKey, payload);
    } catch (_) {
      // Best-effort persistence only.
    }
  }
}
