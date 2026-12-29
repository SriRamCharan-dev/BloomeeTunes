import 'dart:math' as math;

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';

String _norm(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
String _artist(Track t) => t.artists.isEmpty ? '' : _norm(t.artists.first.name);
String _key(Track t) =>
    _artist(t).isEmpty ? t.id : '${_artist(t)}|${_norm(t.title)}';

/// Time-of-day mood bucket for contextual recommendations.
enum DayPart {
  morning, // 05:00 – 11:59
  afternoon, // 12:00 – 16:59
  evening, // 17:00 – 21:59
  night; // 22:00 – 04:59

  static DayPart of(DateTime time) {
    final h = time.hour;
    if (h >= 5 && h < 12) return DayPart.morning;
    if (h >= 12 && h < 17) return DayPart.afternoon;
    if (h >= 17 && h < 22) return DayPart.evening;
    return DayPart.night;
  }

  String get label => switch (this) {
        DayPart.morning => 'Morning Mix',
        DayPart.afternoon => 'Afternoon Flow',
        DayPart.evening => 'Evening Vibes',
        DayPart.night => 'Late Night',
      };
}

/// Circular hour similarity in [0, 1] using cosine distance on a 24-hour dial.
/// Same hour => 1.0, 6h apart => 0.5, 12h apart => 0.0.
double hourSimilarity(DateTime a, DateTime b) {
  final ha = a.hour + a.minute / 60.0;
  final hb = b.hour + b.minute / 60.0;
  final rad = (ha - hb) * (math.pi / 12.0);
  return 0.5 + 0.5 * math.cos(rad);
}

/// Lightweight, local-first context-aware recommendation & ranking model.
///
/// Signals fused:
/// - **Artist & track affinity** with 21-day exponential half-life & `1/sqrt(n)` saturation
/// - **Time-of-day circular cosine affinity** (morning / afternoon / evening / late night)
/// - **Weekday vs weekend** contextual match
/// - **Explicit likes** (+2.0 base boost)
/// - **Negative skip feedback** (recency-decayed penalty for tracks skipped quickly)
/// - **Recent-play cooldown** (avoids repeating tracks just played in the last 24h)
/// - **Fresh release, chart, and radio boosts** + **exploration bonus** for unseen tracks
/// - **Artist fatigue & consecutive-artist spacing** for varied, endless discovery sessions
class Taste {
  final _artists = <String, double>{};
  final _artistTimeWeights = <String, List<double>>{}; // 4 DayPart buckets
  final _artistWeekendWeights = <String, double>{};
  final _artistWeekdayWeights = <String, double>{};
  final _trackTimeAffinity = <String, double>{};
  final _trackDayTypeAffinity = <String, double>{};
  final _plays = <String, int>{};
  final _liked = <String>{};
  final _recent = <String>{};
  final _skipPenalty = <String, double>{};
  final _artistSkipPenalty = <String, double>{};
  final _seeds = <String, Track>{};
  final DateTime _now;
  final DayPart _currentPart;
  final bool _isWeekend;

  Taste(
    List<(Track, DateTime)> plays,
    List<Track> likes,
    DateTime now, {
    List<(Track, DateTime)> skips = const [],
  })  : _now = now,
        _currentPart = DayPart.of(now),
        _isWeekend = now.weekday == DateTime.saturday ||
            now.weekday == DateTime.sunday {
    void learn(Track t, double weight, {DateTime? playedAt}) {
      _seeds.putIfAbsent(t.id, () => t);
      final partIdx = (playedAt != null ? DayPart.of(playedAt) : _currentPart).index;
      final weekend = playedAt != null &&
          (playedAt.weekday == DateTime.saturday ||
              playedAt.weekday == DateTime.sunday);

      for (final name in t.artists.map((a) => _norm(a.name)).toSet()) {
        if (name.isEmpty) continue;
        _artists[name] = (_artists[name] ?? 0) + weight;
        if (playedAt != null) {
          final buckets =
              _artistTimeWeights.putIfAbsent(name, () => [0, 0, 0, 0]);
          buckets[partIdx] += weight;
          if (weekend) {
            _artistWeekendWeights[name] =
                (_artistWeekendWeights[name] ?? 0) + weight;
          } else {
            _artistWeekdayWeights[name] =
                (_artistWeekdayWeights[name] ?? 0) + weight;
          }
        }
      }
    }

    for (final t in likes) {
      if (_liked.add(_key(t))) learn(t, 3.0);
    }

    for (final (t, time) in plays) {
      final key = _key(t);
      final count = (_plays[key] ?? 0) + 1;
      _plays[key] = count;
      final ageHours = math.max(0.0, now.difference(time).inMinutes / 60.0);
      if (ageHours < 24 && _recent.length < 12) _recent.add(key);

      final recency = math.pow(0.5, ageHours / (24.0 * 21.0)).toDouble();
      final weight = recency / math.sqrt(count);
      learn(t, weight, playedAt: time);

      // Accumulate track-level circular time-of-day match (weighted by recency).
      final timeMatch = hourSimilarity(time, now);
      _trackTimeAffinity[key] =
          (_trackTimeAffinity[key] ?? 0) + timeMatch * recency;

      // Accumulate weekday vs weekend alignment.
      final playWeekend = time.weekday == DateTime.saturday ||
          time.weekday == DateTime.sunday;
      if (playWeekend == _isWeekend) {
        _trackDayTypeAffinity[key] =
            (_trackDayTypeAffinity[key] ?? 0) + recency;
      }
    }

    // Negative implicit feedback: fast skips decay over 7 days so tastes evolve.
    for (final (t, skippedAt) in skips) {
      final key = _key(t);
      final ageHours = math.max(0.0, now.difference(skippedAt).inMinutes / 60.0);
      final decay = math.pow(0.5, ageHours / (24.0 * 7.0)).toDouble();
      _skipPenalty[key] = (_skipPenalty[key] ?? 0) + 3.2 * decay;
      final artist = _artist(t);
      if (artist.isNotEmpty) {
        _artistSkipPenalty[artist] =
            (_artistSkipPenalty[artist] ?? 0) + 0.65 * decay;
      }
    }
  }

  /// Current contextual day-part label (e.g. "Late Night", "Morning Mix").
  DayPart get dayPart => _currentPart;

  /// Total number of recorded play observations absorbed into this taste model.
  int get totalPlays => _plays.values.fold<int>(0, (sum, n) => sum + n);

  /// Short human-readable reason line strictly grounded in local signals.
  String get contextSummary {
    if (totalPlays < 3) {
      return 'Fresh picks & favorites';
    }
    final partIdx = _currentPart.index;
    double partWeight = 0;
    double allWeight = 0;
    for (final buckets in _artistTimeWeights.values) {
      for (var i = 0; i < buckets.length; i++) {
        allWeight += buckets[i];
        if (i == partIdx) partWeight += buckets[i];
      }
    }
    if (allWeight > 0 && partWeight / allWeight >= 0.22) {
      return 'Based on your ${_currentPart.label} plays';
    }
    final weekendTotal =
        _artistWeekendWeights.values.fold<double>(0, (s, v) => s + v);
    final weekdayTotal =
        _artistWeekdayWeights.values.fold<double>(0, (s, v) => s + v);
    if (_isWeekend && weekendTotal > 0.5 && weekendTotal >= weekdayTotal * 0.4) {
      return 'Tuned to your weekend rotation';
    }
    return 'Picked from your listening history & likes';
  }

  double affinity(List<ArtistSummary> artists) => artists.fold<double>(
        0,
        (best, a) => math.max(
          best,
          math.log(1 + (_artists[_norm(a.name)] ?? 0)),
        ),
      );

  /// Smooth time-of-day score in [0, 1.8] combining track-level cosine match
  /// and artist-level bucket share for the current [DayPart].
  double timeContextScore(Track t) {
    final key = _key(t);
    final trackScore = math.min(1.0, math.log(1 + (_trackTimeAffinity[key] ?? 0)));
    double artistBucketScore = 0;
    for (final a in t.artists) {
      final name = _norm(a.name);
      final buckets = _artistTimeWeights[name];
      if (buckets == null) continue;
      final total = buckets.fold<double>(0, (s, v) => s + v);
      if (total > 0) {
        // Current bucket + half weight for adjacent buckets.
        final idx = _currentPart.index;
        final share = (buckets[idx] +
                0.35 * (buckets[(idx + 1) % 4] + buckets[(idx + 3) % 4])) /
            total;
        artistBucketScore = math.max(artistBucketScore, share.clamp(0.0, 1.0));
      }
    }
    final dayMatch =
        math.min(0.4, math.log(1 + (_trackDayTypeAffinity[key] ?? 0)) * 0.45);
    return trackScore * 0.85 + artistBucketScore * 0.6 + dayMatch;
  }

  double _score(Track t, {bool seed = false}) {
    final key = _key(t);
    final artist = _artist(t);
    final skipPen = seed
        ? 0.0
        : math.min(10.0, _skipPenalty[key] ?? 0.0) +
            math.min(2.5, _artistSkipPenalty[artist] ?? 0.0);

    // Light weekday/weekend artist preference
    double weekendBonus = 0;
    if (artist.isNotEmpty) {
      final wk = _artistWeekendWeights[artist] ?? 0;
      final wd = _artistWeekdayWeights[artist] ?? 0;
      final total = wk + wd;
      if (total >= 1.5) {
        final share = _isWeekend ? wk / total : wd / total;
        weekendBonus = (share - 0.5) * 0.6;
      }
    }

    return 2.0 * affinity(t.artists) +
        timeContextScore(t) +
        weekendBonus +
        (_liked.contains(key) ? 2.0 : 0.0) +
        math.log(1 + (_plays[key] ?? 0)) -
        skipPen -
        (_recent.contains(key) && !seed ? 9.0 : 0.0);
  }

  /// Picks context-aware seed tracks (prefers tracks matching the current time
  /// of day, plus a diverse secondary artist rotating daily).
  List<Track> seeds(
    String plugin,
    int day, {
    int count = 2,
    Set<String> excludeIds = const {},
  }) {
    final pool = _seeds.values
        .where(
            (t) => pluginIdOf(t.id) == plugin && !excludeIds.contains(t.id))
        .toList();
    if (pool.isEmpty) return [];
    final weights = {for (final t in pool) t.id: _score(t, seed: true)};
    pool.sort((a, b) => weights[b.id]!.compareTo(weights[a.id]!));
    if (count <= 1) return [pool.first];
    final others = pool
        .skip(1)
        .where((t) => _artist(t) != _artist(pool.first))
        .take(8)
        .toList();
    final result = <Track>[pool.first];
    if (others.isNotEmpty) {
      result.add(others[day % others.length]);
    }
    if (count > 2 && others.length > 1) {
      result.add(others[(day + 3) % others.length]);
    }
    return result;
  }

  List<Track> rank(
    Iterable<Track> candidates, {
    required DateTime now,
    Set<String> fresh = const {},
    Set<String> radio = const {},
    Set<String> charts = const {},
    int limit = 24,
    Track? seed,
    bool explore = false,
  }) {
    final ids = <String>{if (seed != null) seed.id};
    final keys = <String>{if (seed != null) _key(seed)};
    final pool = <Track>[];
    final scores = <String, double>{};
    final artists = <String, String>{};
    final unseen = <String>{};
    final daySeed = now.millisecondsSinceEpoch ~/ 86400000;
    final hourSeed = now.hour + _now.day * 24;

    for (final t in candidates) {
      if (t.id.isEmpty || !ids.add(t.id) || !keys.add(_key(t))) continue;
      final key = _key(t);
      final isUnseen = !_plays.containsKey(key) && !_liked.contains(key);
      if (isUnseen) unseen.add(t.id);
      artists[t.id] = _artist(t);
      final jitterSeed = explore ? (t.id.hashCode ^ hourSeed * 7919) : (t.id.hashCode ^ daySeed * 7919);
      final ucbExplore = (explore && isUnseen) ? 1.65 : 0.0;

      scores[t.id] = _score(t) +
          ucbExplore +
          (radio.contains(t.id) ? 2.5 : 0.0) +
          (charts.contains(t.id) ? 1.4 : 0.0) +
          (t.album?.year == now.year ? 0.7 : 0.0) +
          1.5 / (1 + pool.length / 10) +
          (jitterSeed.abs() % 101) / (explore ? 95.0 : 150.0);
      pool.add(t);
    }

    final result = <Track>[];
    final counts = <String, int>{};
    final maxRanked = math.min(limit, explore ? 80 : 40);
    while (pool.isNotEmpty && result.length < maxRanked) {
      final slot = result.length;
      final previous = slot == 0
          ? (seed == null ? '' : _artist(seed))
          : artists[result.last.id];
      double value(Track t) {
        final a = artists[t.id]!;
        final fatigue =
            a.isEmpty ? 0.0 : (counts[a] ?? 0) * 2.0 + (previous == a ? 8.0 : 0.0);
        // Reserve regular discovery slots for fresh releases, charts, & unseen tracks.
        final freshBonus = slot % 4 == 2 && fresh.contains(t.id) ? 8.0 : 0.0;
        final unseenBonus =
            (slot % 4 == 1 || (explore && slot % 3 == 0)) && unseen.contains(t.id)
                ? 5.0
                : 0.0;
        final chartBonus =
            explore && slot % 4 == 3 && charts.contains(t.id) ? 4.5 : 0.0;
        return scores[t.id]! - fatigue + freshBonus + unseenBonus + chartBonus;
      }

      final pick = pool.reduce((a, b) => value(a) >= value(b) ? a : b);
      pool.remove(pick);
      result.add(pick);
      final artist = artists[pick.id]!;
      counts[artist] = (counts[artist] ?? 0) + 1;
    }

    if (result.length < limit) result.addAll(pool.take(limit - result.length));
    return result;
  }
}
