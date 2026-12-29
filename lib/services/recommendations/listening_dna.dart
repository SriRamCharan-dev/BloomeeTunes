import 'dart:math' as math;

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:Bloomee/services/recommendations/local_vibe_shelves.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:flutter/foundation.dart';

/// Time-range filter pills shared across the Listening DNA card and Wrapped deck.
enum DnaTimeRange {
  week('7D', 'Last 7 days'),
  month('30D', 'Last 30 days'),
  year('Year', 'Last 365 days'),
  allTime('All Time', 'All retained history');

  final String pillLabel;
  final String fullLabel;

  const DnaTimeRange(this.pillLabel, this.fullLabel);

  DateTime? cutoffFrom(DateTime now) {
    final local = now.toLocal();
    final startOfToday = DateTime(local.year, local.month, local.day);
    return switch (this) {
      DnaTimeRange.week => startOfToday.subtract(const Duration(days: 6)),
      DnaTimeRange.month => startOfToday.subtract(const Duration(days: 29)),
      DnaTimeRange.year => startOfToday.subtract(const Duration(days: 364)),
      DnaTimeRange.allTime => null,
    };
  }
}

/// Four local-time windows used for the Listening DNA mood report.
enum DnaMoodWindow {
  morning('Morning', 'Morning Starter', '5 AM–noon', '5–12'),
  afternoon('Afternoon', 'Afternoon Drifter', 'noon–6 PM', '12–6'),
  evening('Evening', 'Evening Groover', '6–10 PM', '6–10'),
  night('Late night', 'Late Night Listener', '10 PM–5 AM', '10–5');

  final String shortLabel;
  final String headline;
  final String rangeLabel;
  final String compactRange;

  const DnaMoodWindow(
    this.shortLabel,
    this.headline,
    this.rangeLabel,
    this.compactRange,
  );

  static DnaMoodWindow of(DateTime time) {
    final h = time.hour;
    if (h >= 5 && h < 12) return DnaMoodWindow.morning;
    if (h >= 12 && h < 18) return DnaMoodWindow.afternoon;
    if (h >= 18 && h < 22) return DnaMoodWindow.evening;
    return DnaMoodWindow.night;
  }
}

/// Ranked artist entry computed purely from play counts (never likes).
@immutable
class ListeningDnaArtist {
  final String id;
  final String name;
  final int plays;
  final int trackedMs;
  final String artworkUrl;
  final String fallbackArtworkUrl;
  final DateTime lastPlayedAt;

  const ListeningDnaArtist({
    this.id = '',
    required this.name,
    required this.plays,
    this.trackedMs = 0,
    required this.artworkUrl,
    required this.fallbackArtworkUrl,
    required this.lastPlayedAt,
  });

  int get trackedMinutes => (trackedMs / 60000).round();
}

/// Ranked track entry with optional tracked duration.
@immutable
class ListeningDnaTrack {
  final Track track;
  final int plays;
  final int trackedMs;
  final DateTime lastPlayedAt;

  const ListeningDnaTrack({
    required this.track,
    required this.plays,
    this.trackedMs = 0,
    required this.lastPlayedAt,
  });

  int get trackedMinutes => (trackedMs / 60000).round();
}

/// Most-replayed single track plus its highest-volume calendar day.
@immutable
class ListeningDnaObsession {
  final Track track;
  final int plays;
  final DateTime peakDay;
  final int peakDayPlays;

  const ListeningDnaObsession({
    required this.track,
    required this.plays,
    required this.peakDay,
    required this.peakDayPlays,
  });
}

/// Ranked album entry derived from play history metadata.
@immutable
class ListeningDnaAlbum {
  final String title;
  final String artist;
  final int plays;
  final String artworkUrl;
  final String fallbackArtworkUrl;

  const ListeningDnaAlbum({
    required this.title,
    required this.artist,
    required this.plays,
    required this.artworkUrl,
    required this.fallbackArtworkUrl,
  });
}

/// Calendar day with the highest play count in the active window.
@immutable
class ListeningDnaBiggestDay {
  final DateTime date;
  final int plays;
  final int trackedMs;

  const ListeningDnaBiggestDay({
    required this.date,
    required this.plays,
    this.trackedMs = 0,
  });

  int get trackedMinutes => (trackedMs / 60000).round();
}

/// Normalized genre or language tag cluster for the Sound Palette card.
@immutable
class ListeningDnaTag {
  final String label;
  final int count;
  final double share;

  const ListeningDnaTag({
    required this.label,
    required this.count,
    required this.share,
  });
}

/// One tile in the seven-day streak strip ending at today.
@immutable
class ListeningDnaDay {
  final DateTime date;
  final String label;
  final bool listened;
  final bool isToday;

  const ListeningDnaDay({
    required this.date,
    required this.label,
    required this.listened,
    required this.isToday,
  });
}

/// Pure local listening report powering both the compact **Listening DNA**
/// Settings card and the full-screen **Wrapped Story Deck**.
@immutable
class ListeningDna {
  /// Bumped whenever [RecentlyPlayedTracker] writes a new play to local DB so
  /// listeners update immediately without polling.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  final DnaTimeRange range;
  final int totalPlays;
  final int distinctTrackCount;
  final int favoriteCount;
  final int trackedMs;
  final DateTime? trackedSince;
  final int completedPlays;
  final int streakDays;
  final int bestStreakDays;
  final List<ListeningDnaDay> lastSevenDays;
  final int distinctArtistCount;
  final int firstPlays;
  final int returningPlays;
  final int discoveryPercent;
  final DnaMoodWindow topMood;
  final List<int> windowCounts; // [5-12, 12-18, 18-22, 22-5]
  final List<double> windowShares; // [5-12, 12-18, 18-22, 22-5], sum ≈ 1
  final int peakHour; // 0..23
  final List<int> hourlyCounts; // length 24
  final double weekendShare; // 0..1
  /// Top 3 artists (kept capped at 3 for compact card & test compatibility).
  final List<ListeningDnaArtist> topArtists;
  /// Full top 5 artists for Wrapped Card 4.
  final List<ListeningDnaArtist> topArtistsRanked;
  /// #1 Artist Loyalty Share (0..100).
  final int topArtistSharePercent;
  final List<ListeningDnaTrack> topTracks;
  final ListeningDnaObsession? obsessionTrack;
  final List<ListeningDnaAlbum> topAlbums;
  final ListeningDnaBiggestDay? biggestDay;
  final int fastSkipCount;
  final int? stickRatePercent;
  final List<ListeningDnaTag> topGenres;
  final List<ListeningDnaTag> topLanguages;
  final String personaTitle;
  final String personaSubtitle;
  final DateTime? firstPlayDate;
  final DateTime? lastPlayDate;
  final bool isDemo;

  const ListeningDna({
    this.range = DnaTimeRange.allTime,
    required this.totalPlays,
    this.distinctTrackCount = 0,
    required this.favoriteCount,
    this.trackedMs = 0,
    this.trackedSince,
    this.completedPlays = 0,
    required this.streakDays,
    required this.bestStreakDays,
    required this.lastSevenDays,
    required this.distinctArtistCount,
    required this.firstPlays,
    required this.returningPlays,
    required this.discoveryPercent,
    required this.topMood,
    required this.windowCounts,
    required this.windowShares,
    this.peakHour = 0,
    this.hourlyCounts = const [],
    this.weekendShare = 0,
    required this.topArtists,
    this.topArtistsRanked = const [],
    this.topArtistSharePercent = 0,
    this.topTracks = const [],
    this.obsessionTrack,
    this.topAlbums = const [],
    this.biggestDay,
    this.fastSkipCount = 0,
    this.stickRatePercent,
    this.topGenres = const [],
    this.topLanguages = const [],
    this.personaTitle = '',
    this.personaSubtitle = '',
    this.firstPlayDate,
    this.lastPlayDate,
    this.isDemo = false,
  });

  bool get isEmpty => totalPlays == 0;
  String get moodHeadline => topMood.headline;
  int get trackedMinutes => (trackedMs / 60000).round();

  static const _weekdayLetters = <int, String>{
    DateTime.monday: 'M',
    DateTime.tuesday: 'T',
    DateTime.wednesday: 'W',
    DateTime.thursday: 'T',
    DateTime.friday: 'F',
    DateTime.saturday: 'S',
    DateTime.sunday: 'S',
  };

  /// Computes Listening DNA purely from `(track, localTimestamp)` play entries.
  ///
  /// When [allTimePlays] is supplied alongside a bounded [range], discovery is
  /// computed against each artist's true earliest play across all retained
  /// history rather than only the sliced window.
  static ListeningDna compute({
    required List<(Track, DateTime)> plays,
    required int favoriteCount,
    DateTime? now,
    DnaTimeRange range = DnaTimeRange.allTime,
    List<(Track, DateTime)>? allTimePlays,
    ListenStatsSnapshot stats = ListenStatsSnapshot.empty,
    List<(Track, DateTime)> skips = const [],
    Map<String, String?> genreByTrackId = const {},
    Map<String, String?> languageByTrackId = const {},
    bool isDemo = false,
  }) {
    final ref = (now ?? DateTime.now()).toLocal();
    final today = DateTime(ref.year, ref.month, ref.day);
    final cutoff = range.cutoffFrom(ref);

    final filteredPlays = cutoff == null
        ? plays
        : [
            for (final p in plays)
              if (!p.$2.toLocal().isBefore(cutoff)) p,
          ];
    final filteredSkips = cutoff == null
        ? skips
        : [
            for (final s in skips)
              if (!s.$2.toLocal().isBefore(cutoff)) s,
          ];

    final fastSkipCount = filteredSkips.length;

    if (filteredPlays.isEmpty) {
      final stickRate = fastSkipCount > 0 ? 0 : null;
      return ListeningDna(
        range: range,
        totalPlays: 0,
        favoriteCount: favoriteCount,
        trackedMs: stats.totalListenedMsSince(cutoff),
        trackedSince: stats.trackedSince,
        completedPlays: stats.completedPlaysSince(cutoff),
        streakDays: 0,
        bestStreakDays: 0,
        lastSevenDays: _buildSevenDays(today, const {}),
        distinctArtistCount: 0,
        firstPlays: 0,
        returningPlays: 0,
        discoveryPercent: 0,
        topMood: DnaMoodWindow.of(ref),
        windowCounts: const [0, 0, 0, 0],
        windowShares: const [0, 0, 0, 0],
        peakHour: ref.hour,
        hourlyCounts: List<int>.filled(24, 0),
        topArtists: const [],
        topArtistsRanked: const [],
        fastSkipCount: fastSkipCount,
        stickRatePercent: stickRate,
        personaTitle: 'Fresh Canvas',
        personaSubtitle: 'Play a few tracks to reveal your sound.',
        isDemo: isDemo,
      );
    }

    // Track true earliest artist appearance across full retained history.
    final globalArtistFirstSeen = <String, DateTime>{};
    if (allTimePlays != null && cutoff != null) {
      for (final (track, rawTime) in allTimePlays) {
        final time = rawTime.toLocal();
        for (final norm in _creditedArtistKeys(track)) {
          final prev = globalArtistFirstSeen[norm];
          if (prev == null || time.isBefore(prev)) {
            globalArtistFirstSeen[norm] = time;
          }
        }
      }
    }

    final bucketCounts = [0, 0, 0, 0];
    final bucketLatest = List<DateTime?>.filled(4, null);
    final hourlyCounts = List<int>.filled(24, 0);
    var weekendPlays = 0;

    final artistCounts = <String, int>{};
    final artistIds = <String, String>{};
    final artistDisplay = <String, String>{};
    final artistLatest = <String, DateTime>{};
    final artistArt = <String, (String low, String high, DateTime at)>{};

    final trackCounts = <String, int>{};
    final trackObjs = <String, Track>{};
    final trackLatest = <String, DateTime>{};
    final trackDaily = <String, Map<DateTime, int>>{};

    final albumCounts = <String, int>{};
    final albumMeta = <String, (String title, String artist, String art, String fb)>{};

    final genreCounts = <String, (String label, int count)>{};
    final langCounts = <String, (String label, int count)>{};

    final dayCounts = <DateTime, int>{};
    DateTime? firstPlayDate;
    DateTime? lastPlayDate;

    for (final (track, rawTime) in filteredPlays) {
      final time = rawTime.toLocal();
      if (firstPlayDate == null || time.isBefore(firstPlayDate)) {
        firstPlayDate = time;
      }
      if (lastPlayDate == null || time.isAfter(lastPlayDate)) {
        lastPlayDate = time;
      }

      final bucket = DnaMoodWindow.of(time).index;
      bucketCounts[bucket]++;
      final prevBucketTime = bucketLatest[bucket];
      if (prevBucketTime == null || time.isAfter(prevBucketTime)) {
        bucketLatest[bucket] = time;
      }

      hourlyCounts[time.hour]++;
      if (time.weekday == DateTime.saturday ||
          time.weekday == DateTime.sunday) {
        weekendPlays++;
      }

      final day = DateTime(time.year, time.month, time.day);
      dayCounts[day] = (dayCounts[day] ?? 0) + 1;

      // Multi-artist credit counting (deduplicated within a single play).
      final seenPlayArtists = <String>{};
      if (track.artists.isEmpty) {
        final norm = 'track:${track.id}';
        seenPlayArtists.add(norm);
        artistDisplay.putIfAbsent(norm, () => 'Unknown artist');
        artistCounts[norm] = (artistCounts[norm] ?? 0) + 1;
        final prevArtistTime = artistLatest[norm];
        if (prevArtistTime == null || time.isAfter(prevArtistTime)) {
          artistLatest[norm] = time;
        }
        _updateArtistArt(artistArt, norm, track, time);
      } else {
        for (final a in track.artists) {
          final rawName = a.name.trim();
          final norm = rawName.isEmpty ? 'track:${track.id}' : rawName.toLowerCase();
          if (!seenPlayArtists.add(norm)) continue;
          artistDisplay.putIfAbsent(
            norm,
            () => rawName.isEmpty ? 'Unknown artist' : rawName,
          );
          if (a.id.isNotEmpty) {
            artistIds.putIfAbsent(norm, () => a.id);
          }
          artistCounts[norm] = (artistCounts[norm] ?? 0) + 1;
          final prevArtistTime = artistLatest[norm];
          if (prevArtistTime == null || time.isAfter(prevArtistTime)) {
            artistLatest[norm] = time;
          }
          _updateArtistArt(artistArt, norm, track, time);
        }
      }

      // Track ranking & daily obsession tracking.
      final tKey = ListenStatsStore.trackKeyOf(track);
      trackCounts[tKey] = (trackCounts[tKey] ?? 0) + 1;
      trackObjs.putIfAbsent(tKey, () => track);
      final prevTrackTime = trackLatest[tKey];
      if (prevTrackTime == null || time.isAfter(prevTrackTime)) {
        trackLatest[tKey] = time;
        trackObjs[tKey] = track;
      }
      final perDay = trackDaily.putIfAbsent(tKey, () => {});
      perDay[day] = (perDay[day] ?? 0) + 1;

      // Album ranking.
      final albumTitle = track.album?.title.trim() ?? '';
      if (albumTitle.isNotEmpty) {
        final albumArtist = track.artists.isNotEmpty
            ? track.artists.first.name.trim()
            : '';
        final aKey = '${albumTitle.toLowerCase()}|${albumArtist.toLowerCase()}';
        albumCounts[aKey] = (albumCounts[aKey] ?? 0) + 1;
        albumMeta.putIfAbsent(
          aKey,
          () => (
            albumTitle,
            albumArtist,
            track.thumbnail.url,
            track.thumbnail.urlLow ?? track.thumbnail.url,
          ),
        );
      }

      // Genre & language tags.
      final gNorm = normalizeVibeTag(genreByTrackId[track.id]);
      if (gNorm != null) {
        final gk = gNorm.toLowerCase();
        final prev = genreCounts[gk];
        genreCounts[gk] = (
          prev?.$1 ?? _titleCaseTag(gNorm),
          (prev?.$2 ?? 0) + 1,
        );
      }
      final lNorm = normalizeVibeTag(languageByTrackId[track.id]);
      if (lNorm != null) {
        final lk = lNorm.toLowerCase();
        final prev = langCounts[lk];
        langCounts[lk] = (
          prev?.$1 ?? _titleCaseTag(lNorm),
          (prev?.$2 ?? 0) + 1,
        );
      }
    }

    final total = filteredPlays.length;
    final shares = bucketCounts.map((c) => c / total).toList(growable: false);

    // Most-played mood window wins; ties break in favor of the more recent play.
    var bestIdx = 0;
    for (var i = 1; i < 4; i++) {
      if (bucketCounts[i] > bucketCounts[bestIdx]) {
        bestIdx = i;
      } else if (bucketCounts[i] == bucketCounts[bestIdx] &&
          bucketCounts[i] > 0) {
        final a = bucketLatest[i];
        final b = bucketLatest[bestIdx];
        if (a != null && (b == null || a.isAfter(b))) {
          bestIdx = i;
        }
      }
    }

    var peakHour = 0;
    for (var h = 1; h < 24; h++) {
      if (hourlyCounts[h] > hourlyCounts[peakHour]) {
        peakHour = h;
      }
    }

    // Current & best streaks across calendar days in active plays.
    final activeDays = dayCounts.keys.toSet();
    var cursor = activeDays.contains(today)
        ? today
        : today.subtract(const Duration(days: 1));
    var currentStreak = 0;
    while (activeDays.contains(cursor)) {
      currentStreak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }

    final sortedDays = activeDays.toList()..sort();
    var bestStreak = 0;
    var run = 0;
    DateTime? prevDay;
    for (final day in sortedDays) {
      if (prevDay != null &&
          DateTime(prevDay.year, prevDay.month, prevDay.day + 1) == day) {
        run++;
      } else {
        run = 1;
      }
      if (run > bestStreak) bestStreak = run;
      prevDay = day;
    }

    // Biggest listening day.
    ListeningDnaBiggestDay? biggestDay;
    if (dayCounts.isNotEmpty) {
      final bestDayEntries = dayCounts.entries.toList()
        ..sort((a, b) {
          final byPlays = b.value.compareTo(a.value);
          return byPlays != 0 ? byPlays : b.key.compareTo(a.key);
        });
      final top = bestDayEntries.first;
      biggestDay = ListeningDnaBiggestDay(
        date: top.key,
        plays: top.value,
        trackedMs: stats.dayListenedMs(top.key),
      );
    }

    // Artists ranked by play count, ties broken by recency.
    final rankedEntries = artistCounts.entries.toList()
      ..sort((a, b) {
        final byPlays = b.value.compareTo(a.value);
        if (byPlays != 0) return byPlays;
        final atA = artistLatest[a.key]!;
        final atB = artistLatest[b.key]!;
        return atB.compareTo(atA);
      });

    final rankedArtists = [
      for (final e in rankedEntries.take(5))
        ListeningDnaArtist(
          id: artistIds[e.key] ?? '',
          name: artistDisplay[e.key]!,
          plays: e.value,
          trackedMs: stats.artistMsSince(e.key, cutoff),
          artworkUrl: artistArt[e.key]?.$1 ?? '',
          fallbackArtworkUrl: artistArt[e.key]?.$2 ?? '',
          lastPlayedAt: artistLatest[e.key]!,
        ),
    ];
    final topArtists = rankedArtists.take(3).toList(growable: false);
    final topArtistSharePercent = rankedArtists.isEmpty
        ? 0
        : ((rankedArtists.first.plays / total) * 100).round().clamp(0, 100);

    // Tracks ranked by plays, ties broken by recency.
    final rankedTracks = trackCounts.entries.toList()
      ..sort((a, b) {
        final byPlays = b.value.compareTo(a.value);
        if (byPlays != 0) return byPlays;
        return trackLatest[b.key]!.compareTo(trackLatest[a.key]!);
      });
    final topTracks = [
      for (final e in rankedTracks.take(5))
        ListeningDnaTrack(
          track: trackObjs[e.key]!,
          plays: e.value,
          trackedMs: stats.trackMsSince(e.key, cutoff),
          lastPlayedAt: trackLatest[e.key]!,
        ),
    ];

    // Single-Track Obsession (requires at least 2 plays of the lead track).
    ListeningDnaObsession? obsession;
    if (topTracks.isNotEmpty && topTracks.first.plays >= 2) {
      final leadKey = ListenStatsStore.trackKeyOf(topTracks.first.track);
      final dayMap = trackDaily[leadKey] ?? const {};
      DateTime peakDay = topTracks.first.lastPlayedAt;
      var peakDayPlays = 0;
      for (final entry in dayMap.entries) {
        if (entry.value > peakDayPlays ||
            (entry.value == peakDayPlays && entry.key.isAfter(peakDay))) {
          peakDay = entry.key;
          peakDayPlays = entry.value;
        }
      }
      obsession = ListeningDnaObsession(
        track: topTracks.first.track,
        plays: topTracks.first.plays,
        peakDay: peakDay,
        peakDayPlays: peakDayPlays,
      );
    }

    // Albums ranked by plays.
    final rankedAlbums = albumCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topAlbums = [
      for (final e in rankedAlbums.take(3))
        () {
          final m = albumMeta[e.key]!;
          return ListeningDnaAlbum(
            title: m.$1,
            artist: m.$2,
            plays: e.value,
            artworkUrl: m.$3,
            fallbackArtworkUrl: m.$4,
          );
        }(),
    ];

    // Discovery ratio: artist-first plays using full retained history when given.
    final distinctArtists = artistCounts.length;
    final int firstPlays;
    if (allTimePlays != null && cutoff != null) {
      firstPlays = artistCounts.keys.where((artist) {
        final earliest = globalArtistFirstSeen[artist];
        return earliest != null && !earliest.isBefore(cutoff);
      }).length;
    } else {
      firstPlays = distinctArtists;
    }
    final returningPlays = math.max(0, total - firstPlays);
    final discoveryPct =
        ((firstPlays / math.max(1, total)) * 100).round().clamp(0, 100);

    final stickRatePercent = ((total / (total + fastSkipCount)) * 100)
        .round()
        .clamp(0, 100);

    final topGenres = _buildTags(genreCounts, total);
    final topLanguages = _buildTags(langCounts, total);

    final weekendShare = weekendPlays / total;
    final topMood = DnaMoodWindow.values[bestIdx];
    final (personaTitle, personaSubtitle) = _buildPersona(
      topMood: topMood,
      discoveryPct: discoveryPct,
      topArtistSharePct: topArtistSharePercent,
      weekendShare: weekendShare,
      streakDays: currentStreak,
      topArtistName: topArtists.isNotEmpty ? topArtists.first.name : '',
    );

    return ListeningDna(
      range: range,
      totalPlays: total,
      distinctTrackCount: trackCounts.length,
      favoriteCount: favoriteCount,
      trackedMs: stats.totalListenedMsSince(cutoff),
      trackedSince: stats.trackedSince,
      completedPlays: stats.completedPlaysSince(cutoff),
      streakDays: currentStreak,
      bestStreakDays: bestStreak,
      lastSevenDays: _buildSevenDays(today, activeDays),
      distinctArtistCount: distinctArtists,
      firstPlays: firstPlays,
      returningPlays: returningPlays,
      discoveryPercent: discoveryPct,
      topMood: topMood,
      windowCounts: bucketCounts,
      windowShares: shares,
      peakHour: peakHour,
      hourlyCounts: hourlyCounts,
      weekendShare: weekendShare,
      topArtists: topArtists,
      topArtistsRanked: rankedArtists,
      topArtistSharePercent: topArtistSharePercent,
      topTracks: topTracks,
      obsessionTrack: obsession,
      topAlbums: topAlbums,
      biggestDay: biggestDay,
      fastSkipCount: fastSkipCount,
      stickRatePercent: stickRatePercent,
      topGenres: topGenres,
      topLanguages: topLanguages,
      personaTitle: personaTitle,
      personaSubtitle: personaSubtitle,
      firstPlayDate: firstPlayDate,
      lastPlayDate: lastPlayDate,
      isDemo: isDemo,
    );
  }

  static Set<String> _creditedArtistKeys(Track track) {
    if (track.artists.isEmpty) return {'track:${track.id}'};
    return {
      for (final a in track.artists)
        if (a.name.trim().isNotEmpty) a.name.trim().toLowerCase(),
    };
  }

  static void _updateArtistArt(
    Map<String, (String, String, DateTime)> artistArt,
    String norm,
    Track track,
    DateTime time,
  ) {
    final url = track.thumbnail.url;
    final low = track.thumbnail.urlLow ?? url;
    if (url.isNotEmpty || low.isNotEmpty) {
      final existing = artistArt[norm];
      if (existing == null || time.isAfter(existing.$3)) {
        artistArt[norm] = (low, url, time);
      }
    }
  }

  static List<ListeningDnaTag> _buildTags(
    Map<String, (String label, int count)> counts,
    int totalPlays,
  ) {
    final entries = counts.values.where((v) => v.$2 >= 2).toList()
      ..sort((a, b) {
        final byCount = b.$2.compareTo(a.$2);
        return byCount != 0 ? byCount : a.$1.compareTo(b.$1);
      });
    return [
      for (final e in entries.take(6))
        ListeningDnaTag(
          label: e.$1,
          count: e.$2,
          share: (e.$2 / math.max(1, totalPlays)).clamp(0.0, 1.0),
        ),
    ];
  }

  static String _titleCaseTag(String raw) => raw
      .split(' ')
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');

  static (String, String) _buildPersona({
    required DnaMoodWindow topMood,
    required int discoveryPct,
    required int topArtistSharePct,
    required double weekendShare,
    required int streakDays,
    required String topArtistName,
  }) {
    if (discoveryPct >= 55) {
      return (
        'Sound Explorer',
        'Constantly branching into new artists across every session.',
      );
    }
    if (topArtistSharePct >= 40 && topArtistName.isNotEmpty) {
      return (
        'Loyal Superfan',
        '$topArtistName defined $topArtistSharePct% of your recent plays.',
      );
    }
    if (streakDays >= 7) {
      return (
        'Daily Ritualist',
        'A $streakDays-day streak keeps your rotation flowing daily.',
      );
    }
    if (weekendShare >= 0.55) {
      return (
        'Weekend Curator',
        'Most of your soundtrack comes alive on Saturdays and Sundays.',
      );
    }
    return switch (topMood) {
      DnaMoodWindow.morning => (
          'Morning Starter',
          'You set the tone early between 5 AM and noon.',
        ),
      DnaMoodWindow.afternoon => (
          'Afternoon Drifter',
          'Your peak soundtrack flows through midday hours.',
        ),
      DnaMoodWindow.evening => (
          'Evening Groover',
          'Golden-hour sessions carry your highest energy.',
        ),
      DnaMoodWindow.night => (
          'Late Night Listener',
          'Most of your listening unfolds after 10 PM.',
        ),
    };
  }

  static List<ListeningDnaDay> _buildSevenDays(
    DateTime today,
    Set<DateTime> activeDays,
  ) {
    return [
      for (var offset = 6; offset >= 0; offset--)
        () {
          final day = DateTime(today.year, today.month, today.day - offset);
          return ListeningDnaDay(
            date: day,
            label: _weekdayLetters[day.weekday] ?? '',
            listened: activeDays.contains(day),
            isToday: offset == 0,
          );
        }(),
    ];
  }

  /// Clearly labeled sample history shown only before real plays exist:
  /// 13 plays across 4 artists → 31% discovery (4 first, 9 returning),
  /// 4-day current streak, 5-day best, Late Night mood window winner.
  static ListeningDna demo({DateTime? now}) {
    final ref = (now ?? DateTime.now()).toLocal();
    DateTime at(int daysAgo, int hour, int minute) =>
        DateTime(ref.year, ref.month, ref.day - daysAgo, hour, minute);

    Track track(String id, String title, String artist) => Track(
          id: 'demo::$id',
          title: title,
          artists: [ArtistSummary(id: 'demo::$artist', name: artist)],
          thumbnail: const Artwork(url: '', layout: ImageLayout.square),
          isExplicit: false,
        );

    final soft1 = track('ss1', 'Evergreen', 'Soft Signal');
    final soft2 = track('ss2', 'Quiet Orbit', 'Soft Signal');
    final lunar1 = track('ls1', 'Eclipse Theory', 'Lunar Static');
    final lunar2 = track('ls2', 'After Midnight', 'Lunar Static');
    final harbor1 = track('gh1', 'Liquid State', 'Glass Harbor');
    final velvet1 = track('ve1', 'Red Horizon', 'Velvet Echo');

    return ListeningDna.compute(
      plays: [
        (soft1, at(10, 22, 30)),
        (lunar1, at(9, 23, 10)),
        (velvet1, at(8, 9, 20)),
        (harbor1, at(7, 14, 15)),
        (soft2, at(6, 21, 0)),
        (lunar2, at(3, 20, 15)),
        (soft1, at(3, 23, 5)),
        (velvet1, at(2, 19, 30)),
        (lunar1, at(2, 22, 40)),
        (soft2, at(1, 15, 0)),
        (lunar2, at(1, 19, 45)),
        (soft1, at(0, 22, 15)),
        (harbor1, at(0, 23, 0)),
      ],
      favoriteCount: 0,
      now: ref,
      isDemo: true,
    );
  }
}

/// Loads local Listening DNA across full retained history (`limit: 0`) and
/// surfaces DB failures instead of silently masking them as demo data.
Future<ListeningDna> loadListeningDnaStrict({
  DnaTimeRange range = DnaTimeRange.allTime,
  DateTime? now,
}) async {
  final db = DBProvider.db;
  final tracks = TrackDAO(db);
  final lists = PlaylistDAO(db, tracks);
  final rows = await HistoryDAO(db, tracks).getRawHistory(limit: 0);
  final liked = await lists.getPlaylistByName(PlaylistDAO.likedPlaylist);
  final favs = liked == null
      ? 0
      : (await lists.loadTracksPage(liked.id, offset: 0, limit: 1000)).length;

  final plays = <(Track, DateTime)>[];
  final genreMap = <String, String?>{};
  final langMap = <String, String?>{};
  for (final row in rows) {
    final tdb = row.track.value;
    if (tdb == null) continue;
    final t = trackDBToTrack(tdb);
    plays.add((t, row.playedAt));
    if (tdb.genre != null) genreMap[t.id] = tdb.genre;
    if (tdb.language != null) langMap[t.id] = tdb.language;
  }

  final stats = await ListenStatsStore.load();
  final skips = await SkipFeedbackStore.load();

  if (plays.isEmpty) {
    return ListeningDna.demo(now: now);
  }

  return ListeningDna.compute(
    plays: plays,
    allTimePlays: plays,
    favoriteCount: favs,
    range: range,
    stats: stats,
    skips: skips,
    genreByTrackId: genreMap,
    languageByTrackId: langMap,
    now: now,
  );
}

/// Backward-compatible wrapper returning sample demo data if history is empty
/// or unreadable.
Future<ListeningDna> loadListeningDna({
  DnaTimeRange range = DnaTimeRange.allTime,
}) async {
  try {
    return await loadListeningDnaStrict(range: range);
  } catch (_) {
    return ListeningDna.demo();
  }
}
