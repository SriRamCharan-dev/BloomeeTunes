import 'dart:developer';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:Bloomee/services/recommendations/taste.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:flutter/foundation.dart';

/// Generated `"Because you listened to…"` shelf anchored to a seed track.
@immutable
class RadioShelf {
  final Track seed;
  final String eyebrow;
  final String title;
  final List<Track> tracks;

  const RadioShelf({
    required this.seed,
    required this.eyebrow,
    required this.title,
    required this.tracks,
  });

  String get id => 'radio:${seed.id}';
}

String _radioKey(Track t) {
  final artist = t.artists.isEmpty
      ? ''
      : t.artists.first.name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final title = t.title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return artist.isEmpty ? t.id : '$artist|$title';
}

/// Filters raw radio candidates by removing skipped tracks, the seed itself,
/// tracks already shown elsewhere (`excludeIds` / `excludeKeys`), and
/// duplicates. Also applies light spacing so the same artist doesn't dominate.
List<Track> filterRadioShelfTracks({
  required Track seed,
  required List<Track> candidates,
  required Set<String> excludeIds,
  Set<String> excludeKeys = const {},
  Set<String> skippedIds = const {},
  Set<String> skippedKeys = const {},
  String? requiredPluginId,
  int limit = 15,
}) {
  final seenIds = <String>{seed.id, ...excludeIds, ...skippedIds};
  final seenKeys = <String>{_radioKey(seed), ...excludeKeys, ...skippedKeys};
  final result = <Track>[];
  final overflow = <Track>[];

  for (final t in candidates) {
    if (requiredPluginId != null && pluginIdOf(t.id) != requiredPluginId) {
      continue;
    }
    final key = _radioKey(t);
    if (!seenIds.add(t.id) || !seenKeys.add(key)) continue;
    final artist = t.artists.isEmpty
        ? ''
        : t.artists.first.name.trim().toLowerCase();
    final prevArtist = result.isEmpty || result.last.artists.isEmpty
        ? ''
        : result.last.artists.first.name.trim().toLowerCase();
    if (artist.isNotEmpty && artist == prevArtist) {
      overflow.add(t);
    } else {
      result.add(t);
    }
    if (result.length >= limit) break;
  }

  for (final t in overflow) {
    if (result.length >= limit) break;
    result.add(t);
  }
  return result;
}

/// Picks up to [maxSeeds] diverse seed tracks while respecting recent skip
/// cooldowns from [skips].
List<Track> selectRadioSeeds({
  required Taste taste,
  required String pluginId,
  required int day,
  required List<(Track, DateTime)> skips,
  required DateTime now,
  int maxSeeds = 2,
}) {
  final skipCutoff = now.subtract(const Duration(days: 14));
  final skippedIds = <String>{};
  final skippedKeys = <String>{};
  for (final (t, at) in skips) {
    if (at.isBefore(skipCutoff)) continue;
    skippedIds.add(t.id);
    skippedKeys.add(_radioKey(t));
  }

  // Filter out skipped seeds directly inside Taste.seeds so even top-ranked
  // skipped tracks never block valid alternatives.
  final pool = taste.seeds(
    pluginId,
    day,
    count: maxSeeds + 2,
    excludeIds: skippedIds,
  );
  final selected = <Track>[];
  final seenArtists = <String>{};
  for (final candidate in pool) {
    if (selected.length >= maxSeeds) break;
    if (skippedIds.contains(candidate.id) ||
        skippedKeys.contains(_radioKey(candidate))) {
      continue;
    }
    final artist = candidate.artists.isEmpty
        ? ''
        : candidate.artists.first.name.trim().toLowerCase();
    if (artist.isNotEmpty && !seenArtists.add(artist)) continue;
    selected.add(candidate);
  }
  return selected;
}

/// Session-cached loader for `"Because you listened to…"` radio shelves.
class RadioShelvesService {
  RadioShelvesService._();

  static final Map<String, List<RadioShelf>> _sessionCache = {};

  @visibleForTesting
  static void clearCache() => _sessionCache.clear();

  static Future<List<RadioShelf>> load({
    required PluginService pluginService,
    required String pluginId,
    Set<String> excludeIds = const {},
    Set<String> excludeKeys = const {},
    bool forceRefresh = false,
    int maxSeeds = 2,
    int minTracksPerShelf = 4,
    Future<Taste> Function() profile = loadTaste,
    Future<List<(Track, DateTime)>> Function() loadSkips =
        SkipFeedbackStore.load,
    Future<List<Track>> Function(String pluginId, String localId)? fetchRadio,
    DateTime? now,
  }) async {
    if (pluginId.isEmpty || pluginId == kLocalPluginId) return const [];
    final clock = now ?? DateTime.now();
    final day = clock.millisecondsSinceEpoch ~/ 86400000;
    final cacheKey = '$pluginId::$day';

    final cached = _sessionCache[cacheKey];
    if (!forceRefresh && cached != null) {
      return cached;
    }

    try {
      final taste = await profile();
      final skips = await loadSkips();
      final seeds = selectRadioSeeds(
        taste: taste,
        pluginId: pluginId,
        day: day,
        skips: skips,
        now: clock,
        maxSeeds: maxSeeds,
      );
      if (seeds.isEmpty) {
        _sessionCache[cacheKey] = const [];
        return const [];
      }

      final skipCutoff = clock.subtract(const Duration(days: 14));
      final skippedIds = <String>{
        for (final (t, at) in skips)
          if (!at.isBefore(skipCutoff)) t.id,
      };
      final skippedKeys = <String>{
        for (final (t, at) in skips)
          if (!at.isBefore(skipCutoff)) _radioKey(t),
      };

      Future<List<Track>> defaultFetch(String pid, String lid) async {
        final response = await pluginService
            .execute(
              pluginId: pid,
              request: PluginRequest.contentResolver(
                ContentResolverCommand.getRadioTracks(id: lid),
              ),
            )
            .timeout(const Duration(seconds: 6));
        return response is PluginResponse_MoreTracks
            ? response.field0.items
            : const <Track>[];
      }

      final fetcher = fetchRadio ?? defaultFetch;
      final responses = await Future.wait(
        seeds.map((seed) async {
          final lid = localIdOf(seed.id);
          if (lid == null || lid.isEmpty) return const <Track>[];
          try {
            return await fetcher(pluginId, lid);
          } catch (_) {
            log('Skipping unavailable radio seed ${seed.title}',
                name: 'RadioShelves');
            return const <Track>[];
          }
        }),
      );

      final runningExcludeIds = <String>{...excludeIds};
      final runningExcludeKeys = <String>{...excludeKeys};
      final shelves = <RadioShelf>[];

      for (var i = 0; i < seeds.length; i++) {
        final seed = seeds[i];
        final tracks = filterRadioShelfTracks(
          seed: seed,
          candidates: responses[i],
          excludeIds: runningExcludeIds,
          excludeKeys: runningExcludeKeys,
          skippedIds: skippedIds,
          skippedKeys: skippedKeys,
          requiredPluginId: pluginId,
        );
        if (tracks.length < minTracksPerShelf) continue;

        for (final t in tracks) {
          runningExcludeIds.add(t.id);
          runningExcludeKeys.add(_radioKey(t));
        }

        shelves.add(RadioShelf(
          seed: seed,
          eyebrow: 'BECAUSE YOU LISTENED TO',
          title: seed.title,
          tracks: tracks,
        ));
      }

      _sessionCache[cacheKey] = List.unmodifiable(shelves);
      return _sessionCache[cacheKey]!;
    } catch (e, stack) {
      log('Radio shelves failed: $e', name: 'RadioShelves', stackTrace: stack);
      return const [];
    }
  }
}
