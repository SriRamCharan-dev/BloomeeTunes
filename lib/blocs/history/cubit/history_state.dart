part of 'history_cubit.dart';

class HistoryState {
  final List<Track> tracks;
  final String? error;

  const HistoryState({required this.tracks, this.error});

  HistoryState copyWith({
    List<Track>? tracks,
    String? error,
    bool clearError = false,
  }) {
    return HistoryState(
      tracks: tracks ?? this.tracks,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class HistoryInitial extends HistoryState {
  const HistoryInitial() : super(tracks: const []);
}

class HistoryError extends HistoryState {
  const HistoryError({required String message})
      : super(tracks: const [], error: message);
}
