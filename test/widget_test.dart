import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:stock_tracker/app.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets('Progress View app smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: ProgressPlusApp(),
      ),
    );

    // Let any initial frame settle
    await tester.pump();

    // Verify app title appears
    expect(find.text('Progress View'), findsOneWidget);
  });

  testWidgets('Pressing back on HomeShell triggers exit confirmation dialog', (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: ProgressPlusApp(),
      ),
    );
    await tester.pump();

    // Trigger back / pop
    final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
    await widgetsAppState.didPopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Verify exit confirmation dialog is displayed
    expect(find.text('Exit Progress View?'), findsOneWidget);
    expect(find.text('Are you sure you want to close and exit the application?'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Exit'), findsOneWidget);

    // Tap Cancel
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Dialog dismissed and app remains open
    expect(find.text('Exit Progress View?'), findsNothing);
  });
}
