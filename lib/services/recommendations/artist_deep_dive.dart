import 'dart:math' as math;

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:flutter/foundation.dart';

enum ArtistMilestoneKind {
  plays10,
  plays25,
  plays50,
  plays100,
  tracked1Hour,
  streak7Days,
  loyaltyTop1,
}

@immutable
class ArtistMilestone {
  final ArtistMilestoneKind kind;
  final String label;
  final String subtitle;

  const ArtistMilestone({
    required this.kind,
    required this.label,
    required this.subtitle,
  });
}

/// All-Time local stats and milestone report for a single artist.
@immutable
class ArtistDeepDiveStats {
  final String artistName;
  final String artistId;
  final String artworkUrl;
  final String fallbackArtworkUrl;
  final int rank;
  final int totalPlays;
  final int loyaltySharePercent;
  final int trackedMs;
  final DateTime? firstHeardAt;
  final DateTime? lastHeardAt;
  final int longestStreakDays;
  final DnaMoodWindow topMood;
  final List<ListeningDnaTrack> topTracks;
  final List<ArtistMilestone> milestones;
  final int? playsToNextMilestone;
  final String? nextMilestoneLabel;
  final bool isDemo;

  const ArtistDeepDiveStats({
    required this.artistName,
    this.artistId = '',
    this.artworkUrl = '',
    this.fallbackArtworkUrl = '',
    required this.rank,
    required this.totalPlays,
    required this.loyaltySharePercent,
    this.trackedMs = 0,
    this.firstHeardAt,
    this.lastHeardAt,
    this.longestStreakDays = 0,
    required this.topMood,
    this.topTracks = const [],
    this.milestones = const [],
    this.playsToNextMilestone,
    this.nextMilestoneLabel,
    this.isDemo = false,
  });

  int get trackedMinutes => (trackedMs / 60000).round();
}

/// Pure All-Time builder matching [artistName] case-insensitively across all
/// credited artists (`track.artists`). Zero Isar or plugin dependencies.
ArtistDeepDiveStats buildArtistDeepDive({
  required String artistName,
  String artistId = '',
  String fallbackArtUrl = '',
  String fallbackArtLowUrl = '',
  required List<(Track, DateTime)> allPlays,
  ListenStatsSnapshot stats = ListenStatsSnapshot.empty,
  bool isDemo = false,
  DateTime? now,
}) {
  final ref = (now ?? DateTime.now()).toLocal();
  final target = artistName.trim().toLowerCase();

  final allArtistCounts = <String, int>{};
  final allArtistLatest = <String, DateTime>{};

  final matchedPlays = <(Track, DateTime)>[];
  final trackCounts = <String, int>{};
  final trackObjs = <String, Track>{};
  final trackLatest = <String, DateTime>{};
  final bucketCounts = [0, 0, 0, 0];
  final activeDays = <DateTime>{};

  DateTime? firstHeard;
  DateTime? lastHeard;
  String resolvedName = artistName.trim();
  String resolvedId = artistId;
  String artUrl = fallbackArtUrl;
  String artLow = fallbackArtLowUrl.isNotEmpty ? fallbackArtLowUrl : fallbackArtUrl;
  DateTime? artAt;

  for (final (track, rawTime) in allPlays) {
    final time = rawTime.toLocal();
    final seenInPlay = <String>{};
    bool matchedThisPlay = false;

    for (final a in track.artists) {
      final norm = a.name.trim().toLowerCase();
      if (norm.isEmpty || !seenInPlay.add(norm)) continue;
      allArtistCounts[norm] = (allArtistCounts[norm] ?? 0) + 1;
      final prevLat = allArtistLatest[norm];
      if (prevLat == null || time.isAfter(prevLat)) {
        allArtistLatest[norm] = time;
      }
      if (norm == target) {
        matchedThisPlay = true;
        if (resolvedName.isEmpty) resolvedName = a.name.trim();
        if (resolvedId.isEmpty && a.id.isNotEmpty) resolvedId = a.id;
      }
    }

    if (!matchedThisPlay) continue;
    matchedPlays.add((track, time));
    if (firstHeard == null || time.isBefore(firstHeard)) firstHeard = time;
    if (lastHeard == null || time.isAfter(lastHeard)) lastHeard = time;

    bucketCounts[DnaMoodWindow.of(time).index]++;
    activeDays.add(DateTime(time.year, time.month, time.day));

    final tKey = ListenStatsStore.trackKeyOf(track);
    trackCounts[tKey] = (trackCounts[tKey] ?? 0) + 1;
    final prevTrackAt = trackLatest[tKey];
    if (prevTrackAt == null || time.isAfter(prevTrackAt)) {
      trackLatest[tKey] = time;
      trackObjs[tKey] = track;
    }

    final url = track.thumbnail.url;
    final low = track.thumbnail.urlLow ?? url;
    if (url.isNotEmpty && (artAt == null || time.isAfter(artAt))) {
      artUrl = url;
      artLow = low;
      artAt = time;
    }
  }

  // Overall All-Time rank matching ListeningDna tie-break (plays desc, recency desc).
  final ranked = allArtistCounts.entries.toList()
    ..sort((a, b) {
      final byPlays = b.value.compareTo(a.value);
      if (byPlays != 0) return byPlays;
      return allArtistLatest[b.key]!.compareTo(allArtistLatest[a.key]!);
    });
  final rankIdx = ranked.indexWhere((e) => e.key == target);
  final rank = rankIdx >= 0 ? rankIdx + 1 : 0;

  final totalMatched = matchedPlays.length;
  final loyaltyPct = allPlays.isEmpty
      ? 0
      : ((totalMatched / math.max(1, allPlays.length)) * 100)
          .round()
          .clamp(0, 100);

  // Longest consecutive-day streak for this artist.
  final sortedDays = activeDays.toList()..sort();
  var longestStreak = 0;
  var run = 0;
  DateTime? prevDay;
  for (final day in sortedDays) {
    if (prevDay != null &&
        DateTime(prevDay.year, prevDay.month, prevDay.day + 1) == day) {
      run++;
    } else {
      run = 1;
    }
    if (run > longestStreak) longestStreak = run;
    prevDay = day;
  }

  var bestMoodIdx = 0;
  for (var i = 1; i < 4; i++) {
    if (bucketCounts[i] > bucketCounts[bestMoodIdx]) {
      bestMoodIdx = i;
    }
  }

  final sortedTracks = trackCounts.entries.toList()
    ..sort((a, b) {
      final byPlays = b.value.compareTo(a.value);
      if (byPlays != 0) return byPlays;
      return trackLatest[b.key]!.compareTo(trackLatest[a.key]!);
    });
  final topTracks = [
    for (final e in sortedTracks.take(5))
      ListeningDnaTrack(
        track: trackObjs[e.key]!,
        plays: e.value,
        trackedMs: stats.trackMsSince(e.key, null),
        lastPlayedAt: trackLatest[e.key]!,
      ),
  ];

  final trackedMs = stats.artistMsSince(target, null);
  final trackedMins = (trackedMs / 60000).round();

  final milestones = <ArtistMilestone>[
    if (totalMatched >= 100)
      const ArtistMilestone(
        kind: ArtistMilestoneKind.plays100,
        label: '100 Plays',
        subtitle: 'Century club',
      )
    else if (totalMatched >= 50)
      const ArtistMilestone(
        kind: ArtistMilestoneKind.plays50,
        label: '50 Plays',
        subtitle: 'Heavy rotation staple',
      )
    else if (totalMatched >= 25)
      const ArtistMilestone(
        kind: ArtistMilestoneKind.plays25,
        label: '25 Plays',
        subtitle: 'True favorite',
      )
    else if (totalMatched >= 10)
      const ArtistMilestone(
        kind: ArtistMilestoneKind.plays10,
        label: '10 Plays',
        subtitle: 'Rising favorite',
      ),
    if (trackedMins >= 60)
      const ArtistMilestone(
        kind: ArtistMilestoneKind.tracked1Hour,
        label: '1h+ Tracked',
        subtitle: 'Over an hour listened',
      ),
    if (longestStreak >= 7)
      const ArtistMilestone(
        kind: ArtistMilestoneKind.streak7Days,
        label: '7-Day Streak',
        subtitle: 'Played 7 days in a row',
      ),
    if (rank == 1 && totalMatched > 0)
      const ArtistMilestone(
        kind: ArtistMilestoneKind.loyaltyTop1,
        label: 'Loyalty #1',
        subtitle: 'Your most-played artist',
      ),
  ];

  int? toNext;
  String? nextLabel;
  for (final (threshold, label) in const [
    (10, '10 Plays'),
    (25, '25 Plays'),
    (50, '50 Plays'),
    (100, '100 Plays'),
  ]) {
    if (totalMatched < threshold) {
      toNext = threshold - totalMatched;
      nextLabel = label;
      break;
    }
  }

  return ArtistDeepDiveStats(
    artistName: resolvedName.isNotEmpty ? resolvedName : artistName,
    artistId: resolvedId,
    artworkUrl: artUrl,
    fallbackArtworkUrl: artLow,
    rank: rank,
    totalPlays: totalMatched,
    loyaltySharePercent: loyaltyPct,
    trackedMs: trackedMs,
    firstHeardAt: firstHeard,
    lastHeardAt: lastHeard,
    longestStreakDays: longestStreak,
    topMood: matchedPlays.isEmpty
        ? DnaMoodWindow.of(ref)
        : DnaMoodWindow.values[bestMoodIdx],
    topTracks: topTracks,
    milestones: milestones,
    playsToNextMilestone: toNext,
    nextMilestoneLabel: nextLabel,
    isDemo: isDemo,
  );
}

List<(Track, DateTime)> _demoPlaysForDeepDive(DateTime now) {
  final ref = now.toLocal();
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

  return [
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
  ];
}

/// Loads All-Time local stats and milestones for [artist]. Falls back to demo
/// dataset strictly when [isDemo] is `true`.
Future<ArtistDeepDiveStats> loadArtistDeepDive({
  required ListeningDnaArtist artist,
  bool isDemo = false,
  DateTime? now,
}) async {
  if (isDemo) {
    return buildArtistDeepDive(
      artistName: artist.name,
      artistId: artist.id,
      fallbackArtUrl: artist.artworkUrl,
      fallbackArtLowUrl: artist.fallbackArtworkUrl,
      allPlays: _demoPlaysForDeepDive(now ?? DateTime.now()),
      isDemo: true,
      now: now,
    );
  }

  final db = DBProvider.db;
  final trackDao = TrackDAO(db);
  final rows = await HistoryDAO(db, trackDao).getRawHistory(limit: 0);
  final plays = <(Track, DateTime)>[
    for (final row in rows)
      if (row.track.value != null)
        (trackDBToTrack(row.track.value!), row.playedAt),
  ];
  final stats = await ListenStatsStore.load();

  return buildArtistDeepDive(
    artistName: artist.name,
    artistId: artist.id,
    fallbackArtUrl: artist.artworkUrl,
    fallbackArtLowUrl: artist.fallbackArtworkUrl,
    allPlays: plays,
    stats: stats,
    now: now,
  );
}
