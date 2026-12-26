import 'core/api_client.dart';

class Payment {
  final int id;
  final String type;
  final String method;
  final int amountXof;
  final String status;
  final String? operatorTransactionId;
  final String? payerNumber;
  final int? amountReceivedXof;

  Payment({
    required this.id,
    required this.type,
    required this.method,
    required this.amountXof,
    required this.status,
    this.operatorTransactionId,
    this.payerNumber,
    this.amountReceivedXof,
  });

  factory Payment.fromJson(Map<String, dynamic> json) => Payment(
    id: json['id'],
    type: json['type'],
    method: json['method'],
    amountXof: json['amount_xof'],
    status: json['status'],
    operatorTransactionId: json['operator_transaction_id'],
    payerNumber: json['payer_number'],
    amountReceivedXof: json['amount_received_xof'],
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
}

class TransportCompany {
  final int id;
  final String name;
  final int priority;

  TransportCompany({required this.id, required this.name, this.priority = 99});

  factory TransportCompany.fromJson(Map<String, dynamic> json) =>
      TransportCompany(
        id: json['id'],
        name: json['name'],
        priority: json['priority'] ?? 99,
      );
}

class AdminUser {
  final int id;
  final String fullName;
  final String? email;
  final String? phone;
  final String? whatsappNumber;
  final String role;

  AdminUser({
    required this.id,
    required this.fullName,
    this.email,
    this.phone,
    this.whatsappNumber,
    this.role = 'client',
  });

  factory AdminUser.fromJson(Map<String, dynamic> json) => AdminUser(
    id: json['id'],
    fullName: json['full_name'],
    email: json['email'],
    phone: json['phone'],
    whatsappNumber: json['whatsapp_number'],
    role: json['role'] ?? 'client',
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'full_name': fullName,
    'email': email,
    'phone': phone,
    'whatsapp_number': whatsappNumber,
    'role': role,
  };
}

class Category {
  final int id;
  final String name;
  final String? icon;
  final bool isClothing;
  final int sortOrder;
  final List<String> subcategories;

  Category({
    required this.id,
    required this.name,
    this.icon,
    this.isClothing = false,
    this.sortOrder = 0,
    this.subcategories = const [],
  });

  factory Category.fromJson(Map<String, dynamic> json) => Category(
    id: json['id'],
    name: json['name'],
    icon: json['icon'],
    isClothing: json['is_clothing'] ?? false,
    sortOrder: json['sort_order'] ?? 0,
    subcategories: ((json['subcategories'] ?? []) as List).cast<String>(),
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'icon': icon,
    'is_clothing': isClothing,
    'sort_order': sortOrder,
    'is_active': true,
  };
}

class Product {
  final int id;
  final int? categoryId;
  final String? subcategory;
  final String name;
  final String? description;
  final int priceXof;
  final int? promoPriceXof;
  final String deliveryDelayText;
  final bool isFlashOffer;
  final int? flashDiscountPct;
  final DateTime? flashEndsAt;
  final bool isPopular;
  final bool isActive;
  final List<String> images;

  /// Miniatures alignées sur [images] (thumbnail_url du serveur si présente).
  final List<String> thumbImages;
  final List<String> sizes;
  final List<String> colors;

  Product({
    required this.id,
    this.categoryId,
    this.subcategory,
    required this.name,
    this.description,
    required this.priceXof,
    this.promoPriceXof,
    this.deliveryDelayText = 'À confirmer',
    this.isFlashOffer = false,
    this.flashDiscountPct,
    this.flashEndsAt,
    this.isPopular = false,
    this.isActive = true,
    this.images = const [],
    this.thumbImages = const [],
    this.sizes = const [],
    this.colors = const [],
    this.purchasePriceXof,
    this.stockTracking = false,
    this.stockOnHand = 0,
    this.stockAvailable = 0,
    this.inStock = true,
  });

  final int? purchasePriceXof;
  final bool stockTracking;

  /// Stock réel renvoyé par le serveur (robot intelligent de stock).
  final int stockOnHand;
  final int stockAvailable;
  final bool inStock;

  bool get hasPromo =>
      promoPriceXof != null && promoPriceXof! > 0 && promoPriceXof! < priceXof;

  factory Product.fromJson(Map<String, dynamic> json) {
    // Images : tolère [{url, thumbnail_url}] (actuel), [String] (ancien) et
    // URLs relatives/anciennes absolues — toujours résolues en absolu https.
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
      priceXof: json['price_xof'],
      promoPriceXof: json['promo_price_xof'],
      deliveryDelayText: json['delivery_delay_text'] ?? 'À confirmer',
      isFlashOffer: json['is_flash_offer'] ?? false,
      flashDiscountPct: json['flash_discount_pct'],
      flashEndsAt:
          json['flash_ends_at'] != null
              ? DateTime.tryParse(json['flash_ends_at'])
              : null,
      isPopular: json['is_popular'] ?? false,
      isActive: json['is_active'] ?? true,
      images: imageList,
      thumbImages: thumbList,
      sizes:
          ((json['sizes'] ?? []) as List)
              .map((s) => s['size_label'] as String)
              .toList(),
      colors:
          ((json['colors'] ?? []) as List)
              .map((c) => c['color_label'] as String)
              .toList(),
      purchasePriceXof: json['purchase_price_xof'],
      stockTracking: json['stock_tracking'] ?? false,
      stockOnHand: json['stock_on_hand'] ?? 0,
      stockAvailable: json['stock_available'] ?? 0,
      inStock: json['in_stock'] ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
    'category_id': categoryId,
    'subcategory': subcategory,
    'name': name,
    'description': description,
    'price_xof': priceXof,
    'promo_price_xof': hasPromo ? promoPriceXof : null,
    'delivery_delay_text': deliveryDelayText,
    'is_flash_offer': isFlashOffer,
    'flash_discount_pct': isFlashOffer ? flashDiscountPct : null,
    'flash_ends_at':
        isFlashOffer && flashEndsAt != null
            ? flashEndsAt!.toIso8601String()
            : null,
    'is_popular': isPopular,
    'is_active': isActive,
    // Forme canonique stockée serveur : relative /api/media/{id} pour
    // nos médias (jamais de scheme/host figé), URL externe inchangée.
    'images': images.map((u) => ApiClient.canonicalMediaPath(u) ?? u).toList(),
    'sizes': sizes,
    'colors': colors,
    'purchase_price_xof': purchasePriceXof,
    'stock_tracking': stockTracking,
  };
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

class OrderTrackingEvent {
  final String status;
  final String? note;
  final String? changedByName;
  final DateTime? changedAt;

  OrderTrackingEvent({
    required this.status,
    this.note,
    this.changedByName,
    this.changedAt,
  });

  factory OrderTrackingEvent.fromJson(Map<String, dynamic> json) =>
      OrderTrackingEvent(
        status: json['status'],
        note: json['note'],
        changedByName: json['changed_by_name'],
        changedAt:
            json['changed_at'] != null
                ? DateTime.tryParse(json['changed_at'])
                : null,
      );
}

class OrderInfo {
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
  final TransportCompany? company;
  final AdminUser? user;
  final List<OrderItem> items;
  final List<Payment> payments;
  final List<OrderTrackingEvent> trackingHistory;
  final DateTime? createdAt;

  OrderInfo({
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
    this.company,
    this.user,
    this.items = const [],
    this.payments = const [],
    this.trackingHistory = const [],
    this.createdAt,
  });

  /// Expédition enregistrée : une compagnie réelle + le code qu'elle a fourni.
  bool get hasTransportReceipt =>
      company != null && (pickupCode ?? '').trim().isNotEmpty;

  factory OrderInfo.fromJson(Map<String, dynamic> json) => OrderInfo(
    id: json['id'],
    code: json['code'],
    uniqueCode: json['unique_code'],
    status: json['status'],
    trackingStatus: legacyTrackingStatus(
      json['tracking_status'] as String? ?? json['status'] as String? ?? '',
    ),
    totalProductXof: json['total_product_xof'],
    shippingFeeXof: json['shipping_fee_xof'],
    shippingFeeStatus: json['shipping_fee_status'] ?? 'pending',
    cityId: json['city_id'],
    companyId: json['company_id'],
    pickupCode: json['pickup_code'],
    company:
        json['company'] != null
            ? TransportCompany.fromJson(json['company'])
            : null,
    user: json['user'] != null ? AdminUser.fromJson(json['user']) : null,
    items:
        ((json['items'] ?? []) as List)
            .map((i) => OrderItem.fromJson(i))
            .toList(),
    payments:
        ((json['payments'] ?? []) as List)
            .map((p) => Payment.fromJson(p))
            .toList(),
    trackingHistory:
        ((json['tracking_history'] ?? []) as List)
            .map((e) => OrderTrackingEvent.fromJson(e))
            .toList(),
    createdAt:
        json['created_at'] != null
            ? DateTime.tryParse(json['created_at'])
            : null,
  );
}

const orderStatusLabels = {
  'commande_recue': 'En attente de paiement',
  'achat_chine': 'En préparation',
  'payee': 'Payée',
  'en_preparation': 'En préparation',
  'expedition': 'Remise au transporteur',
  'remise_transporteur': 'Remise au transporteur',
  'en_transit': 'Remise au transporteur',
  'arrivee_ci': 'Remise au transporteur',
  'disponible_compagnie': "Disponible à l'agence",
  'disponible_agence': "Disponible à l'agence",
  'recuperee': 'Retirée',
  'retiree': 'Retirée',
  'retour_entrepot': 'Retour entrepôt',
  'annulee': 'Annulée',
};

String statusLabel(String status) => orderStatusLabels[status] ?? status;

const orderWorkflowStatusLabels = {
  'commande_recue': 'En attente de paiement',
  'payee': 'Payée',
  'en_preparation': 'En préparation',
  'remise_transporteur': 'Remise au transporteur',
  'disponible_agence': "Disponible à l'agence",
  'retiree': 'Retirée',
  'retour_entrepot': 'Retour entrepôt',
  'annulee': 'Annulée',
};

String normalizeOrderStatus(String status) =>
    const {
      'commande_recue': 'attente_paiement',
      'achat_chine': 'en_preparation',
      'expedition': 'remise_transporteur',
      'en_transit': 'remise_transporteur',
      'arrivee_ci': 'remise_transporteur',
      'disponible_compagnie': 'disponible_agence',
      'recuperee': 'retiree',
    }[status] ??
    status;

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

String trackingLabel(String status) =>
    trackingStepLabels[legacyTrackingStatus(status)] ?? status;

String legacyTrackingStatus(String status) =>
    const {
      'commande_recue': 'attente_paiement',
      'confirmee': 'attente_paiement',
      'payee': 'payee',
      'achat_chine': 'preparee',
      'en_preparation': 'preparee',
      'remise_transporteur': 'remise_transporteur',
      'expedition': 'remise_transporteur',
      'remise_livreur': 'remise_transporteur',
      'en_transit': 'remise_transporteur',
      'en_livraison': 'remise_transporteur',
      'arrivee_ci': 'remise_transporteur',
      'disponible_compagnie': 'disponible_agence',
      'disponible_agence': 'disponible_agence',
      'arrivee_destination': 'disponible_agence',
      'recuperee': 'retiree',
      'retiree': 'retiree',
      'retour_entrepot': 'retour_entrepot',
      'annulee': 'annulee',
    }[status] ??
    status;

String? nextTrackingStatus(String status) {
  final index = trackingSteps.indexOf(status);
  if (index < 0) return trackingSteps.first;
  if (index + 1 >= trackingSteps.length) return null;
  return trackingSteps[index + 1];
}

String formatDate(DateTime? t) {
  if (t == null) return '';
  final d = t.toLocal();
  final h = d.hour.toString().padLeft(2, '0');
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} $h:$m';
}

// ---------------------------------------------------------------------------
// Centre de communication (chat écrit client <-> boutique + robot IA)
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

  ChatMessage({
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

  bool get isClient => senderType == 'client';
  bool get isAdmin => senderType == 'admin';
  bool get isRobot => senderType == 'robot';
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

class ChatClient {
  final int id;
  final String fullName;
  final String? phone;
  final String? email;

  ChatClient({
    required this.id,
    required this.fullName,
    this.phone,
    this.email,
  });

  factory ChatClient.fromJson(Map<String, dynamic> json) => ChatClient(
    id: json['id'] ?? 0,
    fullName: json['full_name'] ?? '',
    phone: json['phone'],
    email: json['email'],
  );
}

class ChatConversation {
  final int id;
  final int clientId;
  final String? subject;
  final String status; // open|closed
  final String mode; // human|robot|assistance
  final String effectiveMode;
  final bool robotGlobalEnabled;
  final bool needsHuman;
  final String? contextProductName;
  final String? contextOrderCode;
  final DateTime? lastMessageAt;
  final DateTime? createdAt;
  final int unreadForClient;
  final int unreadForAdmin;
  final int pendingDrafts;
  final bool isPendingForAdmin;
  final ChatMessage? lastMessage;
  final ChatClient? client;

  ChatConversation({
    required this.id,
    required this.clientId,
    this.subject,
    this.status = 'open',
    this.mode = 'robot',
    this.effectiveMode = 'robot',
    this.robotGlobalEnabled = true,
    this.needsHuman = false,
    this.contextProductName,
    this.contextOrderCode,
    this.lastMessageAt,
    this.createdAt,
    this.unreadForClient = 0,
    this.unreadForAdmin = 0,
    this.pendingDrafts = 0,
    this.isPendingForAdmin = false,
    this.lastMessage,
    this.client,
  });

  bool get isClosed => status == 'closed';
  String get title =>
      (subject != null && subject!.trim().isNotEmpty)
          ? subject!
          : 'Conversation';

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
        isPendingForAdmin: json['is_pending_for_admin'] ?? false,
        lastMessage:
            json['last_message'] != null
                ? ChatMessage.fromJson(
                  Map<String, dynamic>.from(json['last_message'] as Map),
                )
                : null,
        client:
            json['client'] != null
                ? ChatClient.fromJson(
                  Map<String, dynamic>.from(json['client'] as Map),
                )
                : null,
      );
}

String chatModeLabel(String mode) => switch (mode) {
  'robot' => 'Mode robot',
  'assistance' => 'Mode assistance',
  _ => 'Mode humain',
};

// ---------------------------------------------------------------------- avis
/// Avis client tel que renvoyé par `GET /api/admin/reviews`.
class Review {
  final int id;
  final int productId;
  final String productName;
  final int rating;
  final String? ratingLabel;
  final String? comment;
  final String userName;
  final bool verifiedPurchase;
  final bool isHidden;
  final String? hiddenReason;
  final DateTime? createdAt;

  Review({
    required this.id,
    required this.productId,
    required this.productName,
    required this.rating,
    this.ratingLabel,
    this.comment,
    required this.userName,
    this.verifiedPurchase = false,
    this.isHidden = false,
    this.hiddenReason,
    this.createdAt,
  });

  factory Review.fromJson(Map<String, dynamic> json) => Review(
    id: json['id'],
    productId: json['product_id'],
    productName: json['product_name'] ?? 'Produit',
    rating: json['rating'],
    ratingLabel: json['rating_label'],
    comment: json['comment'],
    userName: json['user_name'] ?? 'Client AngeValencia',
    verifiedPurchase: json['verified_purchase'] ?? false,
    isHidden: json['is_hidden'] ?? false,
    hiddenReason: json['hidden_reason'],
    createdAt:
        json['created_at'] != null
            ? DateTime.tryParse(json['created_at'])
            : null,
  );
}

/// Statistiques publiques par produit (avis masqués exclus côté serveur).
class ReviewStats {
  final int productId;
  final String productName;
  final int count;
  final double? average;
  final Map<String, int> distribution;

  ReviewStats({
    required this.productId,
    required this.productName,
    required this.count,
    this.average,
    this.distribution = const {},
  });

  factory ReviewStats.fromJson(Map<String, dynamic> json) => ReviewStats(
    productId: json['product_id'],
    productName: json['product_name'] ?? 'Produit',
    count: json['count'] ?? 0,
    average:
        json['average'] != null ? (json['average'] as num).toDouble() : null,
    distribution: (json['distribution'] as Map<String, dynamic>? ?? const {})
        .map((key, value) => MapEntry(key, (value as num).toInt())),
  );
}

/// Payload complet de `GET /api/admin/reviews`.
class ReviewBoard {
  final List<Review> reviews;
  final List<ReviewStats> stats;
  final int total;
  final int hiddenCount;
  final double? averageAll;

  ReviewBoard({
    required this.reviews,
    required this.stats,
    required this.total,
    this.hiddenCount = 0,
    this.averageAll,
  });

  factory ReviewBoard.fromJson(Map<String, dynamic> json) => ReviewBoard(
    reviews:
        ((json['reviews'] ?? []) as List)
            .map((r) => Review.fromJson(r))
            .toList(),
    stats:
        ((json['stats'] ?? []) as List)
            .map((s) => ReviewStats.fromJson(s))
            .toList(),
    total: json['total'] ?? 0,
    hiddenCount: json['hidden_count'] ?? 0,
    averageAll:
        json['average_all'] != null
            ? (json['average_all'] as num).toDouble()
            : null,
  );
}

const reviewRatingLabels = <int, String>{
  1: 'Très déçu',
  2: 'Déçu',
  3: 'Correct',
  4: 'Très bien',
  5: 'Excellent',
};

String reviewRatingLabel(int rating) => reviewRatingLabels[rating] ?? '';

/// Partenaire commercial (gestion des publicités).
class AdPartner {
  final int id;
  final String name;
  final String? contactName;
  final String? contactPhone;
  final String? contactEmail;
  final String? website;
  final String? logoUrl;
  final String? notes;
  final bool isActive;

  AdPartner({
    required this.id,
    required this.name,
    this.contactName,
    this.contactPhone,
    this.contactEmail,
    this.website,
    this.logoUrl,
    this.notes,
    this.isActive = true,
  });

  factory AdPartner.fromJson(Map<String, dynamic> json) => AdPartner(
        id: json['id'],
        name: (json['name'] ?? '').toString(),
        contactName: json['contact_name']?.toString(),
        contactPhone: json['contact_phone']?.toString(),
        contactEmail: json['contact_email']?.toString(),
        website: json['website']?.toString(),
        logoUrl: json['logo_url']?.toString(),
        notes: json['notes']?.toString(),
        isActive: json['is_active'] ?? true,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'contact_name': contactName,
        'contact_phone': contactPhone,
        'contact_email': contactEmail,
        'website': website,
        'logo_url': logoUrl,
        'notes': notes,
        'is_active': isActive,
      };
}

/// Compteurs réels d'une publicité.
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

/// Campagne publicitaire avec sa fenêtre de diffusion et ses performances.
class AdCampaign {
  final int id;
  final int partnerId;
  final String partnerName;
  final bool partnerIsActive;
  final String title;
  final String? subtitle;
  final String imageUrl;
  final String ctaLabel;
  final String targetType;
  final int? targetProductId;
  final String? targetUrl;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final bool isActive;
  final int sortOrder;
  final AdStats stats;

  AdCampaign({
    required this.id,
    required this.partnerId,
    required this.partnerName,
    this.partnerIsActive = true,
    required this.title,
    this.subtitle,
    required this.imageUrl,
    this.ctaLabel = 'Voir l’offre',
    this.targetType = 'none',
    this.targetProductId,
    this.targetUrl,
    this.startsAt,
    this.endsAt,
    this.isActive = true,
    this.sortOrder = 0,
    this.stats = const AdStats(),
  });

  factory AdCampaign.fromJson(Map<String, dynamic> json) => AdCampaign(
        id: json['id'],
        partnerId: json['partner_id'],
        partnerName: (json['partner_name'] ?? 'Partenaire').toString(),
        partnerIsActive: json['partner_is_active'] ?? true,
        title: (json['title'] ?? '').toString(),
        subtitle: json['subtitle']?.toString(),
        imageUrl: (json['image_url'] ?? '').toString(),
        ctaLabel: (json['cta_label'] ?? 'Voir l’offre').toString(),
        targetType: (json['target_type'] ?? 'none').toString(),
        targetProductId: json['target_product_id'],
        targetUrl: json['target_url']?.toString(),
        startsAt: json['starts_at'] != null
            ? DateTime.tryParse(json['starts_at'])
            : null,
        endsAt: json['ends_at'] != null ? DateTime.tryParse(json['ends_at']) : null,
        isActive: json['is_active'] ?? true,
        sortOrder: json['sort_order'] ?? 0,
        stats: json['stats'] is Map<String, dynamic>
            ? AdStats.fromJson(json['stats'] as Map<String, dynamic>)
            : const AdStats(),
      );

  Map<String, dynamic> toJson() => {
        'partner_id': partnerId,
        'title': title,
        'subtitle': subtitle,
        'image_url': imageUrl,
        'cta_label': ctaLabel,
        'target_type': targetType,
        'target_product_id': targetProductId,
        'target_url': targetUrl,
        'starts_at': startsAt?.toIso8601String(),
        'ends_at': endsAt?.toIso8601String(),
        'is_active': isActive,
        'sort_order': sortOrder,
      };
}

/// Payload complet de `GET /api/admin/ads`.
class AdsBoard {
  final List<AdCampaign> ads;
  final List<AdPartner> partners;
  final int totalCampaigns;
  final int activeCampaigns;
  final int totalPartners;
  final int totalViews;
  final int totalClicks;
  final double ctr;

  AdsBoard({
    required this.ads,
    required this.partners,
    this.totalCampaigns = 0,
    this.activeCampaigns = 0,
    this.totalPartners = 0,
    this.totalViews = 0,
    this.totalClicks = 0,
    this.ctr = 0,
  });

  factory AdsBoard.fromJson(Map<String, dynamic> json) {
    final totals = (json['totals'] as Map<String, dynamic>? ?? const {});
    return AdsBoard(
      ads: ((json['ads'] ?? []) as List)
          .map((a) => AdCampaign.fromJson(a as Map<String, dynamic>))
          .toList(),
      partners: ((json['partners'] ?? []) as List)
          .map((p) => AdPartner.fromJson(p as Map<String, dynamic>))
          .toList(),
      totalCampaigns: totals['campaigns'] ?? 0,
      activeCampaigns: totals['active'] ?? 0,
      totalPartners: totals['partners'] ?? 0,
      totalViews: totals['views'] ?? 0,
      totalClicks: totals['clicks'] ?? 0,
      ctr: ((totals['ctr'] ?? 0) as num).toDouble(),
    );
  }
}
