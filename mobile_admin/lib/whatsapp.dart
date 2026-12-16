import '../core/api_client.dart';
import 'models.dart';

/// Modèles de messages WhatsApp pré-remplis, un par statut de livraison.
/// [Nom], [ville], [compagnie] et [Code] sont remplacés automatiquement.
const whatsappStatusTemplates = {
  'commande_recue':
      'Bonjour [Nom], nous avons bien reçu votre commande sur AngeValencia. '
      'Votre paiement produit est en attente de vérification. Merci de votre confiance ! 🙏',
  'achat_chine':
      'Bonjour [Nom], votre produit est disponible en Côte d\'Ivoire et votre '
      'commande est en préparation. Nous vous tiendrons informé(e) à chaque étape.',
  'payee':
      'Bonjour [Nom], le paiement de vos produits pour la commande [Code] est confirmé. '
      'Nous préparons votre colis.',
  'en_preparation': 'Bonjour [Nom], votre commande [Code] est en préparation.',
  'remise_transporteur':
      'Bonjour [Nom], votre colis [Code] a été remis à [compagnie] pour '
      'acheminement vers [ville]. Les frais de transport seront réglés '
      'directement à la compagnie lors du retrait.',
  'expedition':
      'Bonjour [Nom], votre colis [Code] a été remis à [compagnie] 📦 pour '
      'retrait à son agence de [ville]. Les frais de transport se règlent '
      'directement auprès de la compagnie.',
  'arrivee_ci':
      'Bonjour [Nom], votre colis [Code] est en cours d\'acheminement vers '
      'l\'agence [compagnie] de [ville].',
  'disponible_compagnie':
      'Bonjour [Nom], votre colis est disponible à l\'agence [compagnie] '
      'de [ville]. Code de récupération fourni par la compagnie : '
      '[CodeRecuperation]. Présentez ce reçu ou ce code au guichet. Les frais '
      'de transport se règlent directement auprès de la compagnie au retrait. '
      'Merci d\'avoir choisi AngeValencia !',
  'disponible_agence':
      'Bonjour [Nom], votre colis est disponible à l\'agence [compagnie] '
      'de [ville]. Code communiqué par la compagnie : [CodeRecuperation]. '
      'Les frais de transport sont à régler directement à la compagnie au retrait.',
  'retiree':
      'Bonjour [Nom], le colis de votre commande [Code] a été retiré. Merci !',
};

/// Reçu de transport envoyé au client : compagnie réelle + code fourni par
/// elle. Le gérant de la gare vérifie ce code dans le système de sa compagnie.
String buildTransportReceiptMessage({
  required String clientName,
  required String orderCode,
  required String company,
  required String pickupCode,
  String? city,
}) {
  final name =
      clientName.trim().isEmpty ? 'cher(e) client(e)' : clientName.trim();
  final companyLabel =
      company.trim().isEmpty ? 'compagnie de transport' : company.trim();
  final cityLabel = (city ?? '').trim();
  final place = cityLabel.isEmpty ? '' : ' à $cityLabel';
  return 'Bonjour $name, voici votre reçu de transport AngeValencia.\n'
      'Commande : $orderCode\n'
      'Compagnie : $companyLabel$place\n'
      'Code de récupération : ${pickupCode.trim()}\n'
      'Présentez ce reçu ou ce code au guichet de la compagnie. '
      'Le gérant vérifie le code dans le système de sa compagnie, puis vous '
      'remet le colis. AngeValencia ne génère pas ce code.';
}

String _genericMessage(String status) =>
    'Bonjour [Nom], le statut de votre commande [Code] vient de passer à : '
    '${statusLabel(status)}.';

/// Construit le message WhatsApp pour un statut, en substituant les
/// placeholders [Nom], [ville], [compagnie] et [Code].
String buildWhatsAppMessage(
  String status, {
  required String clientName,
  required String orderCode,
  String? city,
  String? company,
  String? pickupCode,
}) {
  final base = whatsappStatusTemplates[status] ?? _genericMessage(status);
  final companyName = (company ?? '').trim();
  final cityName = (city ?? '').trim();
  final code = (pickupCode ?? '').trim();
  return base
      .replaceAll(
        '[Nom]',
        clientName.trim().isEmpty ? 'cher(e) client(e)' : clientName.trim(),
      )
      .replaceAll('[ville]', cityName.isEmpty ? 'votre ville' : cityName)
      .replaceAll(
        '[compagnie]',
        companyName.isEmpty ? 'compagnie de transport' : companyName,
      )
      .replaceAll(
        '[CodeRecuperation]',
        code.isEmpty ? 'à demander à la compagnie' : code,
      )
      .replaceAll('[Code]', orderCode);
}

/// Convertit un numéro (0708091011, +2250708091011…) en format wa.me (225…).
String normalizeWhatsAppNumber(String? raw) {
  if (raw == null) return '';
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return '';
  if (digits.length == 8) return '225$digits';
  if (digits.startsWith('0')) return '225${digits.substring(1)}';
  return digits;
}

final Map<int, String> _cityNames = {};
final Map<int, String> _companyNames = {};
bool _placesLoaded = false;

/// Charge (une fois, en cache) la correspondance id → nom des villes et des
/// compagnies, pour remplacer [ville] et [compagnie] dans les messages.
Future<void> loadPlaceNames(ApiClient api) async {
  if (_placesLoaded) return;
  try {
    final res = await api.get('/transport/cities');
    _cityNames.clear();
    _companyNames.clear();
    for (final entry in (res as List).cast<Map>()) {
      final city = entry['city'];
      if (city is Map) _cityNames[city['id'] as int] = city['name'] as String;
      for (final c in (entry['companies'] as List? ?? const []).cast<Map>()) {
        _companyNames[c['id'] as int] = c['name'] as String;
      }
    }
    _placesLoaded = true;
  } catch (_) {
    // Silencieux : on garde les noms connus (éventuellement vides).
  }
}

String cityName(int? cityId) => cityId == null ? '' : _cityNames[cityId] ?? '';
String companyName(int? companyId) =>
    companyId == null ? '' : _companyNames[companyId] ?? '';
