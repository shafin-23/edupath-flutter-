import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/app_config.dart';

/// Parsed server event from `wss://.../ws`.
class WsEvent {
  const WsEvent({
    required this.type,
    required this.data,
    this.requestId,
  });

  final String type;
  final Map<String, dynamic> data;
  final String? requestId;
}

enum WsConnectionState { disconnected, connecting, connected }

/// Resilient WebSocket client implementing the backend's JSON frame protocol,
/// token re-authentication, heartbeat pings, and close-code recovery.
///
/// Close code handling follows the API contract:
/// - `4401`: access token expired/invalid -> refresh token and reconnect
/// - `4403`: session revoked -> stop reconnecting and notify auth layer
/// - `1001` or transport drops -> reconnect with bounded exponential backoff
class WsClient {
  WsClient({
    required Future<String?> Function() getAccessToken,
    required Future<String?> Function() refreshAccessToken,
    required Future<void> Function() onSessionRevoked,
    String? wsUrl,
  })  : _getAccessToken = getAccessToken,
        _refreshAccessToken = refreshAccessToken,
        _onSessionRevoked = onSessionRevoked,
        _wsUrl = wsUrl ?? AppConfig.wsUrl;

  final Future<String?> Function() _getAccessToken;
  final Future<String?> Function() _refreshAccessToken;
  final Future<void> Function() _onSessionRevoked;
  final String _wsUrl;

  final _eventsController = StreamController<WsEvent>.broadcast();
  final _stateController = StreamController<WsConnectionState>.broadcast();

  Stream<WsEvent> get events => _eventsController.stream;
  Stream<WsConnectionState> get stateStream => _stateController.stream;

  WsConnectionState _state = WsConnectionState.disconnected;
  WsConnectionState get state => _state;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _pingTimer;
  Timer? _reconnectTimer;

  bool _shouldStayConnected = false;
  int _reconnectAttempts = 0;

  Future<void> connect() async {
    _shouldStayConnected = true;
    _reconnectTimer?.cancel();

    if (_state == WsConnectionState.connecting ||
        _state == WsConnectionState.connected) {
      return;
    }

    final token = await _getAccessToken();
    if (token == null || token.isEmpty) {
      _setState(WsConnectionState.disconnected);
      return;
    }

    _setState(WsConnectionState.connecting);

    try {
      final channel = WebSocketChannel.connect(Uri.parse(_wsUrl));
      _channel = channel;
      await channel.ready;

      // Authenticate within the server's 10-second window.
      send('auth', {'token': token});

      _subscription = channel.stream.listen(
        _handleMessage,
        onError: (_) => _handleDisconnect(channel.closeCode),
        onDone: () => _handleDisconnect(channel.closeCode),
        cancelOnError: true,
      );

      _startHeartbeat();
    } catch (_) {
      _cleanupSocket();
      _scheduleReconnect();
    }
  }

  /// Sends a fresh access token over the live socket so long study sessions
  /// never drop when the short-lived JWT rotates.
  void updateToken(String freshAccessToken) {
    if (_state == WsConnectionState.connected) {
      send('auth', {'token': freshAccessToken});
    }
  }

  void send(String type, [Map<String, dynamic>? data, String? requestId]) {
    final channel = _channel;
    if (channel == null) return;

    final frame = <String, dynamic>{
      'type': type,
      'data': ?data,
      'requestId': ?requestId,
    };

    try {
      channel.sink.add(jsonEncode(frame));
    } catch (_) {
      // Sink errors are caught by onDone/onError and trigger reconnect.
    }
  }

  Future<void> disconnect() async {
    _shouldStayConnected = false;
    _reconnectTimer?.cancel();
    _reconnectAttempts = 0;
    await _cleanupSocket();
    _setState(WsConnectionState.disconnected);
  }

  Future<void> dispose() async {
    await disconnect();
    await _eventsController.close();
    await _stateController.close();
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;

      final type = decoded['type']?.toString();
      if (type == null) return;

      final data = decoded['data'] is Map<String, dynamic>
          ? decoded['data'] as Map<String, dynamic>
          : <String, dynamic>{};

      if (type == 'auth.ok') {
        _reconnectAttempts = 0;
        _setState(WsConnectionState.connected);
      }

      if (type == 'pong') return;

      if (!_eventsController.isClosed) {
        _eventsController.add(
          WsEvent(
            type: type,
            data: data,
            requestId: decoded['requestId']?.toString(),
          ),
        );
      }
    } catch (_) {
      // Ignore malformed frames rather than crashing the listener.
    }
  }

  Future<void> _handleDisconnect(int? closeCode) async {
    await _cleanupSocket();
    _setState(WsConnectionState.disconnected);

    if (!_shouldStayConnected) return;

    if (closeCode == 4403) {
      _shouldStayConnected = false;
      await _onSessionRevoked();
      return;
    }

    if (closeCode == 4401) {
      final fresh = await _refreshAccessToken();
      if (fresh != null && _shouldStayConnected) {
        await connect();
      }
      return;
    }

    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (!_shouldStayConnected) return;
    _reconnectTimer?.cancel();

    final seconds = min(15, pow(2, _reconnectAttempts).toInt());
    _reconnectAttempts++;

    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      if (_shouldStayConnected) {
        connect();
      }
    });
  }

  void _startHeartbeat() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(AppConfig.wsPingInterval, (_) {
      send('ping');
    });
  }

  Future<void> _cleanupSocket() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void _setState(WsConnectionState next) {
    if (_state == next) return;
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }
}
