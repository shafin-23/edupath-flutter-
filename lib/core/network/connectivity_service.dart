import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

/// Exposes a clean boolean online/offline stream so sync triggers and UI
/// banners stay decoupled from `connectivity_plus` platform details.
class ConnectivityService {
  ConnectivityService([Connectivity? connectivity])
      : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  bool _isConnected(List<ConnectivityResult> results) {
    return results.any((r) => r != ConnectivityResult.none);
  }

  Future<bool> checkOnline() async {
    final results = await _connectivity.checkConnectivity();
    return _isConnected(results);
  }

  Stream<bool> get onStatusChanged {
    return _connectivity.onConnectivityChanged
        .map(_isConnected)
        .distinct();
  }
}
