// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sip_phone/main.dart';

void main() {
  testWidgets('dialer requires SIP sign-in before starting a call', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const SipPhoneApp());

    expect(find.text('Softphone'), findsOneWidget);
    await tester.ensureVisible(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, '123');
    await tester.pump();

    final callButton = find.text('Call');
    await tester.ensureVisible(callButton);
    await tester.tap(callButton);
    await tester.pump();

    expect(find.text('Sign in before calling.'), findsOneWidget);
  });
}
