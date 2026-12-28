import 'dart:async';
import 'dart:developer';
import 'package:bloc/bloc.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
part 'connectivity_state.dart';

class ConnectivityCubit extends Cubit<ConnectivityState> {
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool _isUnmetered = false;
  bool get isUnmetered => _isUnmetered;

  ConnectivityCubit() : super(ConnectivityState.disconnected) {
    unawaited(_checkInitial());
    _subscription = Connectivity().onConnectivityChanged.listen(_update);
  }

  Future<void> _checkInitial() async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (!isClosed) _update(results);
    } catch (_) {}
  }

  void _update(List<ConnectivityResult> event) {
    _isUnmetered = event.contains(ConnectivityResult.wifi) ||
        event.contains(ConnectivityResult.ethernet);
    if (event.contains(ConnectivityResult.wifi) ||
        event.contains(ConnectivityResult.mobile) ||
        event.contains(ConnectivityResult.ethernet) ||
        event.contains(ConnectivityResult.bluetooth) ||
        event.contains(ConnectivityResult.vpn)) {
      emit(ConnectivityState.connected);
      log('Connected to network: $event', name: 'ConnectivityCubit');
    } else {
      emit(ConnectivityState.disconnected);
      log('Disconnected from network: $event', name: 'ConnectivityCubit');
    }
  }

  @override
  Future<void> close() {
    _subscription?.cancel();
    return super.close();
  }
}
