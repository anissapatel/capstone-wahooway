/// Widget tests for the WahooWay mobile app.
/// Tests basic UI behavior such as widget rendering and user interactions.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile/main.dart';

void main() {
  /// Tests that the counter increments when the floating action button is tapped.
  testWidgets('Counter increments smoke test', (WidgetTester tester) async {
    // Build the app and trigger initial frame rendering
    await tester.pumpWidget(const MyApp());

    // Verify that counter starts at 0
    expect(find.text('0'), findsOneWidget);
    expect(find.text('1'), findsNothing);

    // Tap the '+' icon button
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();

    // Verify that counter has incremented to 1
    expect(find.text('0'), findsNothing);
    expect(find.text('1'), findsOneWidget);
  });
}
