import 'dart:async' show unawaited;
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'core/notifications/technical_alert_service.dart';
import 'core/sync/central_server_client.dart';
import 'core/sync/fcm_push_service.dart';
import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CentralServerClient.instance.ensureLoaded();
  unawaited(
    FcmPushService.instance.initialize().then((_) {
      return TechnicalAlertService.instance.syncToNative(
        pushToCloud: !CentralServerClient.instance.isLoggedIn,
      );
    }),
  );

  // Initialize SQLite FFI for Web and Desktop environments
  if (kIsWeb) {
    databaseFactory = databaseFactoryFfiWeb;
  } else if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  runApp(
    const ProviderScope(
      child: ProgressPlusApp(),
    ),
  );
}
