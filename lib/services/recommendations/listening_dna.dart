import 'dart:math' as math;

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:flutter/foundation.dart';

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
  final String name;
  final int plays;
  final String artworkUrl;
  final String fallbackArtworkUrl;
  final DateTime lastPlayedAt;

  const ListeningDnaArtist({
    required this.name,
    required this.plays,
    required this.artworkUrl,
    required this.fallbackArtworkUrl,
    required this.lastPlayedAt,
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

/// Pure local listening report shown in the **Listening DNA** card at the top
/// of Settings. All four sections derive from the exact same play history.
@immutable
class ListeningDna {
  /// Bumped whenever [RecentlyPlayedTracker] writes a new play to local DB so
  /// the Settings Listening DNA card updates without polling.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  final int totalPlays;
  final int favoriteCount;
  final int streakDays;
  final int bestStreakDays;
  final List<ListeningDnaDay> lastSevenDays;
  final int distinctArtistCount;
  final int firstPlays;
  final int returningPlays;
  final int discoveryPercent; // Distinct artist first plays / total plays
  final DnaMoodWindow topMood;
  final List<int> windowCounts; // [5-12, 12-18, 18-22, 22-5]
  final List<double> windowShares; // [5-12, 12-18, 18-22, 22-5], sum ≈ 1
  final List<ListeningDnaArtist> topArtists;
  final bool isDemo;

  const ListeningDna({
    required this.totalPlays,
    required this.favoriteCount,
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
    required this.topArtists,
    this.isDemo = false,
  });

  bool get isEmpty => totalPlays == 0;
  String get moodHeadline => topMood.headline;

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
  static ListeningDna compute({
    required List<(Track, DateTime)> plays,
    required int favoriteCount,
    DateTime? now,
    bool isDemo = false,
  }) {
    final ref = (now ?? DateTime.now()).toLocal();
    final today = DateTime(ref.year, ref.month, ref.day);

    if (plays.isEmpty) {
      return ListeningDna(
        totalPlays: 0,
        favoriteCount: favoriteCount,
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
        topArtists: const [],
        isDemo: isDemo,
      );
    }

    final bucketCounts = [0, 0, 0, 0];
    final bucketLatest = List<DateTime?>.filled(4, null);
    final artistCounts = <String, int>{};
    final artistDisplay = <String, String>{};
    final artistLatest = <String, DateTime>{};
    final artistArt = <String, (String low, String high, DateTime at)>{};
    final activeDays = <DateTime>{};

    for (final (track, rawTime) in plays) {
      final time = rawTime.toLocal();
      final bucket = DnaMoodWindow.of(time).index;
      bucketCounts[bucket]++;
      final prevBucketTime = bucketLatest[bucket];
      if (prevBucketTime == null || time.isAfter(prevBucketTime)) {
        bucketLatest[bucket] = time;
      }

      activeDays.add(DateTime(time.year, time.month, time.day));

      final artistRaw =
          track.artists.isEmpty ? '' : track.artists.first.name.trim();
      final norm =
          artistRaw.isEmpty ? 'track:${track.id}' : artistRaw.toLowerCase();
      if (artistRaw.isNotEmpty) {
        artistDisplay.putIfAbsent(norm, () => artistRaw);
      } else {
        artistDisplay.putIfAbsent(norm, () => 'Unknown artist');
      }

      artistCounts[norm] = (artistCounts[norm] ?? 0) + 1;
      final prevArtistTime = artistLatest[norm];
      if (prevArtistTime == null || time.isAfter(prevArtistTime)) {
        artistLatest[norm] = time;
      }

      final url = track.thumbnail.url;
      final low = track.thumbnail.urlLow ?? url;
      if (url.isNotEmpty || low.isNotEmpty) {
        final existing = artistArt[norm];
        if (existing == null || time.isAfter(existing.$3)) {
          artistArt[norm] = (low, url, time);
        }
      }
    }

    final total = plays.length;
    final shares = bucketCounts.map((c) => c / total).toList(growable: false);

    // Most-played window wins; ties break in favor of the more recent play.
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

    // Current streak remains active if yesterday had a play.
    var cursor = activeDays.contains(today)
        ? today
        : today.subtract(const Duration(days: 1));
    var currentStreak = 0;
    while (activeDays.contains(cursor)) {
      currentStreak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }

    // Personal best streak across all calendar days in history.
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

    // Top 3 artists ranked by play count, ties broken by recency.
    final rankedEntries = artistCounts.entries.toList()
      ..sort((a, b) {
        final byPlays = b.value.compareTo(a.value);
        if (byPlays != 0) return byPlays;
        final atA = artistLatest[a.key]!;
        final atB = artistLatest[b.key]!;
        return atB.compareTo(atA);
      });

    final topArtists = [
      for (final e in rankedEntries.take(3))
        ListeningDnaArtist(
          name: artistDisplay[e.key]!,
          plays: e.value,
          artworkUrl: artistArt[e.key]?.$1 ?? '',
          fallbackArtworkUrl: artistArt[e.key]?.$2 ?? '',
          lastPlayedAt: artistLatest[e.key]!,
        ),
    ];

    // Discovery = first plays of distinct artists / total plays.
    final firstPlays = artistCounts.length;
    final returningPlays = math.max(0, total - firstPlays);
    final discoveryPct =
        ((firstPlays / math.max(1, total)) * 100).round().clamp(0, 100);

    return ListeningDna(
      totalPlays: total,
      favoriteCount: favoriteCount,
      streakDays: currentStreak,
      bestStreakDays: bestStreak,
      lastSevenDays: _buildSevenDays(today, activeDays),
      distinctArtistCount: firstPlays,
      firstPlays: firstPlays,
      returningPlays: returningPlays,
      discoveryPercent: discoveryPct,
      topMood: DnaMoodWindow.values[bestIdx],
      windowCounts: bucketCounts,
      windowShares: shares,
      topArtists: topArtists,
      isDemo: isDemo,
    );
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

/// Loads local Listening DNA from Isar (zero network calls). Falls back to
/// clearly labeled [ListeningDna.demo] only when no local plays exist yet.
Future<ListeningDna> loadListeningDna() async {
  try {
    final db = DBProvider.db;
    final tracks = TrackDAO(db);
    final lists = PlaylistDAO(db, tracks);
    final rows = await HistoryDAO(db, tracks).getRawHistory(limit: 400);
    final liked = await lists.getPlaylistByName(PlaylistDAO.likedPlaylist);
    final favs = liked == null
        ? 0
        : (await lists.loadTracksPage(liked.id, offset: 0, limit: 500)).length;
    final plays = [
      for (final row in rows)
        if (row.track.value != null)
          (trackDBToTrack(row.track.value!), row.playedAt),
    ];
    if (plays.isEmpty) {
      return ListeningDna.demo();
    }
    return ListeningDna.compute(
      plays: plays,
      favoriteCount: favs,
    );
  } catch (_) {
    return ListeningDna.demo();
  }
}
