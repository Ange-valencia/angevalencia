"""Robot écrit AngeValencia : règles métiers réelles + IA générative optionnelle.

Principes — non négociables :
1. Le robot ne répond qu'à partir des données RÉELLES en base : catalogue
   (prix effectifs, tailles, couleurs, variantes, stock suivi), commandes du
   client concerné (statut de suivi, compagnie, paiements), configuration de
   paiement et décisions boutique (D2 retours, D3 délai).
2. Il n'invente JAMAIS un prix, un produit, une disponibilité ou un statut.
   Quand l'information n'existe pas (ex. stock non suivi en quantité), il le
   dit explicitement.
3. Quand la demande dépasse ses données (problème, réclamation, photo à
   expliquer, incompréhension répétée), il transfère à un administrateur
   (`needs_human=True`) au lieu d'improviser.
4. Il comprend le contexte connu localement (dernier produit / commande).
5. Les demandes non couvertes par les règles peuvent utiliser un fournisseur
   OpenAI-compatible configuré uniquement dans l'environnement serveur. Cette
   option est désactivée par défaut; les prix, stocks, commandes et paiements
   restent traités par les règles déterministes.
"""
import re
import unicodedata
import json
import logging
import urllib.error
import urllib.request
from difflib import SequenceMatcher
from dataclasses import dataclass

from sqlalchemy.orm import Session

from ..config import settings
from ..models import (Category, ChatRobotConfig, Conversation, Order, Payment,
                      PaymentConfig, Product, TransportCompany)
from ..pricing import effective_price_xof
from ..tracking import TRACKING_STEPS, tracking_label

log = logging.getLogger("angevalencia.chat_robot")


# ------------------------------------------------------------------ utilitaires
def normalize(text: str | None) -> str:
    """Minuscules, sans accents, apostrophes -> espaces (français familier)."""
    if not text:
        return ""
    folded = unicodedata.normalize("NFKD", text)
    folded = "".join(c for c in folded if not unicodedata.combining(c))
    folded = folded.lower().replace("'", " ").replace("’", " ").replace("-", " ")
    return re.sub(r"\s+", " ", folded).strip()


def _tokens(norm: str) -> set[str]:
    return set(re.findall(r"[a-z0-9]+", norm))


def _has(norm: str, *phrases: str) -> bool:
    return any(p in norm for p in phrases)


def format_xof(amount: int) -> str:
    return f"{amount:,}".replace(",", " ") + " FCFA"


def get_robot_config(db: Session) -> ChatRobotConfig:
    """Configuration globale du robot (ligne unique id=1), créée si absente."""
    cfg = db.get(ChatRobotConfig, 1)
    if cfg is None:
        cfg = ChatRobotConfig(id=1, enabled=True, default_mode="robot")
        db.add(cfg)
        db.flush()
    return cfg


def default_greeting() -> str:
    return (
        "Bonjour et bienvenue chez AngeValencia ! Je suis l'assistant de la "
        "boutique. Je peux vous renseigner sur nos produits, leurs prix, "
        "leurs tailles et couleurs, la disponibilité, le suivi de vos "
        "commandes et la livraison. Écrivez-moi votre question."
    )


def greeting_text(db: Session, conversation: Conversation) -> str:
    cfg = get_robot_config(db)
    text = (cfg.greeting or "").strip() or default_greeting()
    client = conversation.client
    if client is not None and client.full_name:
        first = client.full_name.strip().split()[0]
        if first and first.lower() not in text.lower():
            text = text.replace("Bonjour", f"Bonjour {first}", 1)
    return text


@dataclass
class RobotReply:
    text: str
    intent: str
    needs_human: bool = False


# ------------------------------------------------------------------ produits
def _size_labels(product: Product) -> list[str]:
    labels = [s.size_label for s in product.sizes if s.size_label]
    for v in product.variants:
        if v.size_label and v.size_label not in labels:
            labels.append(v.size_label)
    return labels


def _color_labels(product: Product) -> list[str]:
    labels = [c.color_label for c in product.colors if c.color_label]
    for v in product.variants:
        if v.color_label and v.color_label not in labels:
            labels.append(v.color_label)
    return labels


def _price_line(product: Product) -> str:
    eff = effective_price_xof(product)
    if eff < product.price_xof:
        return (f"Le prix actuel de « {product.name} » est de "
                f"{format_xof(eff)} (au lieu de {format_xof(product.price_xof)}).")
    return f"Le prix de « {product.name} » est de {format_xof(eff)}."


def _availability_text(product: Product, asked_size: str | None = None,
                       asked_color: str | None = None) -> str:
    if not product.stock_tracking:
        return ("Ce produit est en vente sur AngeValencia. Son stock n'est pas "
                "suivi en quantité en temps réel dans l'application : "
                "l'équipe confirme la disponibilité exacte lors de la "
                "préparation de la commande.")
    lines = []
    for v in product.variants:
        label = v.variant_label or " ".join(
            x for x in (v.size_label, v.color_label) if x).strip() or "Variante"
        lines.append(f"- {label} : {v.available} disponible(s)")
    if not lines:
        avail = product.stock_available
        return (f"Disponibilité : {avail} en stock." if avail > 0
                else "Ce produit est actuellement en rupture de stock.")
    head = (f"Disponibilité de « {product.name} » "
            f"({product.stock_available} au total) :")
    extra = ""
    if asked_size or asked_color:
        for v in product.variants:
            if (asked_size and normalize(v.size_label) == asked_size) or \
               (asked_color and normalize(v.color_label) == asked_color):
                extra = (f"\nPour la variante demandée : "
                         f"{v.available} disponible(s).")
                break
    return head + "\n" + "\n".join(lines) + extra


def _score_product(product: Product, norm: str, tokens: set[str]) -> int:
    score = 0
    name_norm = normalize(product.name)
    if name_norm and name_norm in norm:
        score += 120
    query_tokens = [token for token in tokens if len(token) >= 4]
    for tok in _tokens(name_norm):
        if len(tok) >= 3 and tok in tokens:
            score += 18 + (10 if len(tok) >= 6 else 0)
        elif len(tok) >= 4 and any(
            SequenceMatcher(None, tok, query).ratio() >= 0.82
            for query in query_tokens
        ):
            # Tolère une faute de frappe isolée sans faire correspondre un
            # produit sur une ressemblance faible ou un mot très court.
            score += 12
    if product.category is not None:
        cat_norm = normalize(product.category.name)
        if cat_norm and cat_norm in norm:
            score += 45
        for tok in _tokens(cat_norm):
            if len(tok) >= 4 and tok in tokens:
                score += 10
    if product.subcategory:
        sub_norm = normalize(product.subcategory)
        if sub_norm and sub_norm in norm:
            score += 35
        for tok in _tokens(sub_norm):
            if len(tok) >= 4 and tok in tokens:
                score += 8
    for label in _color_labels(product):
        if normalize(label) and normalize(label) in norm:
            score += 12
    return score


def _find_products(db: Session, norm: str) -> list[tuple[int, Product]]:
    tokens = _tokens(norm)
    scored = []
    for product in (db.query(Product)
                    .filter(Product.is_active.is_(True)).all()):
        s = _score_product(product, norm, tokens)
        if s >= 32:  # ex. « sac cuir » (2 mots du nom) suffit, 1 mot seul non
            scored.append((s, product))
    scored.sort(key=lambda sp: (-sp[0], sp[1].id))
    return scored


def _product_text(product: Product, focus: str, asked_size=None,
                  asked_color=None) -> str:
    price = _price_line(product)
    sizes = _size_labels(product)
    colors = _color_labels(product)
    if focus == "sizes":
        sizes_txt = (", ".join(sizes) if sizes
                     else "Aucune taille précise n'est indiquée pour ce produit.")
        return f"{price}\nTailles disponibles : {sizes_txt}."
    if focus == "colors":
        colors_txt = (", ".join(colors) if colors
                      else "Aucune couleur précise n'est indiquée pour ce produit.")
        return f"{price}\nCouleurs disponibles : {colors_txt}."
    if focus == "stock":
        return _availability_text(product, asked_size, asked_color) + f"\n{price}"
    if focus == "price":
        return price + "\n" + _availability_text(product, asked_size, asked_color)
    # Détail complet (prix réel, délai réel, variantes réelles, dispo honnête)
    parts = [price,
             f"Délai affiché pour ce produit : {product.delivery_delay_text}."]
    if sizes:
        parts.append(f"Tailles : {', '.join(sizes)}.")
    if colors:
        parts.append(f"Couleurs : {', '.join(colors)}.")
    parts.append(_availability_text(product, asked_size, asked_color))
    return "\n".join(parts)


# ------------------------------------------------------------------ commandes
_PAYMENT_LABELS = {
    "pending": "en attente de confirmation",
    "success": "confirmé",
    "failed": "échoué",
    "refunded": "remboursé",
}


def build_order_text(db: Session, order: Order) -> str:
    """Texte de suivi construit UNIQUEMENT à partir de la commande réelle."""
    lines = [f"Commande {order.code}"
             + (f" (code court {order.unique_code})" if order.unique_code else "")
             + f" : {tracking_label(order.tracking_status)}."]
    nxt = None
    if order.tracking_status in TRACKING_STEPS:
        i = TRACKING_STEPS.index(order.tracking_status)
        if i + 1 < len(TRACKING_STEPS):
            nxt = TRACKING_STEPS[i + 1]
    if nxt:
        lines.append(f"Prochaine étape : {tracking_label(nxt)}.")
    if order.company is not None:
        lines.append(f"Compagnie de transport : {order.company.name}.")
    if order.city is not None:
        lines.append(f"Ville de récupération : {order.city.name}.")
    if order.tracking_status == "disponible_agence" and order.pickup_code:
        lines.append(
            f"Votre colis est disponible à l'agence. Code de récupération "
            f"communiqué par la compagnie : {order.pickup_code}. Les frais "
            "de transport se règlent directement à la compagnie au retrait.")
    payments = sorted(order.payments, key=lambda p: p.id)
    product_payments = [p for p in payments if p.type == "product"]
    shipping_payments = [p for p in payments if p.type == "shipping"]
    if product_payments:
        p = product_payments[-1]
        lines.append(
            f"Paiement du produit ({format_xof(p.amount_xof)}) : "
            f"{_PAYMENT_LABELS.get(p.status, p.status)}.")
    if order.shipping_fee_xof is not None:
        fee_label = ("payé" if order.shipping_fee_status == "paid"
                     else "en attente")
        lines.append(
            f"Ancien enregistrement des frais de transport dans AngeValencia : "
            f"{format_xof(order.shipping_fee_xof)} ({fee_label}).")
    elif shipping_payments:
        p = shipping_payments[-1]
        lines.append(
            f"Paiement du transport ({format_xof(p.amount_xof)}) : "
            f"{_PAYMENT_LABELS.get(p.status, p.status)}.")
    if order.items:
        lines.append("Articles :")
        for item in order.items:
            variant = " ".join(x for x in (item.size_label, item.color_label) if x)
            lines.append(
                f"- {item.product_name}" + (f" ({variant})" if variant else "")
                + f" ×{item.quantity} — {format_xof(item.line_total_xof)}")
    return "\n".join(lines)


_ORDER_CODE_RE = re.compile(r"\b(?:CMD[\s-]?(\d{4})|AV[\s-]?(\d{4})[\s-]?(\d{1,6}))\b", re.I)


def _find_client_order(db: Session, client_id: int, norm_original: str) -> tuple[Order | None, bool]:
    """(commande, un code a été mentionné). Ne cherche QUE chez ce client."""
    m = _ORDER_CODE_RE.search(norm_original or "")
    if not m:
        return None, False
    candidates = []
    if m.group(1):
        candidates.append(f"CMD-{m.group(1)}")
    if m.group(2):
        candidates.append(f"AV-{m.group(2)}-{int(m.group(3)):04d}" if len(m.group(3)) <= 4
                          else f"AV-{m.group(2)}-{m.group(3)}")
        candidates.append(f"AV-{m.group(2)}-{m.group(3)}")
    for cand in candidates:
        order = (db.query(Order)
                 .filter(Order.user_id == client_id,
                         (Order.unique_code == cand) | (Order.code == cand))
                 .first())
        if order is not None:
            return order, True
    return None, True


def _latest_order(db: Session, client_id: int) -> Order | None:
    return (db.query(Order).filter(Order.user_id == client_id)
            .order_by(Order.id.desc()).first())


# ------------------------------------------------------------------ FAQ boutique
def _delivery_text(db: Session) -> str:
    steps = " → ".join(tracking_label(s) for s in TRACKING_STEPS)
    companies = [c.name for c in db.query(TransportCompany)
                 .filter(TransportCompany.is_active.is_(True))
                 .order_by(TransportCompany.priority).all()]
    companies_txt = ", ".join(companies) if companies else "UTB, CTE, SBTA"
    return (
        f"Voici comment se passe la livraison chez AngeValencia :\n"
        f"{steps}.\n"
            f"Les produits commandés sont disponibles en Côte d'Ivoire. Vous choisissez "
        f"votre compagnie de transport ({companies_txt}) selon votre ville, "
            f"puis AngeValencia prépare et remet le colis à cette compagnie. "
            f"Vous récupérez votre colis à l'agence de destination avec le code "
            f"qu'elle vous communique. Les frais de transport sont réglés "
            f"directement auprès de la compagnie au retrait. Le colis est gardé "
        f"{settings.collection_grace_days} jours par la compagnie ; passé ce "
        f"délai sans récupération, il revient à l'entrepôt AngeValencia.\n"
        f"Vous pouvez suivre chaque étape dans « Mes commandes »."
    )


def _payment_text(db: Session) -> str:
    cfg = db.get(PaymentConfig, 1)
    lines = [
        "Vous payez uniquement le prix des produits dans AngeValencia avec "
        "Orange Money ou Wave. Les produits sont déjà disponibles en Côte "
        "d'Ivoire. Les frais de transport sont réglés séparément, directement "
        "auprès de la compagnie UTB, CTE ou SBTA lors du retrait à l'agence "
        "de destination. L'équipe confirme le paiement du produit."
    ]
    if cfg is not None and (cfg.orange_money_number or cfg.wave_number):
        nums = []
        if cfg.orange_money_number:
            nums.append(f"Orange Money : {cfg.orange_money_number}")
        if cfg.wave_number:
            nums.append(f"Wave : {cfg.wave_number}")
        lines.append("Numéros affichés dans l'application : " + " · ".join(nums) + ".")
    if cfg is not None and cfg.instructions:
        lines.append(cfg.instructions)
    return "\n".join(lines)


def _return_text() -> str:
    return (
        "Pour les colis non récupérés : la compagnie garde le colis "
        f"{settings.collection_grace_days} jours, puis il revient à l'entrepôt "
        "AngeValencia. En cas de retour accepté, le remboursement concerne le "
        "prix du produit uniquement, par le même moyen de paiement que la commande "
        "(Orange Money ou Wave), sous réserve des délais de l'opérateur.\n"
        "Les frais de transport sont réglés directement à la compagnie selon "
        "ses conditions.\n"
        "Si votre situation est particulière, un administrateur peut "
        "l'examiner : demandez-moi « parler à un administrateur »."
    )


def _safe_for_external_assistant(text: str) -> str:
    """Retire les coordonnées et références de commande avant envoi externe."""
    value = re.sub(r"[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}", "[adresse e-mail masquée]", text)
    value = re.sub(r"\b(?:CMD|AV)[-\s]?[A-Z0-9-]{4,}\b", "[référence masquée]", value, flags=re.I)
    value = re.sub(
        r"\b(code|otp|pin|mot de passe)\s*[:#-]?\s*[A-Z0-9-]{3,16}\b",
        r"\1 [code masqué]", value, flags=re.I,
    )
    value = re.sub(r"(?<!\d)(?:\d[ -]?){13,19}(?!\d)", "[donnée bancaire masquée]", value)
    value = re.sub(r"(?<!\w)(?:\+?225[\s().-]*)?(?:\d[\s().-]*){8,}(?!\w)", "[numéro masqué]", value)
    return value[:1200]


def assistant_ai_ready() -> bool:
    return bool(
        settings.assistant_ai_enabled
        and settings.assistant_ai_api_key.strip()
        and settings.assistant_ai_base_url.strip()
        and settings.assistant_ai_model.strip()
    )


def _assistant_ai_reply(db: Session, conversation: Conversation, text: str,
                        has_media: bool = False) -> RobotReply | None:
    """Réponse conversationnelle optionnelle, ancrée dans les faits boutique.

    Seules les questions de repli arrivent ici : les prix, stocks, commandes,
    paiements et demandes sensibles restent traités par les règles vérifiables.
    L'historique envoyé est limité aux messages de cette conversation et
    expurgé des e-mails, numéros et codes de commande.
    """
    if not assistant_ai_ready():
        return None

    facts = [
        _delivery_text(db),
        "Le paiement dans l'application porte uniquement sur les produits et se fait par Orange Money ou Wave. Les frais de transport sont réglés directement à UTB, CTE ou SBTA au retrait.",
        _return_text(),
    ]
    if conversation.context_product_id:
        product = db.get(Product, conversation.context_product_id)
        if product is not None and product.is_active:
            facts.append(_product_text(product, "detail"))

    messages = [{"role": "user", "content": _safe_for_external_assistant(text)}]

    system = (
        "Tu es l'assistant clientèle d'AngeValencia, une boutique ivoirienne. "
        "Réponds naturellement en français clair, chaleureux et concis. Tu peux "
        "comprendre les formulations familières, fautes et plusieurs questions. "
        "Utilise uniquement les faits du bloc CONTEXTE BOUTIQUE ci-dessous. "
        "N'invente jamais de prix, stock, promotion, taille, couleur, délai, "
        "règle ou état de commande. Les produits sont déjà disponibles en Côte "
        "d'Ivoire; le client paie uniquement les produits dans l'application, "
        "puis règle le transport directement à UTB, CTE ou SBTA au retrait. "
        "Si une information utile manque, explique-le et demande une précision "
        "ou propose le relais d'un administrateur. Ne demande aucun mot de passe, "
        "code OTP ou donnée bancaire. Les images jointes ne sont pas transmises "
        "au modèle : ne décris ni n'interprète leur contenu. "
        "Termine en JSON strict avec les clés answer (chaîne) et needs_human "
        "(booléen). Mets needs_human=true si seul un humain peut traiter la demande."
    )
    prompt = system + "\n\nCONTEXTE BOUTIQUE (source de vérité) :\n" + "\n\n".join(facts)
    endpoint = settings.assistant_ai_base_url.rstrip("/") + "/chat/completions"
    payload = json.dumps({
        "model": settings.assistant_ai_model,
        "messages": [{"role": "system", "content": prompt}, *messages],
        "temperature": 0.2,
        "max_tokens": 400,
        "response_format": {"type": "json_object"},
    }).encode("utf-8")
    request = urllib.request.Request(
        endpoint,
        data=payload,
        headers={
            "Authorization": f"Bearer {settings.assistant_ai_api_key}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=settings.assistant_ai_timeout_seconds) as response:
            result = json.loads(response.read(128_000).decode("utf-8"))
        content = result["choices"][0]["message"]["content"]
        parsed = json.loads(content)
        answer = parsed.get("answer")
        if not isinstance(answer, str) or not answer.strip() or len(answer) > 2000:
            return None
        if parsed.get("needs_human") is True:
            return RobotReply(answer.strip(), "fallback_handoff", needs_human=True)
        return RobotReply(answer.strip(), "ai_assistance")
    except (urllib.error.URLError, TimeoutError, OSError, ValueError, KeyError, TypeError) as exc:
        # Ne journalise jamais le texte client, le corps HTTP ou la clé.
        log.warning("Assistant IA indisponible (%s)", type(exc).__name__)
        return None


# ------------------------------------------------------------------ moteur
_HANDOFF_PHRASES = (
    "parler a un humain", "parler a une personne", "personne reelle",
    "vraie personne", "un humain", "un conseiller", "un agent",
    "administrateur", "equipe angevalencia", "quelqu un de l equipe",
    "quelqu un de l agence", "joindre l equipe", "appeler l equipe",
    "appelez moi", "rappeler moi", "rappellez moi", "un responsable",
)
_PROBLEM_PHRASES = (
    "casse", "defaut", "ne fonctionne pas", "ne marche pas", "marche pas",
    "probleme", "pas recu", "jamais recu", "pas encore recu", "en retard",
    "rembours", "erreur", "mauvais produit", "mauvais article",
    "pas ce que j ai commande", "different de la photo", "arnaque",
    "escroquerie", "decu", "injuste", "scandale", "colere", "jamais arrive",
    "colis perdu", "perdu mon colis", "ne recois pas",
)
_GREETING_WORDS = {"bonjour", "bonsoir", "salut", "bjr", "bsr", "hello", "bonjourno"}


def _product_focus(norm: str) -> str | None:
    if _has(norm, "taille", "tailles", "pointure"):
        return "sizes"
    if _has(norm, "couleur", "coloris", "color"):
        return "colors"
    if _has(norm, "disponib", "en stock", "reste t il", "reste il", "dispo"):
        return "stock"
    if _has(norm, "prix", "coute", "coute combien", "combien", "tarif", "cher", "cout"):
        return "price"
    return None


def _product_facets(norm: str) -> set[str]:
    """Tous les détails demandés dans une question produit multi-parties."""
    facets = set()
    if _has(norm, "taille", "tailles", "pointure"):
        facets.add("sizes")
    if _has(norm, "couleur", "coloris", "color"):
        facets.add("colors")
    if _has(norm, "disponib", "en stock", "reste t il", "reste il", "dispo"):
        facets.add("stock")
    if _has(norm, "prix", "coute", "coute combien", "combien", "tarif", "cher", "cout"):
        facets.add("price")
    return facets


def _asked_variant_value(norm: str, values: list[str]) -> str | None:
    for v in values:
        nv = normalize(v)
        if nv and (f"taille {nv}" in norm or f" couleur {nv}" in norm
                   or (len(nv) > 2 and nv in norm)):
            return nv
    return None


def _budget(norm: str) -> int | None:
    amounts = []
    for m in re.finditer(r"\d{1,3}(?:[ \u202f\u00a0]\d{3})+|\d{3,}", norm):
        try:
            amounts.append(int(m.group(0).replace(" ", "").replace("\u202f", "").replace("\u00a0", "")))
        except ValueError:
            continue
    return max(amounts) if amounts else None


def generate_reply(db: Session, conversation: Conversation, text: str,
                   has_media: bool = False) -> RobotReply:
    """Génère la réponse du robot à un message client (texte et/ou photo).

    Met à jour le contexte de la conversation (produit/commande évoqués,
    compteur d'incompréhensions). Ne committe jamais : l'appelant décide.
    """
    original = text or ""
    norm = normalize(original)
    tokens = _tokens(norm)
    ctx = dict(conversation.robot_context or {})
    client_id = conversation.client_id

    def ok(reply: RobotReply) -> RobotReply:
        ctx["unclear_count"] = 0
        ctx["last_intent"] = reply.intent
        conversation.robot_context = ctx
        return reply

    def unclear() -> RobotReply:
        generated = _assistant_ai_reply(db, conversation, original, has_media=has_media)
        if generated is not None:
            return generated
        count = int(ctx.get("unclear_count", 0)) + 1
        ctx["unclear_count"] = count
        ctx["last_intent"] = "fallback"
        conversation.robot_context = ctx
        if count >= 2:
            return RobotReply(
                text=("Je préfère ne pas vous donner une mauvaise information : "
                      "je transmets votre demande à un administrateur, qui vous "
                      "répondra ici même, par écrit. Décrivez-lui simplement "
                      "votre besoin."),
                intent="fallback_handoff", needs_human=True)
        return RobotReply(
            text=("Je n'ai pas bien compris votre message, et je préfère ne pas "
                  "inventer de réponse. Je peux vous renseigner sur :\n"
                  "- un produit (nom, prix, tailles, couleurs, disponibilité) ;\n"
                  "- le suivi de votre commande (donnez-moi son code CMD-…) ;\n"
                  "- la livraison ou les paiements Orange Money / Wave.\n"
                  "Pouvez-vous préciser votre question ? Ou écrivez "
                  "« parler à un administrateur » pour être mis en relation "
                  "avec une personne de l'équipe."),
            intent="fallback")

    # Photo seule (on ne « voit » pas le contenu : jamais d'invention dessus)
    if has_media and not norm:
        return ok(RobotReply(
            text=("Bien reçu, votre photo a été transmise à l'équipe "
                  "AngeValencia. Pouvez-vous décrire en quelques mots le "
                  "problème ou votre question ? Un administrateur prend le "
                  "relais ici même, par écrit."),
            intent="photo_received", needs_human=True))

    photo_ack = "J'ai bien reçu votre photo. " if has_media else ""
    greeting_prefix = ""
    words = [t for t in re.findall(r"[a-z]+", norm)]
    if words and words[0] in _GREETING_WORDS and len(words) <= 4:
        return ok(RobotReply(text=greeting_text(db, conversation), intent="greeting"))
    if words and words[0] in _GREETING_WORDS:
        greeting_prefix = "Bonjour ! "

    # 1) Demande explicite d'un humain -------------------------------------
    if _has(norm, *_HANDOFF_PHRASES):
        return ok(RobotReply(
            text=(photo_ack + "Bien sûr, je vous mets en relation avec un "
                  "administrateur AngeValencia. Il vous répondra ici même, "
                  "par écrit, et je cesse de répondre automatiquement à "
                  "partir de maintenant."),
            intent="handoff_request", needs_human=True))

    # 2) Problème / réclamation --------------------------------------------
    if _has(norm, *_PROBLEM_PHRASES):
        return ok(RobotReply(
            text=(photo_ack + "Je suis désolé pour ce désagrément. Pour bien "
                  "traiter votre cas, je transmets à un administrateur "
                  "AngeValencia, qui vous répondra ici même, par écrit. "
                  "Décrivez-lui les faits et joignez une photo si vous en "
                  "avez une."),
            intent="problem_handoff", needs_human=True))

    # 3) Code de commande explicite (uniquement les commandes du client) ---
    order, code_mentioned = _find_client_order(db, client_id, original.upper())
    if code_mentioned:
        if order is None:
            return ok(RobotReply(
                text=("Je ne retrouve pas cette commande parmi vos commandes. "
                      "Vérifiez le code (par exemple CMD-1234, visible dans "
                      "« Mes commandes ») et réécrivez-le moi. Si le code est "
                      "correct, un administrateur pourra vérifier."),
                intent="order_not_found"))
        conversation.context_order_id = order.id
        return ok(RobotReply(text=photo_ack + build_order_text(db, order),
                             intent="order_status"))

    # 4) Suivi de SA commande (sans code) ----------------------------------
    if _has(norm, "ma commande", "mon colis", "mes commandes", "suivi de",
           "ou est ma", "etat de ma commande"):
        target = None
        if conversation.context_order_id:
            target = db.get(Order, conversation.context_order_id)
            if target is not None and target.user_id != client_id:
                target = None
        target = target or _latest_order(db, client_id)
        if target is None:
            return ok(RobotReply(
                text=("Je ne trouve aucune commande sur votre compte. Si vous "
                      "venez de commander, donnez-moi son code (CMD-…) et je "
                      "la vérifierai."),
                intent="order_none"))
        conversation.context_order_id = target.id
        return ok(RobotReply(text=photo_ack + build_order_text(db, target),
                             intent="order_status"))

    # 5) Questions fréquentes ----------------------------------------------
    if _has(norm, "retour", "remboursement", "garantie", "echanger", "échange") \
            and _has(norm, "comment", "politique", "regle", "delai", "possible", "condition"):
        return ok(RobotReply(text=photo_ack + _return_text(), intent="faq_return"))
    if _has(norm, "delai de livraison", "délai de livraison", "combien de temps",
           "quand vais je recevoir", "quand je vais recevoir", "comment se passe la livraison",
           "livraison dure", "expedition", "transporter mon colis", "recuperer mon colis",
           "recuperation", "compagnie de transport", "utb", "cte", "sbta"):
        return ok(RobotReply(text=photo_ack + _delivery_text(db), intent="faq_delivery"))
    if _has(norm, "payer", "paiement", "orange money", "wave", "frais de transport",
           "prix du transport", "code sms"):
        return ok(RobotReply(text=photo_ack + _payment_text(db), intent="faq_payment"))
    if _has(norm, "livraison") and not _find_products(db, norm):
        return ok(RobotReply(text=photo_ack + _delivery_text(db), intent="faq_delivery"))

    # 6) Produits : prix / stock / tailles / couleurs / détail -------------
    focus = _product_focus(norm)
    scored = _find_products(db, norm)
    product = None
    ambiguous = None
    if scored:
        best_score, best = scored[0]
        if len(scored) > 1 and scored[1][0] >= 60 and best_score - scored[1][0] < 20:
            ambiguous = scored[:3]
        else:
            product = best
    if ambiguous:
        lines = ["Plusieurs produits correspondent à votre description :"]
        for _, p in ambiguous:
            lines.append(f"- {p.name} : {format_xof(effective_price_xof(p))}")
        lines.append("Précisez lequel vous intéresse (son nom exact).")
        return ok(RobotReply(text=greeting_prefix + photo_ack + "\n".join(lines),
                             intent="product_ambiguous"))
    if product is None and conversation.context_product_id:
        ctx_product = db.get(Product, conversation.context_product_id)
        if ctx_product is not None and ctx_product.is_active and (
                focus is not None or tokens & {"il", "elle", "ca", "celui", "celle", "produit"}):
            product = ctx_product
    if product is not None:
        conversation.context_product_id = product.id
        asked_size = _asked_variant_value(norm, _size_labels(product))
        asked_color = _asked_variant_value(norm, _color_labels(product))
        facets = _product_facets(norm)
        response_focus = "detail" if len(facets) > 1 else (focus or "detail")
        return ok(RobotReply(
            text=greeting_prefix + photo_ack
            + _product_text(product, response_focus, asked_size, asked_color),
            intent=f"product_{focus or 'detail'}"))

    # 7) Aide au choix / recommandation -------------------------------------
    if _has(norm, "je cherche", "je veux", "je voudrais", "cherche un", "cherche une",
           "conseille", "conseillez", "aide moi", "choisir", "quel", "quelle",
           "cadeau", "offrir", "pour offrir", "recommande", "suggere"):
        budget = _budget(norm)
        products = _find_products(db, norm)
        pool = [p for _, p in products]
        if not pool:
            pool = (db.query(Product).filter(Product.is_active.is_(True))
                    .order_by(Product.is_popular.desc(), Product.id.desc()).limit(50).all())
        if budget:
            under = [p for p in pool if effective_price_xof(p) <= budget]
            if under:
                pool = under
                budget_line = f" Sous votre budget de {format_xof(budget)} :"
            elif pool:
                pool = sorted(pool, key=lambda p: effective_price_xof(p))[:3]
                budget_line = (f" Aucun article de cette sélection sous "
                               f"{format_xof(budget)}, mais voici les plus accessibles :")
            else:
                budget_line = ""
        else:
            budget_line = " Voici quelques suggestions du catalogue :"
            pool = pool[:3]
        if pool:
            lines = [greeting_prefix + photo_ack.rstrip(),
                     f"Avec plaisir !{budget_line}"]
            for p in pool[:3]:
                lines.append(f"- {p.name} : {format_xof(effective_price_xof(p))}")
            lines.append("Dites-moi votre budget, l'usage ou la taille/couleur "
                         "souhaitée, et je vais préciser la sélection.")
            return ok(RobotReply(text="\n".join(lines), intent="recommend"))
        return unclear()

    # 8) Remerciement / politesse ------------------------------------------
    if _has(norm, "merci"):
        return ok(RobotReply(
            text="Avec plaisir ! N'hésitez pas si vous avez une autre question "
                 "sur nos produits ou vos commandes.",
            intent="thanks"))
    if _has(norm, "au revoir", "bonne journee", "bonne soirée", "bonne soiree"):
        return ok(RobotReply(
            text="Au revoir et merci de votre confiance ! À très bientôt chez AngeValencia.",
            intent="goodbye"))

    # 9) Inconnu : honnête plutôt qu'inventé --------------------------------
    if norm:
        return unclear()
    return unclear()
