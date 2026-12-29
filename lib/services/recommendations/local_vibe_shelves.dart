import 'dart:developer';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:flutter/foundation.dart';

/// Domain [Track] paired with optional Isar-level `genre` and `language` tags
/// (since Rust plugin `Track` models do not carry those fields).
@immutable
class TaggedTrack {
  final Track track;
  final String? genre;
  final String? language;

  const TaggedTrack({
    required this.track,
    this.genre,
    this.language,
  });
}

enum VibeShelfKind {
  onRepeat,
  rediscover,
  dayPart,
  dayType,
  genre,
  language,
}

/// Generated on-device vibe shelf/cluster for `Listen Now`.
@immutable
class LocalVibeShelf {
  final String id;
  final VibeShelfKind kind;
  final String title;
  final String eyebrow;
  final String contextLine;
  final List<Track> tracks;
  final DayPart dayPart;

  const LocalVibeShelf({
    required this.id,
    required this.kind,
    required this.title,
    required this.eyebrow,
    required this.contextLine,
    required this.tracks,
    required this.dayPart,
  });

  /// Adapts this vibe shelf for reuse inside `MyMixView`.
  PersonalMixResult toMixResult() => PersonalMixResult(
        tracks: tracks,
        dayPart: dayPart,
        contextLine: contextLine,
        title: title,
        badgeLabel: eyebrow,
      );
}

const _ignoredTags = <String>{
  'unknown',
  'n/a',
  'na',
  'none',
  'null',
  'other',
  'others',
  'various',
  'misc',
  'miscellaneous',
  'undefined',
  'default',
};

String _trackKey(Track t) {
  final artist = t.artists.isEmpty
      ? ''
      : t.artists.first.name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final title = t.title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return artist.isEmpty ? t.id : '$artist|$title';
}

/// Normalizes raw `genre`/`language` tags and drops empty or placeholder strings.
String? normalizeVibeTag(String? raw) {
  if (raw == null) return null;
  var cleaned = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (cleaned.length < 2 || _ignoredTags.contains(cleaned.toLowerCase())) {
    return null;
  }
  // Take the primary tag when sources emit comma/slash-delimited lists.
  if (cleaned.contains(',')) {
    cleaned = cleaned.split(',').first.trim();
  } else if (cleaned.contains('/')) {
    cleaned = cleaned.split('/').first.trim();
  }
  final lower = cleaned.toLowerCase();
  if (cleaned.length < 2 ||
      _ignoredTags.contains(lower) ||
      !RegExp(r'[a-zA-Z]').hasMatch(lower)) {
    return null;
  }
  return cleaned;
}

String _displayTag(String normalized) {
  final words = normalized.split(' ');
  return words.map((w) {
    if (w.isEmpty) return w;
    final parts = w.split('-');
    return parts.map((p) {
      if (p.isEmpty) return p;
      if (p.length <= 2 && p == p.toUpperCase()) return p;
      return p[0].toUpperCase() + p.substring(1).toLowerCase();
    }).join('-');
  }).join(' ');
}

bool _isDistinctEnough(List<Track> candidate, List<List<Track>> existing) {
  final candKeys = candidate.map(_trackKey).toSet();
  for (final prev in existing) {
    final prevKeys = prev.map(_trackKey).toSet();
    final overlap = candKeys.intersection(prevKeys).length;
    if (candKeys.isNotEmpty && overlap / candKeys.length >= 0.85) {
      return false;
    }
  }
  return true;
}

/// Pure on-device generator for local vibe shelves (`On Repeat`, `Rediscover`,
/// contextual `DayPart` / weekday-weekend rotation, and `genre` / `language`
/// clusters). Zero plugin calls or Isar dependencies.
List<LocalVibeShelf> buildLocalVibeShelves({
  required List<(TaggedTrack, DateTime)> plays,
  required List<TaggedTrack> likes,
  List<TaggedTrack> playlistTracks = const [],
  List<(Track, DateTime)> skips = const [],
  required DateTime now,
  int minHabitTracks = 4,
  int minClusterSize = 5,
  int maxTracksPerShelf = 20,
  int maxClusterShelves = 4,
}) {
  final currentPart = DayPart.of(now);
  final isWeekend =
      now.weekday == DateTime.saturday || now.weekday == DateTime.sunday;
  final repeatCutoff = now.subtract(const Duration(days: 21));
  final rediscoverCutoff = now.subtract(const Duration(days: 30));
  final skipCutoff = now.subtract(const Duration(days: 14));

  final skipCounts = <String, int>{};
  for (final (track, at) in skips) {
    if (at.isBefore(skipCutoff)) continue;
    final key = _trackKey(track);
    skipCounts[key] = (skipCounts[key] ?? 0) + 1;
  }
  bool heavilySkipped(String key) => (skipCounts[key] ?? 0) >= 2;

  final byKey = <String, TaggedTrack>{};
  final totalPlays = <String, int>{};
  final recentPlays = <String, int>{};
  final partPlays = <String, int>{};
  final dayTypePlays = <String, int>{};
  final lastPlayed = <String, DateTime>{};
  final likedKeys = <String>{};

  void registerTag(TaggedTrack tt) {
    final key = _trackKey(tt.track);
    final existing = byKey[key];
    if (existing == null) {
      byKey[key] = tt;
    } else if ((existing.genre == null || existing.genre!.trim().isEmpty) &&
            tt.genre != null &&
            tt.genre!.trim().isNotEmpty ||
        (existing.language == null || existing.language!.trim().isEmpty) &&
            tt.language != null &&
            tt.language!.trim().isNotEmpty) {
      byKey[key] = TaggedTrack(
        track: existing.track,
        genre: (existing.genre?.trim().isNotEmpty ?? false)
            ? existing.genre
            : tt.genre,
        language: (existing.language?.trim().isNotEmpty ?? false)
            ? existing.language
            : tt.language,
      );
    }
  }

  for (final (tt, at) in plays) {
    registerTag(tt);
    final key = _trackKey(tt.track);
    totalPlays[key] = (totalPlays[key] ?? 0) + 1;
    if (!at.isBefore(repeatCutoff)) {
      recentPlays[key] = (recentPlays[key] ?? 0) + 1;
    }
    if (DayPart.of(at) == currentPart) {
      partPlays[key] = (partPlays[key] ?? 0) + 1;
    }
    final playWeekend =
        at.weekday == DateTime.saturday || at.weekday == DateTime.sunday;
    if (playWeekend == isWeekend) {
      dayTypePlays[key] = (dayTypePlays[key] ?? 0) + 1;
    }
    final prev = lastPlayed[key];
    if (prev == null || at.isAfter(prev)) {
      lastPlayed[key] = at;
    }
  }

  for (final tt in likes) {
    registerTag(tt);
    likedKeys.add(_trackKey(tt.track));
  }
  for (final tt in playlistTracks) {
    registerTag(tt);
  }

  List<Track> pick(
    Iterable<String> keys,
    int Function(String a, String b) compare,
  ) {
    final sorted = keys.where((k) => byKey.containsKey(k)).toList()
      ..sort(compare);
    return [
      for (final k in sorted.take(maxTracksPerShelf)) byKey[k]!.track,
    ];
  }

  final shelves = <LocalVibeShelf>[];
  final emittedLists = <List<Track>>[];

  // 1. On Repeat (last 21 days, played >= 2 times, not heavily skipped)
  final onRepeatKeys = recentPlays.entries
      .where((e) => e.value >= 2 && !heavilySkipped(e.key))
      .map((e) => e.key)
      .toList();
  final onRepeat = pick(onRepeatKeys, (a, b) {
    final byCount = (recentPlays[b] ?? 0).compareTo(recentPlays[a] ?? 0);
    if (byCount != 0) return byCount;
    return (lastPlayed[b] ?? DateTime(0))
        .compareTo(lastPlayed[a] ?? DateTime(0));
  });
  if (onRepeat.length >= minHabitTracks) {
    shelves.add(LocalVibeShelf(
      id: 'vibe:on_repeat',
      kind: VibeShelfKind.onRepeat,
      title: 'On Repeat',
      eyebrow: 'HEAVY ROTATION',
      contextLine: 'Most replayed over the last 3 weeks',
      tracks: onRepeat,
      dayPart: currentPart,
    ));
    emittedLists.add(onRepeat);
  }

  // 2. Rediscover (liked or >= 2 plays, untouched for 30+ days)
  final rediscoverKeys = byKey.keys.where((k) {
    if (heavilySkipped(k)) return false;
    final favorite = likedKeys.contains(k) || (totalPlays[k] ?? 0) >= 2;
    if (!favorite) return false;
    final last = lastPlayed[k];
    return last == null || last.isBefore(rediscoverCutoff);
  });
  final rediscover = pick(rediscoverKeys, (a, b) {
    final scoreA = (likedKeys.contains(a) ? 3 : 0) + (totalPlays[a] ?? 0);
    final scoreB = (likedKeys.contains(b) ? 3 : 0) + (totalPlays[b] ?? 0);
    if (scoreB != scoreA) return scoreB.compareTo(scoreA);
    return (lastPlayed[a] ?? DateTime(0))
        .compareTo(lastPlayed[b] ?? DateTime(0));
  });
  if (rediscover.length >= minHabitTracks &&
      _isDistinctEnough(rediscover, emittedLists)) {
    shelves.add(LocalVibeShelf(
      id: 'vibe:rediscover',
      kind: VibeShelfKind.rediscover,
      title: 'Rediscover',
      eyebrow: 'FORGOTTEN FAVORITES',
      contextLine: 'Favorites you haven\'t spun in 30+ days',
      tracks: rediscover,
      dayPart: currentPart,
    ));
    emittedLists.add(rediscover);
  }

  // 3. Contextual DayPart favorites
  final dayPartTitle = switch (currentPart) {
    DayPart.morning => 'Morning Favorites',
    DayPart.afternoon => 'Afternoon Favorites',
    DayPart.evening => 'Evening Favorites',
    DayPart.night => 'Late Night Favorites',
  };
  final dayPartKeys = partPlays.keys.where((k) => !heavilySkipped(k));
  final dayPartTracks = pick(dayPartKeys, (a, b) {
    final scoreA = (partPlays[a] ?? 0) * 2 + (likedKeys.contains(a) ? 2 : 0);
    final scoreB = (partPlays[b] ?? 0) * 2 + (likedKeys.contains(b) ? 2 : 0);
    if (scoreB != scoreA) return scoreB.compareTo(scoreA);
    return (lastPlayed[b] ?? DateTime(0))
        .compareTo(lastPlayed[a] ?? DateTime(0));
  });
  if (dayPartTracks.length >= minHabitTracks &&
      _isDistinctEnough(dayPartTracks, emittedLists)) {
    shelves.add(LocalVibeShelf(
      id: 'vibe:daypart_${currentPart.name}',
      kind: VibeShelfKind.dayPart,
      title: dayPartTitle,
      eyebrow: currentPart.label.toUpperCase(),
      contextLine: 'Songs you usually reach for at this hour',
      tracks: dayPartTracks,
      dayPart: currentPart,
    ));
    emittedLists.add(dayPartTracks);
  }

  // 4. Weekday vs Weekend rotation
  final dayTypeKeys = dayTypePlays.keys.where((k) => !heavilySkipped(k));
  final dayTypeTracks = pick(dayTypeKeys, (a, b) {
    final scoreA = (dayTypePlays[a] ?? 0) * 2 + (likedKeys.contains(a) ? 2 : 0);
    final scoreB = (dayTypePlays[b] ?? 0) * 2 + (likedKeys.contains(b) ? 2 : 0);
    if (scoreB != scoreA) return scoreB.compareTo(scoreA);
    return (lastPlayed[b] ?? DateTime(0))
        .compareTo(lastPlayed[a] ?? DateTime(0));
  });
  if (dayTypeTracks.length >= minHabitTracks &&
      _isDistinctEnough(dayTypeTracks, emittedLists)) {
    shelves.add(LocalVibeShelf(
      id: isWeekend ? 'vibe:weekend' : 'vibe:weekday',
      kind: VibeShelfKind.dayType,
      title: isWeekend ? 'Weekend Rotation' : 'Weekday Focus',
      eyebrow: isWeekend ? 'WEEKEND' : 'WEEKDAY',
      contextLine: isWeekend
          ? 'Your go-to tracks for weekends'
          : 'Your regular weekday soundtrack',
      tracks: dayTypeTracks,
      dayPart: currentPart,
    ));
    emittedLists.add(dayTypeTracks);
  }

  // 5. Metadata cluster shelves (TrackDB genre & language tags, >= minClusterSize)
  final clusterCandidates = <(_ClusterMeta, List<String>)>[];

  void collectClusters(
    VibeShelfKind kind,
    String? Function(TaggedTrack tt) selector,
  ) {
    final buckets = <String, (String label, List<String> keys)>{};
    for (final entry in byKey.entries) {
      if (heavilySkipped(entry.key)) continue;
      final normalized = normalizeVibeTag(selector(entry.value));
      if (normalized == null) continue;
      final bucketKey = normalized.toLowerCase();
      final bucket = buckets.putIfAbsent(
        bucketKey,
        () => (_displayTag(normalized), <String>[]),
      );
      bucket.$2.add(entry.key);
    }
    for (final entry in buckets.entries) {
      final keys = entry.value.$2;
      if (keys.length < minClusterSize) continue;
      final affinity = keys.fold<int>(
        0,
        (sum, k) => sum + (totalPlays[k] ?? 0) + (likedKeys.contains(k) ? 2 : 0),
      );
      clusterCandidates.add((
        _ClusterMeta(
          kind: kind,
          slug: entry.key,
          label: entry.value.$1,
          affinity: affinity,
          count: keys.length,
        ),
        keys,
      ));
    }
  }

  collectClusters(VibeShelfKind.genre, (t) => t.genre);
  collectClusters(VibeShelfKind.language, (t) => t.language);

  clusterCandidates.sort((a, b) {
    final byAffinity = b.$1.affinity.compareTo(a.$1.affinity);
    if (byAffinity != 0) return byAffinity;
    final byCount = b.$1.count.compareTo(a.$1.count);
    if (byCount != 0) return byCount;
    return a.$1.label.compareTo(b.$1.label);
  });

  var clustersAdded = 0;
  for (final (meta, keys) in clusterCandidates) {
    if (clustersAdded >= maxClusterShelves) break;
    final tracks = pick(keys, (a, b) {
      final scoreA = (likedKeys.contains(a) ? 3 : 0) + (totalPlays[a] ?? 0);
      final scoreB = (likedKeys.contains(b) ? 3 : 0) + (totalPlays[b] ?? 0);
      if (scoreB != scoreA) return scoreB.compareTo(scoreA);
      return a.compareTo(b);
    });
    if (tracks.length < minClusterSize) continue;
    final isGenre = meta.kind == VibeShelfKind.genre;
    shelves.add(LocalVibeShelf(
      id: 'vibe:${meta.kind.name}:${meta.slug}',
      kind: meta.kind,
      title: '${meta.label} Mix',
      eyebrow: isGenre ? 'GENRE' : 'LANGUAGE',
      contextLine: '${meta.count} tracks from your library & plays',
      tracks: tracks,
      dayPart: currentPart,
    ));
    clustersAdded++;
  }

  return shelves;
}

class _ClusterMeta {
  final VibeShelfKind kind;
  final String slug;
  final String label;
  final int affinity;
  final int count;

  const _ClusterMeta({
    required this.kind,
    required this.slug,
    required this.label,
    required this.affinity,
    required this.count,
  });
}

/// Loads local history, likes, user playlists, and skip feedback from Isar
/// to build on-device vibe shelves.
Future<List<LocalVibeShelf>> loadLocalVibeShelves({DateTime? now}) async {
  try {
    final db = DBProvider.db;
    final trackDao = TrackDAO(db);
    final historyDao = HistoryDAO(db, trackDao);
    final playlistDao = PlaylistDAO(db, trackDao);

    final rawHistory = await historyDao.getRawHistory(limit: 400);
    final plays = <(TaggedTrack, DateTime)>[
      for (final row in rawHistory)
        if (row.track.value != null)
          (
            TaggedTrack(
              track: trackDBToTrack(row.track.value!),
              genre: row.track.value!.genre,
              language: row.track.value!.language,
            ),
            row.playedAt,
          ),
    ];

    final likedPlaylist =
        await playlistDao.getPlaylistByName(DBProvider.likedPlaylist);
    final likedDbs = likedPlaylist == null
        ? const <TrackDB>[]
        : await playlistDao.getPlaylistTracksPage(
            likedPlaylist.id,
            offset: 0,
            limit: 300,
          );
    final likes = [
      for (final t in likedDbs)
        TaggedTrack(
          track: trackDBToTrack(t),
          genre: t.genre,
          language: t.language,
        ),
    ];

    final userPlaylists =
        await playlistDao.getPlaylistsByType(PlaylistTypeDB.userPlaylist);
    final playlistTracks = <TaggedTrack>[];
    for (final pl in userPlaylists.take(12)) {
      if (DBProvider.standardPlaylists.contains(pl.name)) continue;
      final page = await playlistDao.getPlaylistTracksPage(
        pl.id,
        offset: 0,
        limit: 100,
      );
      for (final t in page) {
        playlistTracks.add(TaggedTrack(
          track: trackDBToTrack(t),
          genre: t.genre,
          language: t.language,
        ));
      }
    }

    final skips = await SkipFeedbackStore.load();
    return buildLocalVibeShelves(
      plays: plays,
      likes: likes,
      playlistTracks: playlistTracks,
      skips: skips,
      now: now ?? DateTime.now(),
    );
  } catch (e, stack) {
    log('Local vibe shelves unavailable: $e',
        name: 'LocalVibeShelves', stackTrace: stack);
    return const [];
  }
}
