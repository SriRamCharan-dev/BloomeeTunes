import 'dart:math' as math;

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:Bloomee/services/recommendations/taste.dart';

/// Pure local listening analytics shown in the **Listening DNA** glass card.
class ListeningDna {
  final int totalPlays;
  final int favoriteCount;
  final int streakDays;
  final int discoveryPercent; // Unique tracks / total plays in recent window
  final DayPart topMood;
  final List<double> dayPartShares; // [morning, afternoon, evening, night], sum ≈ 1
  final List<(String name, int plays)> topArtists;

  const ListeningDna({
    required this.totalPlays,
    required this.favoriteCount,
    required this.streakDays,
    required this.discoveryPercent,
    required this.topMood,
    required this.dayPartShares,
    required this.topArtists,
  });

  bool get isEmpty => totalPlays == 0 && favoriteCount == 0;

  String get moodHeadline => switch (topMood) {
        DayPart.morning => 'Morning Starter',
        DayPart.afternoon => 'Afternoon Drifter',
        DayPart.evening => 'Evening Groover',
        DayPart.night => 'Late Night Listener',
      };

  /// Computes Listening DNA purely from in-memory play timestamps & favorites.
  static ListeningDna compute({
    required List<(Track, DateTime)> plays,
    required int favoriteCount,
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    if (plays.isEmpty) {
      return ListeningDna(
        totalPlays: 0,
        favoriteCount: favoriteCount,
        streakDays: 0,
        discoveryPercent: 0,
        topMood: DayPart.of(ref),
        dayPartShares: const [0.25, 0.25, 0.25, 0.25],
        topArtists: const [],
      );
    }

    final bucketCounts = [0, 0, 0, 0];
    final artistCounts = <String, int>{};
    final artistDisplay = <String, String>{};
    final uniqueKeys = <String>{};
    final activeDays = <DateTime>{};

    for (final (track, time) in plays) {
      bucketCounts[DayPart.of(time).index]++;
      activeDays.add(DateTime(time.year, time.month, time.day));

      final artistRaw =
          track.artists.isEmpty ? '' : track.artists.first.name.trim();
      final key = '${artistRaw.toLowerCase()}|${track.title.trim().toLowerCase()}';
      uniqueKeys.add(key);

      if (artistRaw.isNotEmpty) {
        final norm = artistRaw.toLowerCase();
        artistDisplay.putIfAbsent(norm, () => artistRaw);
        artistCounts[norm] = (artistCounts[norm] ?? 0) + 1;
      }
    }

    final total = plays.length;
    final shares = bucketCounts.map((c) => c / total).toList(growable: false);
    var bestIdx = 0;
    for (var i = 1; i < 4; i++) {
      if (bucketCounts[i] > bucketCounts[bestIdx]) bestIdx = i;
    }

    // Consecutive-day streak anchored at today or yesterday.
    final today = DateTime(ref.year, ref.month, ref.day);
    var cursor = activeDays.contains(today)
        ? today
        : today.subtract(const Duration(days: 1));
    var streak = 0;
    while (activeDays.contains(cursor)) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }

    final topArtistsEntries = artistCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topArtists = [
      for (final e in topArtistsEntries.take(3))
        (artistDisplay[e.key]!, e.value),
    ];

    final discoveryPct =
        ((uniqueKeys.length / math.max(1, total)) * 100).round().clamp(0, 100);

    return ListeningDna(
      totalPlays: total,
      favoriteCount: favoriteCount,
      streakDays: streak,
      discoveryPercent: discoveryPct,
      topMood: DayPart.values[bestIdx],
      dayPartShares: shares,
      topArtists: topArtists,
    );
  }
}

/// Loads local Listening DNA from Isar (zero network calls).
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
    return ListeningDna.compute(
      plays: [
        for (final row in rows)
          if (row.track.value != null)
            (trackDBToTrack(row.track.value!), row.playedAt),
      ],
      favoriteCount: favs,
    );
  } catch (_) {
    return ListeningDna.compute(plays: const [], favoriteCount: 0);
  }
}
