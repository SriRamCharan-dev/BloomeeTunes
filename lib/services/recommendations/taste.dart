import 'dart:math' as math;
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';

String _norm(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
String _artist(Track t) => t.artists.isEmpty ? '' : _norm(t.artists.first.name);
String _key(Track t) =>
    _artist(t).isEmpty ? t.id : '${_artist(t)}|${_norm(t.title)}';

/// A transient profile. Rows are individual plays, newest first.
class Taste {
  final _artists = <String, double>{};
  final _plays = <String, int>{};
  final _liked = <String>{};
  final _recent = <String>{};
  final _seeds = <String, Track>{};

  Taste(List<(Track, DateTime)> plays, List<Track> likes, DateTime now) {
    void learn(Track t, double weight) {
      _seeds.putIfAbsent(t.id, () => t);
      for (final name in t.artists.map((a) => _norm(a.name)).toSet()) {
        if (name.isNotEmpty) _artists[name] = (_artists[name] ?? 0) + weight;
      }
    }

    for (final t in likes) {
      if (_liked.add(_key(t))) learn(t, 3);
    }
    for (final (t, time) in plays) {
      final key = _key(t);
      final count = (_plays[key] ?? 0) + 1;
      _plays[key] = count;
      final age = math.max(0, now.difference(time).inHours);
      if (age < 24 && _recent.length < 12) _recent.add(key);
      learn(t, math.pow(.5, age / (24 * 21)) / math.sqrt(count));
    }
  }

  double affinity(List<ArtistSummary> artists) => artists.fold<double>(
      0,
      (best, a) =>
          math.max(best, math.log(1 + (_artists[_norm(a.name)] ?? 0))));
  double _score(Track t, {bool seed = false}) {
    final key = _key(t);
    return 2 * affinity(t.artists) +
        (_liked.contains(key) ? 2 : 0) +
        math.log(1 + (_plays[key] ?? 0)) -
        (_recent.contains(key) && !seed ? 9 : 0);
  }

  List<Track> seeds(String plugin, int day) {
    final pool =
        _seeds.values.where((t) => pluginIdOf(t.id) == plugin).toList();
    final weights = {for (final t in pool) t.id: _score(t, seed: true)};
    pool.sort((a, b) => weights[b.id]!.compareTo(weights[a.id]!));
    if (pool.isEmpty) return [];
    final others = pool
        .skip(1)
        .where((t) => _artist(t) != _artist(pool.first))
        .take(6)
        .toList();
    return [pool.first, if (others.isNotEmpty) others[day % others.length]];
  }

  List<Track> rank(Iterable<Track> candidates,
      {required DateTime now,
      Set<String> fresh = const {},
      Set<String> radio = const {},
      int limit = 24,
      Track? seed}) {
    final ids = <String>{if (seed != null) seed.id};
    final keys = <String>{if (seed != null) _key(seed)};
    final pool = <Track>[];
    final scores = <String, double>{};
    final artists = <String, String>{};
    final unseen = <String>{};
    for (final t in candidates) {
      if (t.id.isEmpty || !ids.add(t.id) || !keys.add(_key(t))) continue;
      final key = _key(t);
      if (!_plays.containsKey(key) && !_liked.contains(key)) unseen.add(t.id);
      artists[t.id] = _artist(t);
      scores[t.id] = _score(t) +
          (radio.contains(t.id) ? 2.5 : 0) +
          (t.album?.year == now.year ? 0.7 : 0) +
          1.5 / (1 + pool.length / 10) +
          ((t.id.hashCode ^ (now.millisecondsSinceEpoch ~/ 86400000) * 7919) %
                  101) /
              150;
      pool.add(t);
    }
    final result = <Track>[];
    final counts = <String, int>{};
    while (pool.isNotEmpty && result.length < math.min(limit, 40)) {
      final slot = result.length;
      final previous = slot == 0
          ? (seed == null ? '' : _artist(seed))
          : artists[result.last.id];
      double value(Track t) {
        final a = artists[t.id]!;
        final fatigue =
            a.isEmpty ? 0 : (counts[a] ?? 0) * 2 + (previous == a ? 8 : 0);
        // Reserve regular opportunities for releases and unfamiliar songs.
        return scores[t.id]! -
            fatigue +
            (slot % 4 == 2 && fresh.contains(t.id) ? 8 : 0) +
            (slot % 4 == 1 && unseen.contains(t.id) ? 5 : 0);
      }

      final pick = pool.reduce((a, b) => value(a) >= value(b) ? a : b);
      pool.remove(pick);
      result.add(pick);
      final artist = artists[pick.id]!;
      counts[artist] = (counts[artist] ?? 0) + 1;
    }
    // Keep the remainder of large provider pages in source order.
    if (result.length < limit) result.addAll(pool.take(limit - result.length));
    return result;
  }
}
