import 'package:flutter/material.dart';

import '../models.dart';

/// Filtres de la rubrique « Mes achats » (huit rubriques demandées).
class OrderFilter {
  const OrderFilter(this.key, this.label, this.icon);

  final String key;
  final String label;
  final IconData icon;
}

const orderFilters = <OrderFilter>[
  OrderFilter('all', 'Toutes', Icons.list_alt_outlined),
  OrderFilter('pending', 'En attente de paiement', Icons.payment_outlined),
  OrderFilter('paid', 'Payées', Icons.check_circle_outline),
  OrderFilter('preparing', 'En préparation', Icons.inventory_2_outlined),
  OrderFilter(
    'carrier',
    'Remises au transporteur',
    Icons.local_shipping_outlined,
  ),
  OrderFilter('agency', "Disponibles à l'agence", Icons.store_outlined),
  OrderFilter('retrieved', 'Retirées', Icons.task_alt_outlined),
  OrderFilter('cancelled', 'Annulées', Icons.cancel_outlined),
];

bool isPendingPayment(Order order) {
  return !order.isPaid &&
      order.status != 'annulee' &&
      order.trackingStatus != 'annulee' &&
      !order.payments.any((p) => p.status == 'success');
}

bool matchesOrderFilter(Order order, String key) {
  switch (key) {
    case 'pending':
      return isPendingPayment(order);
    case 'paid':
      return order.isPaid && !order.hasTrackingException;
    case 'preparing':
      return order.trackingStatus == 'preparee';
    case 'carrier':
      return order.trackingStatus == 'remise_transporteur';
    case 'agency':
      return order.trackingStatus == 'disponible_agence';
    case 'retrieved':
      return order.trackingStatus == 'retiree' || order.status == 'recuperee';
    case 'cancelled':
      return order.trackingStatus == 'annulee' || order.status == 'annulee';
    default:
      return true;
  }
}
