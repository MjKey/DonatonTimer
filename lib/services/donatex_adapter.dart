import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:logging/logging.dart';
import '../models/donation.dart';
import 'donation_service_adapter.dart';
import 'log_manager.dart';

/// Адаптер для DonateX.
/// Использует SignalR WebSocket протокол.
class DonateXAdapter extends BaseDonationServiceAdapter {
  // ВАЖНО: negotiate и WebSocket должны идти на ОДИН И ТОТ ЖЕ хаб.
  // Живой виджет DonateX подключается к wss://donatex.gg/api/controls-hub
  // с параметрами id=<connectionToken>&access_token=<token>.
  static const String _hubName = 'controls-hub';
  static const String _negotiateUrl =
      'https://donatex.gg/api/$_hubName/negotiate?negotiateVersion=1';
  static const String _wsBaseUrl = 'wss://donatex.gg/api/$_hubName';

  final Logger _logger = Logger('DonateXAdapter');

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  String? _authToken;
  String? _widgetId;
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  int _nextInvocationId = 1;
  static const int _maxReconnectAttempts = 10;
  static const Duration _reconnectDelay = Duration(seconds: 5);
  static const Duration _heartbeatInterval = Duration(seconds: 10);

  // SignalR record separator
  static const String _recordSeparator = '\x1e';

  @override
  String get serviceName => 'DonateX';

  @override
  Future<void> connect(Map<String, dynamic> config) async {
    await disconnect();

    _authToken = config['token'] as String?;
    _widgetId = config['widgetId'] as String?;

    if (_authToken == null || _authToken!.isEmpty) {
      LogManager.warning('DonateX: токен не указан');
      updateStatus(ConnectionStatus.error);
      return;
    }

    if (_widgetId == null || _widgetId!.isEmpty) {
      LogManager.warning('DonateX: widget ID не указан');
      updateStatus(ConnectionStatus.error);
      return;
    }

    updateStatus(ConnectionStatus.connecting);
    LogManager.info('DonateX: подключение...');

    try {
      // Get connection token via negotiate
      LogManager.info('DonateX: получение connectionToken...');
      final connectionToken = await _negotiate();
      if (connectionToken == null) {
        LogManager.error('DonateX: не удалось получить connectionToken');
        updateStatus(ConnectionStatus.error);
        return;
      }
      LogManager.info('DonateX: connectionToken получен');

      // Connect via WebSocket
      await _initWebSocket(connectionToken);
    } catch (e, stackTrace) {
      _logger.severe('Error connecting to DonateX: $e\n$stackTrace');
      LogManager.error('DonateX: ошибка подключения - $e');
      updateStatus(ConnectionStatus.error);
    }
  }

  Future<String?> _negotiate() async {
    try {
      final response = await http.post(
        Uri.parse(_negotiateUrl),
        headers: {'Authorization': 'Bearer $_authToken'},
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return (data['connectionToken'] ?? data['connectionId']) as String?;
      }

      LogManager.error('DonateX: ошибка negotiate - ${response.statusCode}');
      return null;
    } catch (e) {
      LogManager.error('DonateX: ошибка запроса negotiate - $e');
      return null;
    }
  }

  Future<void> _initWebSocket(String connectionToken) async {
    try {
      // Закрываем предыдущее соединение, чтобы не копились дубли при реконнекте
      await _subscription?.cancel();
      _subscription = null;
      try {
        await _channel?.sink.close();
      } catch (_) {}
      _channel = null;

      final wsUrl =
          '$_wsBaseUrl?id=${Uri.encodeQueryComponent(connectionToken)}'
          '&access_token=${Uri.encodeQueryComponent(_authToken!)}';
      final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
      _channel = channel;

      // Ждём реального открытия сокета (раньше статус мог «зависнуть»)
      await channel.ready;
      LogManager.info('DonateX: WebSocket открыт');

      _subscription = channel.stream.listen(
        _handleMessage,
        onError: (error) {
          LogManager.error('DonateX: ошибка WebSocket - $error');
          updateStatus(ConnectionStatus.error);
          _scheduleReconnect();
        },
        onDone: () {
          final closeCode = _channel?.closeCode;
          final closeReason = _channel?.closeReason;
          LogManager.warning(
            'DonateX: соединение закрыто (code: $closeCode, reason: $closeReason)',
          );
          if (status != ConnectionStatus.disconnected) {
            updateStatus(ConnectionStatus.reconnecting);
            _scheduleReconnect();
          }
        },
      );

      _sendProtocolHandshake();
    } catch (e) {
      LogManager.error('DonateX: ошибка создания WebSocket - $e');
      updateStatus(ConnectionStatus.error);
      _scheduleReconnect();
    }
  }

  void _sendProtocolHandshake() {
    // SignalR protocol handshake
    final handshake = jsonEncode({'protocol': 'json', 'version': 1});
    _channel?.sink.add('$handshake$_recordSeparator');
    LogManager.info('DonateX: отправлен protocol handshake');
  }

  void _sendPing() {
    // Initial SignalR ping (type: 6) right after handshake ack.
    final ping = jsonEncode({'type': 6});
    _channel?.sink.add('$ping$_recordSeparator');
  }

  void _joinWidgetGroup() {
    // Join donation widget group
    final joinMsg = jsonEncode({
      'arguments': [_widgetId],
      'invocationId': _nextInvocationId.toString(),
      'target': 'JoinDonationWidgetGroup',
      'type': 1,
    });
    _nextInvocationId++;
    _channel?.sink.add('$joinMsg$_recordSeparator');
    LogManager.info('DonateX: подписка на виджет $_widgetId');
  }

  void _sendHeartbeat() {
    final heartbeat = jsonEncode({
      'arguments': <dynamic>[],
      'invocationId': _nextInvocationId.toString(),
      'target': 'Heartbeat',
      'type': 1,
    });
    _nextInvocationId++;
    _channel?.sink.add('$heartbeat$_recordSeparator');
  }

  void _startHeartbeatTimer() {
    _heartbeatTimer?.cancel();

    Future.delayed(const Duration(milliseconds: 500), () {
      if (_channel != null && status == ConnectionStatus.connected) {
        _sendHeartbeat();
      }
    });

    _heartbeatTimer = Timer.periodic(_heartbeatInterval, (_) {
      if (_channel != null && status == ConnectionStatus.connected) {
        _sendHeartbeat();
      }
    });
  }

  void _handleMessage(dynamic message) {
    final data = message.toString();
    LogManager.info(
      'DonateX: raw <- ${data.length > 300 ? '${data.substring(0, 300)}...' : data.replaceAll(_recordSeparator, '␞')}',
    );

    // Split by record separator (SignalR sends multiple messages)
    for (final part in data.split(_recordSeparator)) {
      if (part.trim().isEmpty) continue;

      try {
        final json = jsonDecode(part) as Map<String, dynamic>;

        // Empty {} response after handshake is normal
        if (json.isEmpty) {
          // Handshake acknowledged, send ping and join group
          _sendPing();
          _joinWidgetGroup();
          updateStatus(ConnectionStatus.connected);
          _reconnectAttempts = 0;
          _startHeartbeatTimer();
          LogManager.info('DonateX: подключено');
          continue;
        }

        // Ошибка handshake: {"error":"..."}
        if (json.containsKey('error') && !json.containsKey('type')) {
          LogManager.error('DonateX: handshake отклонён - ${json['error']}');
          updateStatus(ConnectionStatus.error);
          continue;
        }

        _processSignalRMessage(json);
      } catch (e) {
        LogManager.info('DonateX: не-JSON сообщение: $part');
      }
    }
  }

  void _processSignalRMessage(Map<String, dynamic> json) {
    final type = json['type'] as int?;
    final target = json['target'] as String?;

    // type 1 = invocation (donation or response)
    if (type == 1 && target == 'ReceiveDonation') {
      final arguments = json['arguments'] as List?;
      if (arguments != null && arguments.isNotEmpty) {
        _handleDonation(arguments[0] as Map<String, dynamic>);
      }
      return;
    }

    if (type == 1 &&
        (target == 'ServerTimeSync' || target == 'RefreshWidget')) {
      return;
    }

    // type 3 = completion (ответ на наш вызов, напр. JoinDonationWidgetGroup)
    if (type == 3) {
      final error = json['error'];
      if (error != null) {
        LogManager.error(
          'DonateX: сервер отклонил вызов (invocationId: ${json['invocationId']}): $error',
        );
      } else {
        LogManager.info(
          'DonateX: вызов ${json['invocationId']} выполнен: ${json['result'] ?? 'ok'}',
        );
      }
      return;
    }

    // type 6 = ping от сервера: отвечаем pong
    if (type == 6) {
      _sendPing();
      return;
    }

    // type 7 = close
    if (type == 7) {
      LogManager.warning(
        'DonateX: сервер закрыл соединение (${json['error'] ?? 'без причины'})',
      );
      _scheduleReconnect();
      return;
    }

    // Log other messages for debugging
    final logData = json.toString();
    LogManager.info(
      'DonateX: получено: ${logData.length > 200 ? '${logData.substring(0, 200)}...' : logData}',
    );
  }

  void _handleDonation(Map<String, dynamic> data) {
    try {
      final id =
          data['id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString();
      final username = data['username'] as String? ?? 'Anonymous';
      final amount = _parseDoubleField(data['amount']);
      final currency = data['currency'] as String? ?? 'RUB';
      final donationMessage = data['message'] as String?;

      final donation = Donation(
        id: '${serviceName}_$id',
        serviceName: serviceName,
        username: username,
        amount: amount,
        currency: currency,
        message: donationMessage,
        timestamp: DateTime.now(),
      );

      LogManager.info('DonateX: донат от $username - $amount $currency');
      emitDonation(donation);
    } catch (e, stackTrace) {
      LogManager.error('DonateX: ошибка обработки доната - $e');
      _logger.severe('Error: $e\n$stackTrace');
    }
  }

  double _parseDoubleField(dynamic value) {
    if (value == null) return 0.0;
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0.0;
    return 0.0;
  }

  void _scheduleReconnect() {
    if (_reconnectAttempts >= _maxReconnectAttempts) {
      LogManager.error('DonateX: превышено число попыток переподключения');
      updateStatus(ConnectionStatus.error);
      return;
    }

    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(
      _reconnectDelay * (_reconnectAttempts + 1),
      () async {
        _reconnectAttempts++;
        LogManager.info(
          'DonateX: попытка переподключения #$_reconnectAttempts',
        );
        updateStatus(ConnectionStatus.reconnecting);

        final connectionToken = await _negotiate();
        if (connectionToken != null) {
          await _initWebSocket(connectionToken);
        } else {
          _scheduleReconnect();
        }
      },
    );
  }

  @override
  Future<void> disconnect() async {
    LogManager.info('DonateX: отключение...');
    updateStatus(ConnectionStatus.disconnected);

    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    await _subscription?.cancel();
    await _channel?.sink.close();

    _channel = null;
    _subscription = null;
    _nextInvocationId = 1;
    LogManager.info('DonateX: отключено');
  }

  @override
  Future<void> dispose() async {
    await disconnect();
    await super.dispose();
  }
}
