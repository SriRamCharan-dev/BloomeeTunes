import 'dart:developer';
import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/mappers/media_item_mapper.dart';
import 'package:Bloomee/src/rust/api/plugin/commands.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'taste.dart';

Future<Taste> loadTaste() async {
  final now = DateTime.now();
  try {
    final db = DBProvider.db;
    final tracks = TrackDAO(db);
    final lists = PlaylistDAO(db, tracks);
    final rows = await HistoryDAO(db, tracks).getRawHistory(limit: 160);
    final liked = await lists.getPlaylistByName(PlaylistDAO.likedPlaylist);
    final likes = liked == null
        ? <Track>[]
        : await lists.loadTracksPage(liked.id, offset: 0, limit: 300);
    return Taste([
      for (final row in rows)
        if (row.track.value != null)
          (trackDBToTrack(row.track.value!), row.playedAt)
    ], likes, now);
  } catch (e) {
    log('Listening profile unavailable', name: 'PersonalMix');
    return Taste([], [], now);
  }
}

final _release = RegExp(
    r'\b(new|latest|fresh|recent)[ _-]+(music|releases?|songs?|tracks?|albums?|singles?|hits?)\b|release[ _-]+radar',
    caseSensitive: false);

Future<List<Track>> personalMix(
    PluginService service, String plugin, List<Section> sections,
    {Future<Taste> Function() profile = loadTaste}) async {
  if (plugin.isEmpty || plugin == kLocalPluginId) return [];
  final taste = await profile();
  final now = DateTime.now();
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
  return taste.rank([...valid, ...seeds], now: now, fresh: fresh, radio: radio);
}
