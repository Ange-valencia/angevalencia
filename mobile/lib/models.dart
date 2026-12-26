import 'core/api_client.dart';

class User {
  final int id;
  final String fullName;
  final String? email;
  final String? phone;
  final String? whatsappNumber;
  final String role;
  final int? cityId;
  final int? preferredCompanyId;

  User({
    required this.id,
    required this.fullName,
    this.email,
    this.phone,
    this.whatsappNumber,
    this.role = 'client',
    this.cityId,
    this.preferredCompanyId,
  });

  factory User.fromJson(Map<String, dynamic> json) => User(
    id: json['id'],
    fullName: json['full_name'],
    email: json['email'],
    phone: json['phone'],
    whatsappNumber: json['whatsapp_number'],
    role: json['role'] ?? 'client',
    cityId: json['city_id'],
    preferredCompanyId: json['preferred_company_id'],
  );

  Map<String, dynamic> toJson() => {
    'full_name': fullName,
    'email': email,
    'phone': phone,
    'whatsapp_number': whatsappNumber,
    'city_id': cityId,
    'preferred_company_id': preferredCompanyId,
  };
}

class Category {
  final int id;
  final String name;
  final String? icon;
  final bool isClothing;
  final List<String> subcategories;

  Category({
    required this.id,
    required this.name,
    this.icon,
    this.isClothing = false,
    this.subcategories = const [],
  });

  factory Category.fromJson(Map<String, dynamic> json) => Category(
    id: json['id'],
    name: json['name'],
    icon: json['icon'],
    isClothing: json['is_clothing'] ?? false,
    subcategories: ((json['subcategories'] ?? []) as List).cast<String>(),
  );
}

class ProductSize {
  final int id;
  final String label;

  ProductSize({required this.id, required this.label});

  factory ProductSize.fromJson(Map<String, dynamic> json) =>
      ProductSize(id: json['id'], label: json['size_label']);
}

class ProductColor {
  final int id;
  final String label;

  ProductColor({required this.id, required this.label});

  factory ProductColor.fromJson(Map<String, dynamic> json) =>
      ProductColor(id: json['id'], label: json['color_label']);
}

class Product {
  final int id;
  final int? categoryId;
  final String? subcategory;
  final String name;
  final String? description;
  final String? shortDescription;
  final int priceXof;
  final String deliveryDelayText;
  final bool isFlashOffer;
  final int? flashDiscountPct;
  final DateTime? flashEndsAt;
  final int? promoPriceXof;
  final bool isPopular;
  final List<String> images;

  /// Miniatures alignées sur [images] (thumbnail_url du serveur si présente).
  final List<String> thumbImages;
  final List<ProductSize> sizes;
  final List<ProductColor> colors;
  final double? averageRating;
  final int reviewCount;

  /// Nombre d'avis par note ("1".."5"), fourni par l'API (avis publics).
  final Map<String, int> ratingDistribution;

  Product({
    required this.id,
    this.categoryId,
    this.subcategory,
    required this.name,
    this.description,
    this.shortDescription,
    required this.priceXof,
    this.deliveryDelayText = 'À confirmer',
    this.isFlashOffer = false,
    this.flashDiscountPct,
    this.flashEndsAt,
    this.isPopular = false,
    this.promoPriceXof,
    this.images = const [],
    this.thumbImages = const [],
    this.sizes = const [],
    this.colors = const [],
    this.averageRating,
    this.reviewCount = 0,
    this.ratingDistribution = const {},
  });

  int get priceEligible =>
      isFlashActive
          ? (priceXof * (100 - discount) / 100).round()
          : (hasPromo ? promoPriceXof! : priceXof);

  int get discount => flashDiscountPct ?? 0;

  /// Description courte affichée sur les cartes de l'accueil.
  ///
  /// Utilise `short_description` du serveur ; à défaut, extrait proprement la
  /// première phrase de `description` ; retombe sur le nom si aucune
  /// description n'est renseignée.
  String get cardDescription {
    final raw = (shortDescription ?? description ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (raw.isEmpty) return name;
    final first = RegExp(r'^[^.!?]{1,140}[.!?]?').firstMatch(raw)?.group(0)?.trim() ?? raw;
    if (first.length <= 120) return first;
    final cut = first.substring(0, 120);
    return '${cut.replaceFirst(RegExp(r'\s+\S*$'), '').trimRight()}…';
  }

  bool get hasPromo =>
      promoPriceXof != null && promoPriceXof! > 0 && promoPriceXof! < priceXof;

  bool get hasDiscount => isFlashActive || hasPromo;

  bool get isFlashActive =>
      isFlashOffer &&
      flashDiscountPct != null &&
      flashEndsAt != null &&
      flashEndsAt!.isAfter(DateTime.now());

  factory Product.fromJson(Map<String, dynamic> json) {
    // Images : tolère [{url, thumbnail_url}], [String] (ancien format) et
    // URLs relatives/anciennes absolues — toujours résolues en absolu.
    final imageList = <String>[];
    final thumbList = <String>[];
    for (final i in (json['images'] ?? []) as List) {
      final rawUrl = i is Map ? (i['url'] ?? '').toString() : i.toString();
      final url = ApiClient.resolveMediaUrl(rawUrl, ApiClient.baseUrl);
      if (url.isEmpty) continue;
      imageList.add(url);
      final rawThumb = i is Map ? (i['thumbnail_url'] ?? '').toString() : '';
      final thumb =
          rawThumb.isEmpty
              ? url
              : ApiClient.resolveMediaUrl(rawThumb, ApiClient.baseUrl);
      thumbList.add(thumb.isEmpty ? url : thumb);
    }
    return Product(
      id: json['id'],
      categoryId: json['category_id'],
      subcategory: json['subcategory'],
      name: json['name'],
      description: json['description'],
      shortDescription: json['short_description'],
      priceXof: json['price_xof'],
      deliveryDelayText: json['delivery_delay_text'] ?? 'À confirmer',
      isFlashOffer: json['is_flash_offer'] ?? false,
      flashDiscountPct: json['flash_discount_pct'],
      flashEndsAt:
          json['flash_ends_at'] != null
              ? DateTime.tryParse(json['flash_ends_at'])
              : null,
      promoPriceXof: json['promo_price_xof'],
      isPopular: json['is_popular'] ?? false,
      images: imageList,
      thumbImages: thumbList,
      sizes:
          ((json['sizes'] ?? []) as List)
              .map((s) => ProductSize.fromJson(s))
              .toList(),
      colors:
          ((json['colors'] ?? []) as List)
              .map((c) => ProductColor.fromJson(c))
              .toList(),
      averageRating:
          json['average_rating'] != null
              ? (json['average_rating'] as num).toDouble()
              : null,
      reviewCount: json['review_count'] ?? 0,
      ratingDistribution:
          (json['rating_distribution'] as Map<String, dynamic>? ?? const {})
              .map((key, value) => MapEntry(key, (value as num).toInt())),
    );
  }
}

class ProductReview {
  final int id;
  final int productId;
  final int rating;
  final String? comment;
  final String userName;
  final bool verifiedPurchase;
  final DateTime? createdAt;

  ProductReview({
    required this.id,
    required this.productId,
    required this.rating,
    this.comment,
    required this.userName,
    this.verifiedPurchase = true,
    this.createdAt,
  });

  factory ProductReview.fromJson(Map<String, dynamic> json) => ProductReview(
    id: json['id'],
    productId: json['product_id'],
    rating: json['rating'],
    comment: json['comment'],
    userName: json['user_name'] ?? 'Client AngeValencia',
    verifiedPurchase: json['verified_purchase'] ?? true,
    createdAt:
        json['created_at'] != null
            ? DateTime.tryParse(json['created_at'])
            : null,
  );
}

/// Synthèse publique des notes d'un produit (moyenne, nombre, répartition).
class ReviewSummary {
  final int productId;
  final double? average;
  final int count;
  final Map<String, int> distribution;

  ReviewSummary({
    required this.productId,
    this.average,
    this.count = 0,
    this.distribution = const {},
  });

  factory ReviewSummary.fromJson(Map<String, dynamic> json) => ReviewSummary(
    productId: json['product_id'],
    average:
        json['average'] != null ? (json['average'] as num).toDouble() : null,
    count: json['count'] ?? 0,
    distribution: (json['distribution'] as Map<String, dynamic>? ?? const {})
        .map((key, value) => MapEntry(key, (value as num).toInt())),
  );
}

class City {
  final int id;
  final String name;

  City({required this.id, required this.name});

  factory City.fromJson(Map<String, dynamic> json) =>
      City(id: json['id'], name: json['name']);
}

class TransportCompany {
  final int id;
  final String name;
  final int priority;

  TransportCompany({
    required this.id,
    required this.name,
    required this.priority,
  });

  factory TransportCompany.fromJson(Map<String, dynamic> json) =>
      TransportCompany(
        id: json['id'],
        name: json['name'],
        priority: json['priority'] ?? 99,
      );
}

class CityCompanies {
  final City city;
  final List<TransportCompany> companies;

  CityCompanies({required this.city, required this.companies});
}

class OrderItem {
  final int id;
  final int productId;
  final String productName;
  final String? sizeLabel;
  final String? colorLabel;
  final int unitPriceXof;
  final int quantity;
  final int lineTotalXof;

  OrderItem({
    required this.id,
    required this.productId,
    required this.productName,
    this.sizeLabel,
    this.colorLabel,
    required this.unitPriceXof,
    required this.quantity,
    required this.lineTotalXof,
  });

  factory OrderItem.fromJson(Map<String, dynamic> json) => OrderItem(
    id: json['id'],
    productId: json['product_id'],
    productName: json['product_name'],
    sizeLabel: json['size_label'],
    colorLabel: json['color_label'],
    unitPriceXof: json['unit_price_xof'],
    quantity: json['quantity'],
    lineTotalXof: json['line_total_xof'],
  );
}

class OrderStatus {
  final String status;
  final String? note;
  final DateTime? changedAt;

  OrderStatus({required this.status, this.note, this.changedAt});

  factory OrderStatus.fromJson(Map<String, dynamic> json) => OrderStatus(
    status: json['status'],
    note: json['note'],
    changedAt:
        json['changed_at'] != null
            ? DateTime.tryParse(json['changed_at'])
            : null,
  );
}

class PaymentInfo {
  final int id;
  final String type;
  final String method;
  final int amountXof;
  final String status;
  final String? operatorTransactionId;

  PaymentInfo({
    required this.id,
    required this.type,
    required this.method,
    required this.amountXof,
    required this.status,
    this.operatorTransactionId,
  });

  factory PaymentInfo.fromJson(Map<String, dynamic> json) => PaymentInfo(
    id: json['id'],
    type: json['type'],
    method: json['method'],
    amountXof: json['amount_xof'],
    status: json['status'],
    operatorTransactionId: json['operator_transaction_id'],
  );
}

class PaymentConfig {
  final String? orangeMoneyNumber;
  final String? waveNumber;
  final String? instructions;

  PaymentConfig({this.orangeMoneyNumber, this.waveNumber, this.instructions});

  factory PaymentConfig.fromJson(Map<String, dynamic> json) => PaymentConfig(
    orangeMoneyNumber: json['orange_money_number'],
    waveNumber: json['wave_number'],
    instructions: json['instructions'],
  );

  String? numberFor(String method) =>
      method == 'orange_money' ? orangeMoneyNumber : waveNumber;

  String labelFor(String method) =>
      method == 'orange_money' ? 'Orange Money' : 'Wave';
}

class Order {
  final int id;
  final String code;
  final String? uniqueCode;
  final String status;
  final String trackingStatus;
  final int totalProductXof;
  final int? shippingFeeXof;
  final String shippingFeeStatus;
  final int? cityId;
  final int? companyId;
  final String? pickupCode;
  final City? city;
  final TransportCompany? company;
  final DateTime? paidAt;
  final List<OrderItem> items;
  final List<OrderStatus> statusHistory;
  final List<PaymentInfo> payments;
  final DateTime? createdAt;

  Order({
    required this.id,
    required this.code,
    this.uniqueCode,
    required this.status,
    this.trackingStatus = 'attente_paiement',
    required this.totalProductXof,
    this.shippingFeeXof,
    this.shippingFeeStatus = 'pending',
    this.cityId,
    this.companyId,
    this.pickupCode,
    this.city,
    this.company,
    this.paidAt,
    this.items = const [],
    this.statusHistory = const [],
    this.payments = const [],
    this.createdAt,
  });

  /// Commande payée (paiement du produit confirmé automatiquement).
  bool get isPaid => paidAt != null;

  /// Reçu de transport disponible : compagnie réelle + code fourni par elle.
  bool get hasTransportReceipt =>
      company != null && (pickupCode ?? '').trim().isNotEmpty;

  bool get isTrackingArrived => trackingStatus == 'disponible_agence';

  bool get hasTrackingException =>
      trackingStatus == 'annulee' || trackingStatus == 'retour_entrepot';

  factory Order.fromJson(Map<String, dynamic> json) => Order(
    id: json['id'],
    code: json['code'],
    uniqueCode: json['unique_code'],
    status: json['status'],
    trackingStatus: normalizeTrackingStatus(
      json['tracking_status'] as String? ?? json['status'] as String? ?? '',
      paidAt:
          json['paid_at'] != null ? DateTime.tryParse(json['paid_at']) : null,
    ),
    totalProductXof: json['total_product_xof'],
    shippingFeeXof: json['shipping_fee_xof'],
    shippingFeeStatus: json['shipping_fee_status'] ?? 'pending',
    cityId: json['city_id'],
    companyId: json['company_id'],
    pickupCode: json['pickup_code'],
    city: json['city'] != null ? City.fromJson(json['city']) : null,
    company:
        json['company'] != null
            ? TransportCompany.fromJson(json['company'])
            : null,
    paidAt: json['paid_at'] != null ? DateTime.tryParse(json['paid_at']) : null,
    items:
        ((json['items'] ?? []) as List)
            .map((i) => OrderItem.fromJson(i))
            .toList(),
    statusHistory:
        ((json['status_history'] ?? []) as List)
            .map((s) => OrderStatus.fromJson(s))
            .toList(),
    payments:
        ((json['payments'] ?? []) as List)
            .map((p) => PaymentInfo.fromJson(p))
            .toList(),
    createdAt:
        json['created_at'] != null
            ? DateTime.tryParse(json['created_at'])
            : null,
  );
}

class AppNotification {
  final int id;
  final String type;
  final String title;
  final String? body;
  final bool isRead;
  final int? productId;
  final int? orderId;
  final DateTime? createdAt;

  AppNotification({
    required this.id,
    required this.type,
    required this.title,
    this.body,
    this.isRead = false,
    this.productId,
    this.orderId,
    this.createdAt,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) =>
      AppNotification(
        id: json['id'],
        type: json['type'],
        title: json['title'],
        body: json['body'],
        isRead: json['is_read'] ?? false,
        productId: json['product_id'],
        orderId: json['order_id'],
        createdAt:
            json['created_at'] != null
                ? DateTime.tryParse(json['created_at'])
                : null,
      );

  bool get isReviewReminder => type == 'review_reminder';
}

/// Libellés et ordre des étapes de suivi (alignés sur le backend).
const orderSteps = [
  'commande_recue',
  'achat_chine',
  'expedition',
  'en_transit',
  'arrivee_ci',
  'disponible_compagnie',
  'recuperee',
];

const orderStepLabels = {
  'commande_recue': 'En attente de paiement',
  'payee': 'Payée',
  'achat_chine': 'En préparation',
  'expedition': 'Remise au transporteur',
  'en_transit': 'Remise au transporteur',
  'arrivee_ci': 'Remise au transporteur',
  'disponible_compagnie': "Disponible à l'agence",
  'recuperee': 'Retirée',
  'retour_entrepot': 'Retour entrepôt',
  'annulee': 'Annulée',
};

/// Suivi client AngeValencia : 5 étapes internes, sans GPS ni livreur externe.
const trackingSteps = [
  'attente_paiement',
  'payee',
  'preparee',
  'remise_transporteur',
  'disponible_agence',
  'retiree',
];

const trackingStepLabels = {
  'attente_paiement': 'En attente de paiement',
  'payee': 'Payée',
  'preparee': 'En préparation',
  'remise_transporteur': 'Remise au transporteur',
  'disponible_agence': "Disponible à l'agence",
  'retiree': 'Retirée',
  'annulee': 'Commande annulée',
  'retour_entrepot': "Colis retourné à l'entrepôt",
};

String legacyTrackingStatus(String status) =>
    const {
      'commande_recue': 'attente_paiement',
      'confirmee': 'attente_paiement',
      'achat_chine': 'preparee',
      'expedition': 'remise_transporteur',
      'remise_livreur': 'remise_transporteur',
      'en_transit': 'remise_transporteur',
      'en_livraison': 'remise_transporteur',
      'arrivee_ci': 'remise_transporteur',
      'disponible_compagnie': 'disponible_agence',
      'arrivee_destination': 'disponible_agence',
      'recuperee': 'retiree',
      'en_preparation': 'preparee',
      'retour_entrepot': 'retour_entrepot',
      'annulee': 'annulee',
    }[status] ??
    status;

String normalizeTrackingStatus(String status, {DateTime? paidAt}) {
  if (status == 'confirmee' && paidAt != null) return 'payee';
  return legacyTrackingStatus(status);
}

String trackingLabel(String status) =>
    trackingStepLabels[legacyTrackingStatus(status)] ?? status;

// ---------------------------------------------------------------------------
// Assistance par écrit (chat client <-> boutique, aucun appel vocal/vidéo)
// ---------------------------------------------------------------------------

class ChatMessage {
  final int id;
  final int conversationId;
  final String senderType; // client|admin|robot|system
  final int? senderId;
  final String senderName;
  final String body;
  final int? mediaId;
  final String? mediaUrl;
  final String kind;
  final String? intent;
  final String status; // sent|draft|discarded
  final DateTime? deliveredAt;
  final DateTime? readAt;
  final DateTime? createdAt;

  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderType,
    this.senderId,
    this.senderName = '',
    this.body = '',
    this.mediaId,
    this.mediaUrl,
    this.kind = 'chat',
    this.intent,
    this.status = 'sent',
    this.deliveredAt,
    this.readAt,
    this.createdAt,
  });

  bool get isMine => senderType == 'client';
  bool get isRobot => senderType == 'robot';
  bool get isAdmin => senderType == 'admin';
  bool get isSystem => senderType == 'system';

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    id: json['id'] ?? 0,
    conversationId: json['conversation_id'] ?? 0,
    senderType: json['sender_type'] ?? 'system',
    senderId: json['sender_id'],
    senderName: json['sender_name'] ?? '',
    body: json['body'] ?? '',
    mediaId: json['media_id'],
    mediaUrl: json['media_url'],
    kind: json['kind'] ?? 'chat',
    intent: json['intent'],
    status: json['status'] ?? 'sent',
    deliveredAt:
        json['delivered_at'] != null
            ? DateTime.tryParse(json['delivered_at'])
            : null,
    readAt: json['read_at'] != null ? DateTime.tryParse(json['read_at']) : null,
    createdAt:
        json['created_at'] != null
            ? DateTime.tryParse(json['created_at'])
            : null,
  );
}

class ChatConversation {
  final int id;
  final int clientId;
  final String? subject;
  final String status; // open|closed
  final String mode; // human|robot|assistance (choisi)
  final String effectiveMode; // tient compte du robot global
  final bool robotGlobalEnabled;
  final bool needsHuman;
  final int? contextProductId;
  final int? contextOrderId;
  final String? contextProductName;
  final String? contextOrderCode;
  final DateTime? lastMessageAt;
  final DateTime? createdAt;
  final int unreadForClient;
  final int unreadForAdmin;
  final int pendingDrafts;
  final ChatMessage? lastMessage;

  const ChatConversation({
    required this.id,
    required this.clientId,
    this.subject,
    this.status = 'open',
    this.mode = 'robot',
    this.effectiveMode = 'robot',
    this.robotGlobalEnabled = true,
    this.needsHuman = false,
    this.contextProductId,
    this.contextOrderId,
    this.contextProductName,
    this.contextOrderCode,
    this.lastMessageAt,
    this.createdAt,
    this.unreadForClient = 0,
    this.unreadForAdmin = 0,
    this.pendingDrafts = 0,
    this.lastMessage,
  });

  bool get isClosed => status == 'closed';
  String get title =>
      (subject != null && subject!.trim().isNotEmpty)
          ? subject!
          : 'Conversation avec AngeValencia';

  factory ChatConversation.fromJson(Map<String, dynamic> json) =>
      ChatConversation(
        id: json['id'] ?? 0,
        clientId: json['client_id'] ?? 0,
        subject: json['subject'],
        status: json['status'] ?? 'open',
        mode: json['mode'] ?? 'robot',
        effectiveMode: json['effective_mode'] ?? json['mode'] ?? 'robot',
        robotGlobalEnabled: json['robot_global_enabled'] ?? true,
        needsHuman: json['needs_human'] ?? false,
        contextProductId: json['context_product_id'],
        contextOrderId: json['context_order_id'],
        contextProductName: json['context_product_name'],
        contextOrderCode: json['context_order_code'],
        lastMessageAt:
            json['last_message_at'] != null
                ? DateTime.tryParse(json['last_message_at'])
                : null,
        createdAt:
            json['created_at'] != null
                ? DateTime.tryParse(json['created_at'])
                : null,
        unreadForClient: json['unread_for_client'] ?? 0,
        unreadForAdmin: json['unread_for_admin'] ?? 0,
        pendingDrafts: json['pending_drafts'] ?? 0,
        lastMessage:
            json['last_message'] != null
                ? ChatMessage.fromJson(
                  Map<String, dynamic>.from(json['last_message'] as Map),
                )
                : null,
      );
}

/// Libellé du mode de conversation côté client.
String chatModeLabel(String effectiveMode) => switch (effectiveMode) {
  'robot' => 'Assistant automatique',
  'assistance' => 'Assistant + équipe',
  _ => 'Équipe AngeValencia',
};

/// Statistiques réelles d'une campagne publicitaire (visibilités / clics).
class AdStats {
  final int views;
  final int clicks;
  final double ctr;

  const AdStats({this.views = 0, this.clicks = 0, this.ctr = 0});

  factory AdStats.fromJson(Map<String, dynamic> json) => AdStats(
        views: (json['views'] ?? 0) as int,
        clicks: (json['clicks'] ?? 0) as int,
        ctr: ((json['ctr'] ?? 0) as num).toDouble(),
      );
}

/// Campagne publicitaire d'un partenaire, diffusée sur l'accueil client.
class AdCampaign {
  final int id;
  final int partnerId;
  final String partnerName;
  final bool partnerIsActive;
  final String title;
  final String? subtitle;
  final String imageUrl;
  final String? partnerLogoUrl;
  final String ctaLabel;
  final String targetType;
  final int? targetProductId;
  final String? targetUrl;
  final AdStats stats;

  AdCampaign({
    required this.id,
    required this.partnerId,
    required this.partnerName,
    this.partnerIsActive = true,
    required this.title,
    this.subtitle,
    required this.imageUrl,
    this.partnerLogoUrl,
    this.ctaLabel = 'Voir l’offre',
    this.targetType = 'none',
    this.targetProductId,
    this.targetUrl,
    this.stats = const AdStats(),
  });

  factory AdCampaign.fromJson(Map<String, dynamic> json) {
    final image = (json['image_url'] ?? '').toString();
    final logo = json['partner_logo_url']?.toString();
    return AdCampaign(
      id: json['id'],
      partnerId: json['partner_id'],
      partnerName: (json['partner_name'] ?? 'Partenaire').toString(),
      partnerIsActive: json['partner_is_active'] ?? true,
      title: (json['title'] ?? '').toString(),
      subtitle: json['subtitle']?.toString(),
      imageUrl: ApiClient.resolveMediaUrl(image, ApiClient.baseUrl),
      partnerLogoUrl:
          logo == null || logo.isEmpty
              ? null
              : ApiClient.resolveMediaUrl(logo, ApiClient.baseUrl),
      ctaLabel: (json['cta_label'] ?? 'Voir l’offre').toString(),
      targetType: (json['target_type'] ?? 'none').toString(),
      targetProductId: json['target_product_id'],
      targetUrl: json['target_url']?.toString(),
      stats:
          json['stats'] is Map<String, dynamic>
              ? AdStats.fromJson(json['stats'] as Map<String, dynamic>)
              : const AdStats(),
    );
  }
}
