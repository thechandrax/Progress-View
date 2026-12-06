import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'central_server_client.dart';

/// Top-level background handler required by Firebase Messaging for terminated/background delivery.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (_) {}
}

/// Manages Firebase initialization, FCM device token registration, foreground/tap routing.
class FcmPushService {
  FcmPushService._();
  static final FcmPushService instance = FcmPushService._();

  bool _initialized = false;
  Map<String, String>? _pendingInitialChart;
  final StreamController<Map<String, String>> _chartNavController =
      StreamController<Map<String, String>>.broadcast();

  Stream<Map<String, String>> get chartNavigationStream => _chartNavController.stream;

  Map<String, String>? consumePendingInitialChart() {
    final pending = _pendingInitialChart;
    _pendingInitialChart = null;
    return pending;
  }

  Future<void> initialize() async {
    if (_initialized ||
        kIsWeb ||
        Platform.environment.containsKey('FLUTTER_TEST') ||
        (!Platform.isAndroid && !Platform.isIOS)) {
      return;
    }

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      messaging.onRegistered.listen((newToken) {
        if (newToken.trim().isNotEmpty) {
          CentralServerClient.instance.updateFcmToken(newToken);
        }
      });
      await messaging.register();

      // Foreground FCM fallback: show native alert banner if live WebSocket stream is offline.
      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        if (CentralServerClient.instance.isWsConnected) return;
        final notif = message.notification;
        final data = message.data;
        final title = notif?.title ?? data['title']?.toString() ?? 'Progress View Alert';
        final body = notif?.body ?? data['body']?.toString() ?? '';
        final symbol = data['open_chart_symbol']?.toString() ?? '';
        final exchange = data['open_chart_exchange']?.toString() ?? 'NSE';
        final tf = data['open_chart_timeframe']?.toString() ?? 'm1';

        CentralServerClient.instance.showSystemNotification(
          title: title,
          body: body,
          description: 'Cloud Push • $tf',
          symbol: symbol,
          exchange: exchange,
          timeframe: tf,
        );
      });

      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        final nav = _extractChartNav(message.data);
        if (nav != null) {
          _chartNavController.add(nav);
        }
      });

      final initialMsg = await messaging.getInitialMessage();
      if (initialMsg != null) {
        final nav = _extractChartNav(initialMsg.data);
        if (nav != null) {
          _pendingInitialChart = nav;
        }
      }

      _initialized = true;
    } catch (_) {
      // Non-fatal fallback: device continues with local monitor & WS stream.
    }
  }

  Map<String, String>? _extractChartNav(Map<String, dynamic> data) {
    final sym = data['open_chart_symbol']?.toString().trim().toUpperCase() ?? '';
    if (sym.isEmpty) return null;
    final ex = data['open_chart_exchange']?.toString().trim().toUpperCase() ?? 'NSE';
    final tf = data['open_chart_timeframe']?.toString().trim() ?? 'm1';
    return {'symbol': sym, 'exchange': ex, 'timeframe': tf};
  }
}
