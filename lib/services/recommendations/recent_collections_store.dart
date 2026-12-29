import 'dart:convert';

import 'package:Bloomee/core/models/exported.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:flutter/foundation.dart';

/// Kind of collection or shortcut tracked by [RecentCollectionsStore].
enum RecentCollectionType {
  album,
  playlist,
  localPlaylist,
  chart,
  liked,
}

/// Persisted lightweight entry representing a recently played collection.
@immutable
class RecentCollectionEntry {
  final RecentCollectionType type;
  final String id;
  final String pluginId;
  final String title;
  final String subtitle;
  final String imageUrl;
  final String? fallbackUrl;
  final DateTime playedAt;

  const RecentCollectionEntry({
    required this.type,
    required this.id,
    this.pluginId = '',
    required this.title,
    this.subtitle = '',
    this.imageUrl = '',
    this.fallbackUrl,
    required this.playedAt,
  });

  String get uniqueKey => '${type.name}:$pluginId:$id';

  Map<String, Object?> toJson() => {
        'type': type.name,
        'id': id,
        'pluginId': pluginId,
        'title': title,
        'subtitle': subtitle,
        'imageUrl': imageUrl,
        if (fallbackUrl != null && fallbackUrl!.isNotEmpty)
          'fallbackUrl': fallbackUrl,
        'ts': playedAt.millisecondsSinceEpoch,
      };

  static RecentCollectionEntry? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final typeName = raw['type'] as String?;
    final id = raw['id'] as String?;
    final title = raw['title'] as String?;
    final ts = raw['ts'] as int?;
    if (typeName == null || id == null || id.trim().isEmpty) return null;
    if (title == null || title.trim().isEmpty || ts == null) return null;

    RecentCollectionType? type;
    for (final candidate in RecentCollectionType.values) {
      if (candidate.name == typeName) {
        type = candidate;
        break;
      }
    }
    if (type == null) return null;

    return RecentCollectionEntry(
      type: type,
      id: id,
      pluginId: (raw['pluginId'] as String?) ?? '',
      title: title,
      subtitle: (raw['subtitle'] as String?) ?? '',
      imageUrl: (raw['imageUrl'] as String?) ?? '',
      fallbackUrl: raw['fallbackUrl'] as String?,
      playedAt: DateTime.fromMillisecondsSinceEpoch(ts),
    );
  }
}

/// Persists recently launched albums, playlists, charts, and Liked Songs
/// in `SettingsDAO` as a bounded JSON LRU list (zero Isar schema migration).
class RecentCollectionsStore {
  RecentCollectionsStore._();

  static const String prefKey = 'home.recentCollections.v1';
  static const int maxEntries = 24;

  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static final List<RecentCollectionEntry> _memory = [];
  static bool _loaded = false;

  static Future<String?> Function(String key) _readPref =
      (key) => SettingsDAO(DBProvider.db).getSettingStr(key);
  static Future<void> Function(String key, String value) _writePref =
      (key, value) => SettingsDAO(DBProvider.db).putSettingStr(key, value);

  @visibleForTesting
  static void configureForTest({
    Future<String?> Function(String key)? readPref,
    Future<void> Function(String key, String value)? writePref,
  }) {
    _memory.clear();
    _loaded = false;
    _readPref =
        readPref ?? (key) => SettingsDAO(DBProvider.db).getSettingStr(key);
    _writePref = writePref ??
        (key, value) => SettingsDAO(DBProvider.db).putSettingStr(key, value);
    revision.value = 0;
  }

  static Future<List<RecentCollectionEntry>> load() async {
    if (_loaded) return List.unmodifiable(_memory);
    _loaded = true;
    try {
      final raw = await _readPref(prefKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final seen = <String>{};
      for (final item in decoded) {
        final entry = RecentCollectionEntry.tryFromJson(item);
        if (entry != null && seen.add(entry.uniqueKey)) {
          _memory.add(entry);
          if (_memory.length >= maxEntries) break;
        }
      }
    } catch (_) {
      // Corrupt persisted JSON degrades gracefully to empty list.
    }
    return List.unmodifiable(_memory);
  }

  static Future<void> record(RecentCollectionEntry entry) async {
    if (entry.id.trim().isEmpty || entry.title.trim().isEmpty) return;
    if (!_loaded) {
      await load();
    }
    _memory.removeWhere((e) => e.uniqueKey == entry.uniqueKey);
    _memory.insert(0, entry);
    if (_memory.length > maxEntries) {
      _memory.removeRange(maxEntries, _memory.length);
    }
    revision.value++;
    try {
      final payload = jsonEncode([for (final e in _memory) e.toJson()]);
      await _writePref(prefKey, payload);
    } catch (_) {
      // Best-effort persistence only.
    }
  }
}

/// Kind of tile rendered inside the `Jump Back In` grid on Listen Now.
enum JumpBackInKind {
  album,
  playlist,
  localPlaylist,
  chart,
  liked,
  track,
}

/// Unified tile view-model produced by [buildJumpBackInItems].
@immutable
class JumpBackInItem {
  final JumpBackInKind kind;
  final String id;
  final String pluginId;
  final String title;
  final String subtitle;
  final String imageUrl;
  final String? fallbackUrl;
  final Track? track;

  const JumpBackInItem({
    required this.kind,
    required this.id,
    this.pluginId = '',
    required this.title,
    required this.subtitle,
    this.imageUrl = '',
    this.fallbackUrl,
    this.track,
  });

  String get uniqueKey => '${kind.name}:$pluginId:$id';
}

/// Lightweight local playlist descriptor used for fallback filling without
/// coupling pure merge logic to Isar models.
@immutable
class FallbackPlaylistSummary {
  final String name;
  final String imageUrl;
  final String? fallbackUrl;
  final bool isPinned;

  const FallbackPlaylistSummary({
    required this.name,
    this.imageUrl = '',
    this.fallbackUrl,
    this.isPinned = false,
  });
}

/// Pure merge helper for `Jump Back In` on Listen Now:
/// 1. Recent collections from [RecentCollectionsStore] (newest first)
/// 2. `Liked Songs` shortcut tile (if non-empty and not already listed)
/// 3. Pinned / recently updated local playlists as fallback collections
/// 4. Recent distinct tracks from `HistoryDAO` until [maxItems] is reached
List<JumpBackInItem> buildJumpBackInItems({
  required List<RecentCollectionEntry> collections,
  required int likedCount,
  String likedImageUrl = '',
  List<FallbackPlaylistSummary> localPlaylists = const [],
  List<Track> recentTracks = const [],
  int maxItems = 6,
}) {
  if (maxItems <= 0) return const [];
  final result = <JumpBackInItem>[];
  final seen = <String>{};

  void addItem(JumpBackInItem item) {
    if (result.length >= maxItems) return;
    if (item.id.trim().isEmpty || item.title.trim().isEmpty) return;
    if (seen.add(item.uniqueKey)) {
      result.add(item);
    }
  }

  for (final c in collections) {
    addItem(JumpBackInItem(
      kind: switch (c.type) {
        RecentCollectionType.album => JumpBackInKind.album,
        RecentCollectionType.playlist => JumpBackInKind.playlist,
        RecentCollectionType.localPlaylist => JumpBackInKind.localPlaylist,
        RecentCollectionType.chart => JumpBackInKind.chart,
        RecentCollectionType.liked => JumpBackInKind.liked,
      },
      id: c.id,
      pluginId: c.pluginId,
      title: c.title,
      subtitle: c.subtitle.isNotEmpty ? c.subtitle : _defaultLabel(c.type),
      imageUrl: c.imageUrl,
      fallbackUrl: c.fallbackUrl,
    ));
  }

  if (likedCount > 0) {
    final hasLiked = result.any((item) => item.kind == JumpBackInKind.liked);
    if (!hasLiked) {
      addItem(JumpBackInItem(
        kind: JumpBackInKind.liked,
        id: DBProvider.likedPlaylist,
        title: 'Liked Songs',
        subtitle: '$likedCount ${likedCount == 1 ? 'song' : 'songs'}',
        imageUrl: likedImageUrl,
      ));
    }
  }

  for (final p in localPlaylists) {
    if (p.name == DBProvider.likedPlaylist ||
        p.name == DBProvider.downloadPlaylist ||
        p.name == DBProvider.localMusicPlaylist ||
        p.name == DBProvider.recentlyPlayedPlaylist) {
      continue;
    }
    addItem(JumpBackInItem(
      kind: JumpBackInKind.localPlaylist,
      id: p.name,
      title: p.name,
      subtitle: 'Playlist',
      imageUrl: p.imageUrl,
      fallbackUrl: p.fallbackUrl,
    ));
  }

  for (final t in recentTracks) {
    addItem(JumpBackInItem(
      kind: JumpBackInKind.track,
      id: t.id,
      title: t.title,
      subtitle: t.artists.isNotEmpty
          ? t.artists.map((a) => a.name).join(', ')
          : 'Song',
      imageUrl: t.thumbnail.url,
      fallbackUrl: t.thumbnail.urlLow,
      track: t,
    ));
  }

  return result;
}

String _defaultLabel(RecentCollectionType type) => switch (type) {
      RecentCollectionType.album => 'Album',
      RecentCollectionType.playlist => 'Playlist',
      RecentCollectionType.localPlaylist => 'Playlist',
      RecentCollectionType.chart => 'Chart',
      RecentCollectionType.liked => 'Liked',
    };
