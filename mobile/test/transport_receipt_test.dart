import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia/models.dart';
import 'package:angevalencia/theme.dart';
import 'package:angevalencia/widgets/transport_receipt.dart';

Order _order({String? pickupCode, TransportCompany? company}) => Order(
      id: 1,
      code: 'AV-2026-0001',
      status: 'expedition',
      totalProductXof: 10000,
      pickupCode: pickupCode,
      company: company,
    );

void main() {
  testWidgets('le client voit la compagnie et le code fourni par elle', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAngeValenciaTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TransportReceipt(
              order: _order(
                pickupCode: 'UTB-7788',
                company: TransportCompany(id: 1, name: 'UTB', priority: 1),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Reçu de transport'), findsOneWidget);
    expect(find.text('UTB'), findsOneWidget);
    expect(find.text('UTB-7788'), findsOneWidget);
    expect(find.textContaining('AngeValencia ne le crée pas'), findsOneWidget);
  });

  testWidgets('aucun reçu sans compagnie ou sans code réel', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAngeValenciaTheme(),
        home: Scaffold(
          body: TransportReceipt(
            order: _order(
              company: TransportCompany(id: 1, name: 'UTB', priority: 1),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Reçu de transport'), findsNothing);
    expect(find.text('UTB'), findsNothing);
  });
}
