import 'dart:convert';
import 'dart:developer';

import 'package:flutter/foundation.dart';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'taste.dart';

/// Persists lightweight negative skip feedback (tracks skipped within `< 12s`)
/// so the local recommendation model adapts quickly without banning tracks forever.
class SkipFeedbackStore {
  SkipFeedbackStore._();

  static const String _prefKey = 'rec.skipFeedback.v1';
  static const int _maxEntries = 120;
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static final List<(Track, DateTime)> _memory = [];
  static bool _loaded = false;

  static Future<List<(Track, DateTime)>> load() async {
    if (_loaded) return List.of(_memory);
    _loaded = true;
    try {
      final raw = await SettingsDAO(DBProvider.db).getSettingStr(_prefKey);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final cutoff = DateTime.now().subtract(const Duration(days: 14));
      for (final item in decoded) {
        if (item is! Map) continue;
        final id = item['id'] as String?;
        final title = item['title'] as String? ?? '';
        final artist = item['artist'] as String? ?? '';
        final ts = item['ts'] as int?;
        if (id == null || ts == null) continue;
        final time = DateTime.fromMillisecondsSinceEpoch(ts);
        if (time.isBefore(cutoff)) continue;
        _memory.add((
          Track(
            id: id,
            title: title,
            artists: artist.isEmpty
                ? const []
                : [ArtistSummary(id: artist, name: artist)],
            thumbnail: const Artwork(url: '', layout: ImageLayout.square),
            isExplicit: false,
          ),
          time,
        ));
      }
    } catch (_) {
      // Ignore corrupt skip history cleanly.
    }
    return List.of(_memory);
  }

  static Future<void> recordSkip(Track track) async {
    if (track.id.isEmpty) return;
    _loaded = true;
    _memory.insert(0, (track, DateTime.now()));
    if (_memory.length > _maxEntries) {
      _memory.removeRange(_maxEntries, _memory.length);
    }
    revision.value++;
    try {
      final payload = jsonEncode([
        for (final (t, time) in _memory)
          {
            'id': t.id,
            'title': t.title,
            'artist': t.artists.isEmpty ? '' : t.artists.first.name,
            'ts': time.millisecondsSinceEpoch,
          }
      ]);
      await SettingsDAO(DBProvider.db).putSettingStr(_prefKey, payload);
    } catch (_) {
      // Best-effort persistence only.
    }
  }
}

Future<Taste> loadTaste() async {
  final now = DateTime.now();
  try {
    final db = DBProvider.db;
    final tracks = TrackDAO(db);
    final lists = PlaylistDAO(db, tracks);
    final rows = await HistoryDAO(db, tracks).getRawHistory(limit: 220);
    final liked = await lists.getPlaylistByName(PlaylistDAO.likedPlaylist);
    final likes = liked == null
        ? <Track>[]
        : await lists.loadTracksPage(liked.id, offset: 0, limit: 300);
    final skips = await SkipFeedbackStore.load();
    return Taste(
      [
        for (final row in rows)
          if (row.track.value != null)
            (trackDBToTrack(row.track.value!), row.playedAt)
      ],
      likes,
      now,
      skips: skips,
    );
  } catch (e) {
    log('Listening profile unavailable', name: 'PersonalMix');
    return Taste([], [], now);
  }
}

final _release = RegExp(
    r'\b(new|latest|fresh|recent)[ _-]+(music|releases?|songs?|tracks?|albums?|singles?|hits?)\b|release[ _-]+radar',
    caseSensitive: false);

/// Tracks plus contextual metadata for `My Mix` and reusable local vibe mixes.
class PersonalMixResult {
  final List<Track> tracks;
  final DayPart dayPart;
  final String contextLine;
  final String title;
  final String? badgeLabel;

  const PersonalMixResult({
    required this.tracks,
    required this.dayPart,
    required this.contextLine,
    this.title = 'My Mix',
    this.badgeLabel,
  });

  static PersonalMixResult empty([DateTime? now]) {
    final part = DayPart.of(now ?? DateTime.now());
    return PersonalMixResult(
      tracks: const [],
      dayPart: part,
      contextLine: 'Fresh picks & favorites',
    );
  }
}

Future<PersonalMixResult> personalMixDetailed(
    PluginService service, String plugin, List<Section> sections,
    {Future<Taste> Function() profile = loadTaste}) async {
  final now = DateTime.now();
  final part = DayPart.of(now);
  if (plugin.isEmpty || plugin == kLocalPluginId) {
    return PersonalMixResult.empty(now);
  }
  final taste = await profile();
  final day = now.millisecondsSinceEpoch ~/ 86400000;
  final seeds = taste.seeds(plugin, day);
  final pool = <Track>[];
  final fresh = <String>{};
  final radio = <String>{};
  final seen = <String>{};
  final collections = <(String, double, ContentResolverCommand)>[];
  for (final section in sections) {
    final release =
        _release.hasMatch(section.title) || _release.hasMatch(section.id);
    for (final item in section.items.take(40)) {
      if (item is MediaItem_Track) {
        pool.add(item.field0);
        if (release) fresh.add(item.field0.id);
      } else if (release && item is MediaItem_Album) {
        final a = item.field0;
        if (pluginIdOf(a.id) == plugin && seen.add(a.id)) {
          collections.add((
            a.id,
            taste.affinity(a.artists),
            ContentResolverCommand.getAlbumDetails(id: localIdOf(a.id)!)
          ));
        }
      } else if (release && item is MediaItem_Playlist) {
        final id = item.field0.id;
        if (pluginIdOf(id) == plugin && seen.add(id)) {
          collections.add((
            id,
            0.5,
            ContentResolverCommand.getPlaylistDetails(id: localIdOf(id)!)
          ));
        }
      }
    }
  }
  collections.sort((a, b) {
    final byTaste = b.$2.compareTo(a.$2);
    return byTaste != 0 ? byTaste : a.$1.compareTo(b.$1);
  });
  Future<List<Track>> fetch(ContentResolverCommand cmd) async {
    try {
      final r = await service
          .execute(
              pluginId: plugin, request: PluginRequest.contentResolver(cmd))
          .timeout(const Duration(seconds: 5));
      if (r is PluginResponse_MoreTracks) return r.field0.items;
      if (r is PluginResponse_AlbumDetails) return r.field0.tracks.items;
      if (r is PluginResponse_PlaylistDetails) return r.field0.tracks.items;
    } catch (_) {
      log('Skipping unavailable mix source', name: 'PersonalMix');
    }
    return [];
  }

  final requests = [
    for (final t in seeds)
      ContentResolverCommand.getRadioTracks(id: localIdOf(t.id)!),
    for (final c in collections.take(2)) c.$3
  ];
  final pages = await Future.wait(requests.map(fetch));
  for (var i = 0; i < pages.length; i++) {
    final items = pages[i].take(30);
    (i < seeds.length ? radio : fresh).addAll(items.map((t) => t.id));
    pool.addAll(items);
  }
  final valid = pool.where((t) => pluginIdOf(t.id) == plugin);
  final ranked = taste.rank([...valid, ...seeds], now: now, fresh: fresh, radio: radio);
  return PersonalMixResult(
    tracks: ranked,
    dayPart: part,
    contextLine: taste.contextSummary,
  );
}

Future<List<Track>> personalMix(
    PluginService service, String plugin, List<Section> sections,
    {Future<Taste> Function() profile = loadTaste}) async {
  final result =
      await personalMixDetailed(service, plugin, sections, profile: profile);
  return result.tracks;
}
