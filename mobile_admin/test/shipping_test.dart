import 'package:flutter_test/flutter_test.dart';

import 'package:angevalencia_admin/models.dart';
import 'package:angevalencia_admin/whatsapp.dart';

OrderInfo _order({String? pickupCode, String? companyName}) => OrderInfo(
      id: 1,
      code: 'AV-2026-0001',
      status: 'expedition',
      totalProductXof: 10000,
      pickupCode: pickupCode,
      company: companyName == null
          ? null
          : TransportCompany(id: 1, name: companyName, priority: 1),
    );

void main() {
  test('le reçu exige la compagnie réelle et le code fourni par elle', () {
    expect(_order().hasTransportReceipt, isFalse);
    expect(
      _order(companyName: 'UTB').hasTransportReceipt,
      isFalse,
      reason: 'AngeValencia ne génère jamais de code',
    );
    expect(
      _order(pickupCode: '   ').hasTransportReceipt,
      isFalse,
    );
    expect(
      _order(pickupCode: 'UTB-12345', companyName: 'UTB').hasTransportReceipt,
      isTrue,
    );
  });

  test('la commande admin lit le code et la compagnie renvoyés par API', () {
    final order = OrderInfo.fromJson({
      'id': 7,
      'code': 'AV-2026-0007',
      'status': 'expedition',
      'tracking_status': 'remise_livreur',
      'total_product_xof': 5000,
      'shipping_fee_status': 'pending',
      'city_id': 3,
      'company_id': 2,
      'pickup_code': 'CTE-9988',
      'company': {'id': 2, 'name': 'CTE', 'priority': 2},
      'items': [],
      'payments': [],
      'tracking_history': [],
    });

    expect(order.pickupCode, 'CTE-9988');
    expect(order.company?.name, 'CTE');
    expect(order.hasTransportReceipt, isTrue);
  });

  test('le reçu WhatsApp affiche la compagnie et le code exact', () {
    final message = buildTransportReceiptMessage(
      clientName: 'Awa',
      orderCode: 'AV-2026-0001',
      company: 'SBTA',
      pickupCode: 'SBTA-4455',
      city: 'Daloa',
    );

    expect(message, contains('SBTA'));
    expect(message, contains('SBTA-4455'));
    expect(message, contains('Daloa'));
    expect(message, contains('AngeValencia ne génère pas ce code'));
  });
}
