import 'dart:convert';
import 'dart:developer';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:Bloomee/services/recommendations/local_vibe_shelves.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:flutter/foundation.dart';
import 'package:isar_community/isar.dart';

const String kSmartPlaylistsPrefKey = 'library.smartPlaylists.v1';

enum SmartPlaylistSort {
  mostPlayed('Most played'),
  recentlyPlayed('Recent plays'),
  recentlyAdded('Recently added'),
  title('Title A–Z');

  final String label;
  const SmartPlaylistSort(this.label);

  static SmartPlaylistSort fromKey(Object? raw) {
    if (raw is String) {
      for (final value in SmartPlaylistSort.values) {
        if (value.name == raw) return value;
      }
    }
    return SmartPlaylistSort.mostPlayed;
  }
}

enum SmartPlaylistKind {
  mostPlayedMonth,
  recentlyLiked,
  offlineReady,
  topGenre,
  topLanguage,
  custom,
}

/// JSON-persisted rule definition for user-created live Smart Playlists.
/// Stored in `SettingsDAO` (`library.smartPlaylists.v1`) with zero Isar migration.
@immutable
class SmartPlaylistRule {
  final String id;
  final String name;
  final int? daysBack; // 7, 30, 90, 365, or null for All Time
  final int minPlays;
  final String? genre;
  final String? language;
  final bool likedOnly;
  final bool offlineOnly;
  final SmartPlaylistSort sort;
  final int limit;

  const SmartPlaylistRule({
    required this.id,
    required this.name,
    this.daysBack = 30,
    this.minPlays = 1,
    this.genre,
    this.language,
    this.likedOnly = false,
    this.offlineOnly = false,
    this.sort = SmartPlaylistSort.mostPlayed,
    this.limit = 40,
  });

  SmartPlaylistRule copyWith({
    String? id,
    String? name,
    Object? daysBack = _sentinel,
    int? minPlays,
    Object? genre = _sentinel,
    Object? language = _sentinel,
    bool? likedOnly,
    bool? offlineOnly,
    SmartPlaylistSort? sort,
    int? limit,
  }) =>
      SmartPlaylistRule(
        id: id ?? this.id,
        name: name ?? this.name,
        daysBack: daysBack == _sentinel ? this.daysBack : daysBack as int?,
        minPlays: minPlays ?? this.minPlays,
        genre: genre == _sentinel ? this.genre : genre as String?,
        language: language == _sentinel ? this.language : language as String?,
        likedOnly: likedOnly ?? this.likedOnly,
        offlineOnly: offlineOnly ?? this.offlineOnly,
        sort: sort ?? this.sort,
        limit: limit ?? this.limit,
      );

  static const _sentinel = Object();

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        if (daysBack != null) 'daysBack': daysBack,
        'minPlays': minPlays,
        if (genre != null && genre!.trim().isNotEmpty) 'genre': genre!.trim(),
        if (language != null && language!.trim().isNotEmpty)
          'language': language!.trim(),
        if (likedOnly) 'likedOnly': true,
        if (offlineOnly) 'offlineOnly': true,
        'sort': sort.name,
        'limit': limit.clamp(5, 200),
      };

  static SmartPlaylistRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || id.trim().isEmpty) return null;
    if (name is! String || name.trim().isEmpty) return null;

    final rawDays = raw['daysBack'];
    final days = rawDays is int && rawDays > 0 ? rawDays : null;

    final rawMin = raw['minPlays'];
    final minPlays = rawMin is int ? rawMin.clamp(0, 999) : 1;

    final rawGenre = raw['genre'];
    final genre =
        rawGenre is String && rawGenre.trim().isNotEmpty ? rawGenre.trim() : null;

    final rawLang = raw['language'];
    final language =
        rawLang is String && rawLang.trim().isNotEmpty ? rawLang.trim() : null;

    final rawLimit = raw['limit'];
    final limit = rawLimit is int ? rawLimit.clamp(5, 200) : 40;

    return SmartPlaylistRule(
      id: id.trim(),
      name: name.trim(),
      daysBack: days,
      minPlays: minPlays,
      genre: genre,
      language: language,
      likedOnly: raw['likedOnly'] == true,
      offlineOnly: raw['offlineOnly'] == true,
      sort: SmartPlaylistSort.fromKey(raw['sort']),
      limit: limit,
    );
  }
}

String encodeSmartRules(List<SmartPlaylistRule> rules) =>
    jsonEncode([for (final r in rules) r.toJson()]);

List<SmartPlaylistRule> decodeSmartRules(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <SmartPlaylistRule>[];
    final seenIds = <String>{};
    for (final item in decoded) {
      final rule = SmartPlaylistRule.fromJson(item);
      if (rule != null && seenIds.add(rule.id)) {
        out.add(rule);
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Persists custom Smart Playlist rules in `SettingsDAO`.
class SmartPlaylistsStore {
  SmartPlaylistsStore._();

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<String?> Function(String key) _readPref =
      (key) => SettingsDAO(DBProvider.db).getSettingStr(key);
  static Future<void> Function(String key, String value) _writePref =
      (key, value) => SettingsDAO(DBProvider.db).putSettingStr(key, value);

  @visibleForTesting
  static void setStorageForTesting({
    required Future<String?> Function(String key) read,
    required Future<void> Function(String key, String value) write,
  }) {
    _readPref = read;
    _writePref = write;
  }

  @visibleForTesting
  static void resetStorage() {
    _readPref = (key) => SettingsDAO(DBProvider.db).getSettingStr(key);
    _writePref =
        (key, value) => SettingsDAO(DBProvider.db).putSettingStr(key, value);
    revision.value = 0;
  }

  static Future<List<SmartPlaylistRule>> loadRules() async {
    try {
      final raw = await _readPref(kSmartPlaylistsPrefKey);
      return decodeSmartRules(raw);
    } catch (_) {
      return const [];
    }
  }

  static Future<void> saveRules(List<SmartPlaylistRule> rules) async {
    await _writePref(kSmartPlaylistsPrefKey, encodeSmartRules(rules));
    revision.value++;
  }

  static Future<void> upsertRule(SmartPlaylistRule rule) async {
    final existing = List<SmartPlaylistRule>.from(await loadRules());
    final idx = existing.indexWhere((r) => r.id == rule.id);
    if (idx >= 0) {
      existing[idx] = rule;
    } else {
      existing.add(rule);
    }
    await saveRules(existing);
  }

  static Future<void> deleteRule(String ruleId) async {
    final existing = await loadRules();
    final next = existing.where((r) => r.id != ruleId).toList();
    if (next.length == existing.length) return;
    await saveRules(next);
  }
}

/// Evaluated live Smart Playlist ready for display or playback inside `MyMixView`.
@immutable
class SmartPlaylist {
  final String id;
  final SmartPlaylistKind kind;
  final String title;
  final String subtitle;
  final String badgeLabel;
  final List<Track> tracks;
  final SmartPlaylistRule? rule;
  final DateTime evaluatedAt;

  const SmartPlaylist({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.badgeLabel,
    required this.tracks,
    this.rule,
    required this.evaluatedAt,
  });

  bool get isCustom => kind == SmartPlaylistKind.custom;

  PersonalMixResult toMixResult() => PersonalMixResult(
        tracks: tracks,
        dayPart: DayPart.of(evaluatedAt),
        contextLine: subtitle,
        title: title,
        badgeLabel: badgeLabel,
      );
}

/// Snapshot of evaluated Smart Playlists plus tag choices discovered in the library.
@immutable
class SmartPlaylistsSnapshot {
  final List<SmartPlaylist> builtIn;
  final List<SmartPlaylist> custom;
  final List<String> availableGenres;
  final List<String> availableLanguages;

  const SmartPlaylistsSnapshot({
    this.builtIn = const [],
    this.custom = const [],
    this.availableGenres = const [],
    this.availableLanguages = const [],
  });

  int get totalCount => builtIn.length + custom.length;

  SmartPlaylist? findById(String id) {
    for (final p in builtIn) {
      if (p.id == id) return p;
    }
    for (final p in custom) {
      if (p.id == id) return p;
    }
    return null;
  }
}

String _displayLabel(String raw) {
  final parts = raw.trim().split(RegExp(r'\s+'));
  return parts.map((w) {
    if (w.isEmpty) return w;
    return w
        .split('-')
        .map((p) =>
            p.isEmpty ? p : '${p[0].toUpperCase()}${p.substring(1).toLowerCase()}')
        .join('-');
  }).join(' ');
}

String _trackCountLabel(int count) => count == 1 ? '1 track' : '$count tracks';

class _TrackAcc {
  Track track;
  int playsInWindow = 0;
  DateTime? lastPlayedAt;
  bool isLiked = false;
  DateTime? likedAt;
  bool isOffline = false;
  DateTime? downloadedAt;
  String? genre;
  String? language;

  _TrackAcc(this.track);

  DateTime? get latestActivity {
    DateTime? latest;
    for (final d in [likedAt, downloadedAt, lastPlayedAt]) {
      if (d == null) continue;
      if (latest == null || d.isAfter(latest)) latest = d;
    }
    return latest;
  }
}

/// Pure evaluator for a single [SmartPlaylistRule]. Zero Isar dependencies.
SmartPlaylist evaluateCustomSmartRule({
  required SmartPlaylistRule rule,
  required List<(Track, DateTime)> plays,
  required List<(Track, DateTime)> liked,
  required List<(Track, DateTime)> offline,
  Map<String, ({String? genre, String? language})> tagsByTrackId = const {},
  DateTime? now,
}) {
  final ref = (now ?? DateTime.now()).toLocal();
  final cutoff = rule.daysBack == null
      ? null
      : ref.subtract(Duration(days: rule.daysBack!));

  final pool = <String, _TrackAcc>{};

  _TrackAcc accFor(Track track) {
    final key = ListenStatsStore.trackKeyOf(track);
    final acc = pool.putIfAbsent(key, () => _TrackAcc(track));
    // Prefer richer metadata (cover art) if a later record has it.
    if (acc.track.thumbnail.url.isEmpty && track.thumbnail.url.isNotEmpty) {
      acc.track = track;
    }
    final tags = tagsByTrackId[track.id];
    if (tags != null) {
      acc.genre ??= normalizeVibeTag(tags.genre);
      acc.language ??= normalizeVibeTag(tags.language);
    }
    return acc;
  }

  for (final (track, rawTime) in plays) {
    final time = rawTime.toLocal();
    final acc = accFor(track);
    if (acc.lastPlayedAt == null || time.isAfter(acc.lastPlayedAt!)) {
      acc.lastPlayedAt = time;
    }
    if (cutoff == null || !time.isBefore(cutoff)) {
      acc.playsInWindow++;
    }
  }

  for (final (track, rawAdded) in liked) {
    final added = rawAdded.toLocal();
    final acc = accFor(track);
    acc.isLiked = true;
    if (acc.likedAt == null || added.isAfter(acc.likedAt!)) {
      acc.likedAt = added;
    }
  }

  for (final (track, rawDl) in offline) {
    final dl = rawDl.toLocal();
    final acc = accFor(track);
    acc.isOffline = true;
    if (acc.downloadedAt == null || dl.isAfter(acc.downloadedAt!)) {
      acc.downloadedAt = dl;
    }
  }

  final wantGenre = rule.genre?.trim().toLowerCase();
  final wantLang = rule.language?.trim().toLowerCase();
  final hasAttributeFilter = rule.likedOnly ||
      rule.offlineOnly ||
      (wantGenre != null && wantGenre.isNotEmpty) ||
      (wantLang != null && wantLang.isNotEmpty);

  final matched = <_TrackAcc>[];
  for (final acc in pool.values) {
    if (rule.likedOnly && !acc.isLiked) continue;
    if (rule.offlineOnly && !acc.isOffline) continue;
    if (wantGenre != null && wantGenre.isNotEmpty) {
      final g = acc.genre?.toLowerCase();
      if (g == null || (!g.contains(wantGenre) && wantGenre != g)) continue;
    }
    if (wantLang != null && wantLang.isNotEmpty) {
      final l = acc.language?.toLowerCase();
      if (l == null || (!l.contains(wantLang) && wantLang != l)) continue;
    }
    if (rule.minPlays > 0 && acc.playsInWindow < rule.minPlays) continue;
    if (rule.minPlays == 0 && cutoff != null && !hasAttributeFilter) {
      if (acc.playsInWindow == 0) continue;
    }
    matched.add(acc);
  }

  matched.sort((a, b) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    return switch (rule.sort) {
      SmartPlaylistSort.mostPlayed => () {
          final byPlays = b.playsInWindow.compareTo(a.playsInWindow);
          if (byPlays != 0) return byPlays;
          final byRecent =
              (b.lastPlayedAt ?? epoch).compareTo(a.lastPlayedAt ?? epoch);
          if (byRecent != 0) return byRecent;
          return a.track.title
              .toLowerCase()
              .compareTo(b.track.title.toLowerCase());
        }(),
      SmartPlaylistSort.recentlyPlayed => () {
          final byRecent =
              (b.lastPlayedAt ?? epoch).compareTo(a.lastPlayedAt ?? epoch);
          if (byRecent != 0) return byRecent;
          return b.playsInWindow.compareTo(a.playsInWindow);
        }(),
      SmartPlaylistSort.recentlyAdded => () {
          final byAct = (b.latestActivity ?? epoch)
              .compareTo(a.latestActivity ?? epoch);
          if (byAct != 0) return byAct;
          return a.track.title
              .toLowerCase()
              .compareTo(b.track.title.toLowerCase());
        }(),
      SmartPlaylistSort.title =>
        a.track.title.toLowerCase().compareTo(b.track.title.toLowerCase()),
    };
  });

  final tracks = [
    for (final item in matched.take(rule.limit.clamp(5, 200))) item.track,
  ];

  final tags = <String>[
    _trackCountLabel(tracks.length),
    if (rule.daysBack != null) 'Last ${rule.daysBack}d' else 'All time',
    if (rule.minPlays > 1) '${rule.minPlays}+ plays',
    if (rule.likedOnly) 'Liked',
    if (rule.offlineOnly) 'Offline',
    if (rule.genre != null && rule.genre!.isNotEmpty)
      _displayLabel(rule.genre!),
    if (rule.language != null && rule.language!.isNotEmpty)
      _displayLabel(rule.language!),
  ];

  return SmartPlaylist(
    id: 'custom:${rule.id}',
    kind: SmartPlaylistKind.custom,
    title: rule.name,
    subtitle: tags.join(' · '),
    badgeLabel: 'CUSTOM',
    tracks: tracks,
    rule: rule,
    evaluatedAt: ref,
  );
}

/// Pure evaluator returning built-in live presets + user-defined custom rules.
SmartPlaylistsSnapshot evaluateSmartPlaylists({
  required List<(Track, DateTime)> plays,
  required List<(Track, DateTime)> liked,
  required List<(Track, DateTime)> offline,
  Map<String, ({String? genre, String? language})> tagsByTrackId = const {},
  List<SmartPlaylistRule> customRules = const [],
  DateTime? now,
}) {
  final ref = (now ?? DateTime.now()).toLocal();

  // 1. Most Played This Month (30D)
  final monthCutoff = ref.subtract(const Duration(days: 30));
  final monthCounts = <String, int>{};
  final monthLatest = <String, DateTime>{};
  final monthTracks = <String, Track>{};
  for (final (track, rawTime) in plays) {
    final t = rawTime.toLocal();
    if (t.isBefore(monthCutoff)) continue;
    final key = ListenStatsStore.trackKeyOf(track);
    monthCounts[key] = (monthCounts[key] ?? 0) + 1;
    final prev = monthLatest[key];
    if (prev == null || t.isAfter(prev)) {
      monthLatest[key] = t;
      monthTracks[key] = track;
    }
  }
  final monthKeys = monthCounts.keys.toList()
    ..sort((a, b) {
      final byCount = monthCounts[b]!.compareTo(monthCounts[a]!);
      if (byCount != 0) return byCount;
      return monthLatest[b]!.compareTo(monthLatest[a]!);
    });
  final monthList = [for (final k in monthKeys.take(40)) monthTracks[k]!];

  // 2. Recently Liked
  final likedSorted = List<(Track, DateTime)>.from(liked)
    ..sort((a, b) => b.$2.compareTo(a.$2));
  final seenLiked = <String>{};
  final likedList = <Track>[];
  for (final (track, _) in likedSorted) {
    if (seenLiked.add(ListenStatsStore.trackKeyOf(track))) {
      likedList.add(track);
      if (likedList.length >= 50) break;
    }
  }

  // 3. Offline Ready
  final offlineSorted = List<(Track, DateTime)>.from(offline)
    ..sort((a, b) => b.$2.compareTo(a.$2));
  final seenOffline = <String>{};
  final offlineList = <Track>[];
  for (final (track, _) in offlineSorted) {
    if (seenOffline.add(ListenStatsStore.trackKeyOf(track))) {
      offlineList.add(track);
      if (offlineList.length >= 60) break;
    }
  }

  // Discover top genre & language (weighted by play history, then library tags).
  final genreCounts = <String, int>{};
  final langCounts = <String, int>{};
  final genreDisplay = <String, String>{};
  final langDisplay = <String, String>{};
  final genreTracks = <String, Map<String, Track>>{};
  final langTracks = <String, Map<String, Track>>{};

  void recordTag(Track track, {required int weight}) {
    final tags = tagsByTrackId[track.id];
    if (tags == null) return;
    final tKey = ListenStatsStore.trackKeyOf(track);
    final g = normalizeVibeTag(tags.genre);
    if (g != null) {
      final norm = g.toLowerCase();
      genreDisplay.putIfAbsent(norm, () => _displayLabel(g));
      genreCounts[norm] = (genreCounts[norm] ?? 0) + weight;
      genreTracks.putIfAbsent(norm, () => {})[tKey] = track;
    }
    final l = normalizeVibeTag(tags.language);
    if (l != null) {
      final norm = l.toLowerCase();
      langDisplay.putIfAbsent(norm, () => _displayLabel(l));
      langCounts[norm] = (langCounts[norm] ?? 0) + weight;
      langTracks.putIfAbsent(norm, () => {})[tKey] = track;
    }
  }

  for (final (track, _) in plays) {
    recordTag(track, weight: 2);
  }
  for (final (track, _) in liked) {
    recordTag(track, weight: 1);
  }
  for (final (track, _) in offline) {
    recordTag(track, weight: 1);
  }

  String? pickTop(Map<String, int> counts) {
    if (counts.isEmpty) return null;
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.first.key;
  }

  final topGenreKey = pickTop(genreCounts);
  final topLangKey = pickTop(langCounts);

  final builtIn = <SmartPlaylist>[
    SmartPlaylist(
      id: 'builtin:most_played_month',
      kind: SmartPlaylistKind.mostPlayedMonth,
      title: 'Most Played This Month',
      subtitle: monthList.isEmpty
          ? 'Updates as you listen in the last 30 days'
          : '${_trackCountLabel(monthList.length)} · Ranked by 30-day plays',
      badgeLabel: 'AUTO · 30D',
      tracks: monthList,
      evaluatedAt: ref,
    ),
    SmartPlaylist(
      id: 'builtin:recently_liked',
      kind: SmartPlaylistKind.recentlyLiked,
      title: 'Recently Liked',
      subtitle: likedList.isEmpty
          ? 'Tap the heart on tracks to populate this list'
          : '${_trackCountLabel(likedList.length)} · Newest favorites first',
      badgeLabel: 'AUTO · LIKED',
      tracks: likedList,
      evaluatedAt: ref,
    ),
    SmartPlaylist(
      id: 'builtin:offline_ready',
      kind: SmartPlaylistKind.offlineReady,
      title: 'Offline Ready',
      subtitle: offlineList.isEmpty
          ? 'Download tracks to build an instant offline queue'
          : '${_trackCountLabel(offlineList.length)} · Saved on device',
      badgeLabel: 'AUTO · OFFLINE',
      tracks: offlineList,
      evaluatedAt: ref,
    ),
    if (topGenreKey != null && (genreTracks[topGenreKey]?.isNotEmpty ?? false))
      SmartPlaylist(
        id: 'builtin:top_genre',
        kind: SmartPlaylistKind.topGenre,
        title: '${genreDisplay[topGenreKey]} Essentials',
        subtitle:
            '${_trackCountLabel(genreTracks[topGenreKey]!.length)} · Top genre in your library',
        badgeLabel: 'AUTO · GENRE',
        tracks: genreTracks[topGenreKey]!.values.take(40).toList(),
        evaluatedAt: ref,
      ),
    if (topLangKey != null && (langTracks[topLangKey]?.isNotEmpty ?? false))
      SmartPlaylist(
        id: 'builtin:top_language',
        kind: SmartPlaylistKind.topLanguage,
        title: '${langDisplay[topLangKey]} Favorites',
        subtitle:
            '${_trackCountLabel(langTracks[topLangKey]!.length)} · Top language in your library',
        badgeLabel: 'AUTO · LANG',
        tracks: langTracks[topLangKey]!.values.take(40).toList(),
        evaluatedAt: ref,
      ),
  ];

  final custom = [
    for (final rule in customRules)
      evaluateCustomSmartRule(
        rule: rule,
        plays: plays,
        liked: liked,
        offline: offline,
        tagsByTrackId: tagsByTrackId,
        now: ref,
      ),
  ];

  final genres = genreDisplay.values.toList()..sort();
  final languages = langDisplay.values.toList()..sort();

  return SmartPlaylistsSnapshot(
    builtIn: builtIn,
    custom: custom,
    availableGenres: genres,
    availableLanguages: languages,
  );
}

/// Loads all local history, Liked playlist entries, DownloadDB tracks, and
/// saved JSON rules to evaluate live Smart Playlists.
Future<SmartPlaylistsSnapshot> loadLiveSmartPlaylists({
  DateTime? now,
}) async {
  try {
    final db = DBProvider.db;
    final isar = await db;
    final trackDao = TrackDAO(db);

    final tagsByTrackId = <String, ({String? genre, String? language})>{};
    void captureTags(TrackDB row) {
      if ((row.genre != null && row.genre!.isNotEmpty) ||
          (row.language != null && row.language!.isNotEmpty)) {
        tagsByTrackId[row.mediaId] = (
          genre: row.genre,
          language: row.language,
        );
      }
    }

    // 1. Plays
    final rawPlays = await HistoryDAO(db, trackDao).getRawHistory(limit: 0);
    final plays = <(Track, DateTime)>[];
    for (final row in rawPlays) {
      final t = row.track.value;
      if (t == null) continue;
      captureTags(t);
      plays.add((trackDBToTrack(t), row.playedAt));
    }

    // 2. Liked playlist entries
    final liked = <(Track, DateTime)>[];
    final likedPlaylist = await isar.playlistDBs
        .filter()
        .nameEqualTo(PlaylistDAO.likedPlaylist, caseSensitive: false)
        .findFirst();
    if (likedPlaylist != null) {
      final entries = await isar.playlistEntryDBs
          .filter()
          .playlistIdEqualTo(likedPlaylist.id)
          .sortByAddedAtDesc()
          .findAll();
      await Future.wait(entries.map((e) => e.track.load()));
      for (final entry in entries) {
        final t = entry.track.value;
        if (t == null) continue;
        captureTags(t);
        liked.add((trackDBToTrack(t), entry.addedAt));
      }
    }

    // 3. Offline / Downloaded tracks
    final offline = <(Track, DateTime)>[];
    final downloads = await isar.downloadDBs.where().findAll();
    if (downloads.isNotEmpty) {
      final trackRows = await isar.trackDBs
          .where()
          .anyOf(downloads.map((d) => d.mediaId).toSet(), (q, id) => q.mediaIdEqualTo(id))
          .findAll();
      final byId = {for (final r in trackRows) r.mediaId: r};
      for (final dl in downloads) {
        final t = byId[dl.mediaId];
        if (t == null) continue;
        captureTags(t);
        offline.add((
          trackDBToTrack(t),
          dl.lastDownloaded ?? DateTime.fromMillisecondsSinceEpoch(0),
        ));
      }
    }

    // 4. Custom JSON rules
    final rules = await SmartPlaylistsStore.loadRules();

    return evaluateSmartPlaylists(
      plays: plays,
      liked: liked,
      offline: offline,
      tagsByTrackId: tagsByTrackId,
      customRules: rules,
      now: now,
    );
  } catch (e, stack) {
    log(
      'Failed to load smart playlists: $e',
      name: 'SmartPlaylists',
      stackTrace: stack,
    );
    rethrow;
  }
}
