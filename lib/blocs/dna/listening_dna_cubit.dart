import 'dart:async';

import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/recommendations/listen_stats_store.dart';
import 'package:Bloomee/services/recommendations/listening_dna.dart';
import 'package:Bloomee/services/recommendations/personal_mix.dart';
import 'package:bloc/bloc.dart';
import 'package:flutter/foundation.dart';

/// Immutable live state shared by the Settings DNA card and Wrapped Story deck.
@immutable
class ListeningDnaState {
  final DnaTimeRange range;
  final ListeningDna? dna;
  final bool isRefreshing;
  final String? error;
  final DateTime? lastSyncedAt;

  const ListeningDnaState({
    this.range = DnaTimeRange.month,
    this.dna,
    this.isRefreshing = false,
    this.error,
    this.lastSyncedAt,
  });

  bool get isInitialLoading => dna == null && error == null;

  ListeningDnaState copyWith({
    DnaTimeRange? range,
    ListeningDna? dna,
    bool? isRefreshing,
    String? error,
    bool clearError = false,
    DateTime? lastSyncedAt,
  }) =>
      ListeningDnaState(
        range: range ?? this.range,
        dna: dna ?? this.dna,
        isRefreshing: isRefreshing ?? this.isRefreshing,
        error: clearError ? null : (error ?? this.error),
        lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      );
}

/// Debounced, live-synchronized cubit watching:
/// - `HistoryDAO.watchHistory()` (plays, deletes, clears, purges, restores)
/// - Isar `playlistEntryDBs.watchLazy()` (live Like/Unlike counts)
/// - [ListeningDna.revision], [ListenStatsStore.revision], and [SkipFeedbackStore.revision]
class ListeningDnaCubit extends Cubit<ListeningDnaState> {
  final Future<ListeningDna> Function(DnaTimeRange range) _loader;
  final Duration _debounce;
  final bool _watchDatabase;

  Timer? _debounceTimer;
  StreamSubscription<void>? _historySub;
  StreamSubscription<void>? _playlistEntrySub;
  int _generation = 0;

  ListeningDnaCubit({
    DnaTimeRange initialRange = DnaTimeRange.month,
    Future<ListeningDna> Function(DnaTimeRange range)? loader,
    Duration debounce = const Duration(milliseconds: 180),
    bool watchDatabase = true,
  })  : _loader = loader ?? ((r) => loadListeningDnaStrict(range: r)),
        _debounce = debounce,
        _watchDatabase = watchDatabase,
        super(ListeningDnaState(range: initialRange, isRefreshing: true)) {
    ListeningDna.revision.addListener(_scheduleReload);
    ListenStatsStore.revision.addListener(_scheduleReload);
    SkipFeedbackStore.revision.addListener(_scheduleReload);
    _reloadNow(initial: true);
    if (_watchDatabase) {
      _attachWatchers();
    }
  }

  Future<void> _attachWatchers() async {
    try {
      final db = DBProvider.db;
      final trackDao = TrackDAO(db);
      final historyStream = await HistoryDAO(db, trackDao).watchHistory();
      if (isClosed) return;
      _historySub = historyStream.listen((_) => _scheduleReload());

      final isar = await db;
      if (isClosed) return;
      _playlistEntrySub =
          isar.playlistEntryDBs.watchLazy().listen((_) => _scheduleReload());
    } catch (_) {
      // Tests or transient DB init errors still receive manual revision updates.
    }
  }

  void _scheduleReload() {
    if (isClosed) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounce, () => _reloadNow());
  }

  Future<void> setRange(DnaTimeRange range) async {
    if (state.range == range) return;
    emit(state.copyWith(range: range, isRefreshing: true, clearError: true));
    await _reloadNow();
  }

  Future<void> refresh() => _reloadNow();

  Future<void> _reloadNow({bool initial = false}) async {
    if (isClosed) return;
    final gen = ++_generation;
    final activeRange = state.range;
    if (!initial && !state.isRefreshing) {
      emit(state.copyWith(isRefreshing: true, clearError: true));
    }
    try {
      final dna = await _loader(activeRange);
      if (isClosed || gen != _generation) return;
      emit(ListeningDnaState(
        range: activeRange,
        dna: dna,
        isRefreshing: false,
        lastSyncedAt: DateTime.now(),
      ));
    } catch (_) {
      if (isClosed || gen != _generation) return;
      emit(state.copyWith(
        isRefreshing: false,
        error: 'Could not refresh listening stats right now.',
      ));
    }
  }

  @override
  Future<void> close() {
    _debounceTimer?.cancel();
    ListeningDna.revision.removeListener(_scheduleReload);
    ListenStatsStore.revision.removeListener(_scheduleReload);
    SkipFeedbackStore.revision.removeListener(_scheduleReload);
    _historySub?.cancel();
    _playlistEntrySub?.cancel();
    return super.close();
  }
}
