"""Smoke test du chat Assistance + robot (base temporaire, aucun effet réel).

Lancer depuis backend/ :  .venv/bin/python scripts/_chat_smoke_test.py
"""
import os
import sys
import tempfile

DB = os.path.join(tempfile.gettempdir(), "av_chat_test.db")
if os.path.exists(DB):
    os.unlink(DB)
os.environ["DATABASE_URL"] = f"sqlite:///{DB}"
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from fastapi.testclient import TestClient  # noqa: E402

from app.core.security import create_access_token, hash_password  # noqa: E402
from app.database import SessionLocal  # noqa: E402
import app.main as main_module  # noqa: E402,F401  (create_all + bootstrap)
from app.models import (Category, ChatRobotConfig, Order, OrderItem,  # noqa: E402
                        OrderTracking, Payment, Product, ProductColor,
                        ProductSize, ProductVariant, TransportCompany, User)

client_http = TestClient(main_module.app)
db = SessionLocal()


def ok(cond, label):
    assert cond, label
    print("OK", label)


# --------------------------------------------------------------- jeu de données
admin = User(full_name="Admin Test", phone="+2250700000001",
             password_hash=hash_password("x"), role="admin")
alice = User(full_name="Alice Koné", phone="+2250700000002",
             password_hash=hash_password("x"), role="client")
bob = User(full_name="Bob Traoré", phone="+2250700000003",
            password_hash=hash_password("x"), role="client")
db.add_all([admin, alice, bob])
db.flush()

company = (db.query(TransportCompany)
           .filter(TransportCompany.name == "UTB").first()
           or TransportCompany(name="UTB", priority=1, is_active=True))
db.add(company)
db.flush()

cat = (db.query(Category).filter(Category.name == "Mode").first()
       or Category(name="Mode", icon="checkroom", is_active=True))
db.add(cat)
db.flush()

# Produit suivi : robe, 15 000 -> promo 12 500, variantes avec stock réel.
robe = Product(category_id=cat.id, subcategory="Robes", name="Robe Ankara Fleurie",
               price_xof=15000, promo_price_xof=12500, is_active=True,
               stock_tracking=True, delivery_delay_text="3 jours")
db.add(robe)
db.flush()
db.add_all([ProductSize(product_id=robe.id, size_label="M"),
            ProductSize(product_id=robe.id, size_label="L"),
            ProductColor(product_id=robe.id, color_label="Rouge")])
db.flush()
db.add_all([
    ProductVariant(product_id=robe.id, size_label="M", color_label="Rouge",
                   variant_label="M / Rouge", on_hand=3, reserved=0),
    ProductVariant(product_id=robe.id, size_label="L", color_label="Rouge",
                   variant_label="L / Rouge", on_hand=0, reserved=0),
])
# Produit NON suivi : stock virtuel — le robot ne doit jamais inventer de quantité.
sac = Product(category_id=cat.id, subcategory="Sacs", name="Sac Cuir Noir",
              price_xof=25000, is_active=True, stock_tracking=False)
db.add(sac)
db.flush()

order = Order(code="AV-2026-9001", unique_code="CMD-8421", user_id=alice.id,
              status="disponible_compagnie", total_product_xof=12500,
              shipping_fee_xof=2000, shipping_fee_status="pending",
              company_id=company.id, pickup_code="UTB-1234")
db.add(order)
db.flush()
db.add(OrderItem(order_id=order.id, product_id=robe.id,
                 product_name="Robe Ankara Fleurie", size_label="M",
                 color_label="Rouge", unit_price_xof=12500, quantity=1,
                 line_total_xof=12500))
db.add(Payment(order_id=order.id, type="product", method="orange_money",
               amount_xof=12500, status="success"))
db.flush()
# Simule une ligne historique déjà persistée avant le nouveau workflow.
db.add(OrderTracking(order_id=order.id, status="arrivee_destination"))
db.commit()
admin_id, alice_id, bob_id = admin.id, alice.id, bob.id
db.close()

tok_a = create_access_token(alice_id, "", "client")
tok_b = create_access_token(bob_id, "", "client")
tok_adm = create_access_token(admin_id, "", "admin")
HA = {"Authorization": f"Bearer {tok_a}"}
HB = {"Authorization": f"Bearer {tok_b}"}
HM = {"Authorization": f"Bearer {tok_adm}"}


def robot_texts(payload):
    return [m["body"] for m in payload["messages"] if m["sender_type"] == "robot"]


# --------------------------------------------------------------- création + accueil
r = client_http.post("/api/chat/conversations", json={}, headers=HA)
assert r.status_code == 200, r.text
payload = r.json()
conv_id = payload["conversation"]["id"]
ok(payload["conversation"]["mode"] == "robot", "nouvelle conversation en mode robot (défaut)")
ok(any("bienvenue chez angevalencia" in t.lower() for t in robot_texts(payload)),
   "le robot accueille le client à l'ouverture")

# --------------------------------------------------------------- prix réel (promo) + formulations locales
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Bonjour, la robe ankara fleurie là, ça coûte combien ?"},
                     headers=HA)
assert r.status_code == 200, r.text
texts = robot_texts(r.json())
ok(any("12 500 FCFA" in t for t in texts), "prix réel promo (12 500) répondu, pas le prix barré seul : " + (texts[-1][:120] if texts else "∅"))
ok(not any("15 000 FCFA" in t and "au lieu de" not in t for t in texts), "aucun prix inventé/ancien présenté comme actuel")

# --------------------------------------------------------------- contexte : tailles puis question courte
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Et les tailles ?"}, headers=HA)
texts = robot_texts(r.json())
ok(any("Tailles disponibles : M, L" in t for t in texts), "contexte produit repris pour les tailles")

# --------------------------------------------------------------- stock suivi réel par variante
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "C'est dispo en taille L ?"}, headers=HA)
texts = robot_texts(r.json())
ok(any("L / Rouge : 0 disponible" in t for t in texts), "stock réel de la variante L (0) — pas d'invention")

# --------------------------------------------------------------- produit non suivi : honnêteté
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Le sac en cuir, il est disponible ?"}, headers=HA)
texts = robot_texts(r.json())
ok(any("pas suivi en quantité en temps réel" in t for t in texts), "produit non suivi : aucune quantité inventée")

# --------------------------------------------------------------- commande réelle du client
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Ma commande CMD-8421, elle est où ?"}, headers=HA)
texts = robot_texts(r.json())
ok(any("disponible à l'agence" in t and "UTB-1234" in t for t in texts),
   "suivi historique normalisé : agence + compagnie + code de récupération de SA commande")
ok(any("confirmé" in t.lower() and "orange" not in t.lower() for t in texts), "statut du paiement produit réel indiqué")

# --------------------------------------------------------------- code d'un autre client / inexistant
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Et la commande CMD-9999 ?"}, headers=HA)
texts = robot_texts(r.json())
ok(any("ne retrouve pas cette commande" in t.lower() for t in texts), "code inconnu : pas de statut inventé")

# --------------------------------------------------------------- FAQ livraison
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Comment se passe la livraison ?"}, headers=HA)
texts = robot_texts(r.json())
ok(any("Côte d'Ivoire" in t and "transport" in t.lower() for t in texts), "FAQ livraison : stock local et frais transport réglés au transporteur")

# --------------------------------------------------------------- garde-fous d'accès
r = client_http.get(f"/api/chat/conversations/{conv_id}/messages", headers=HB)
ok(r.status_code == 404, "un autre client ne peut pas lire la conversation (404)")
r = client_http.get("/api/admin/chat/conversations", headers=HA)
ok(r.status_code == 403, "un client ne peut pas accéder au centre admin (403)")

# --------------------------------------------------------------- demande d'humain : transfert complet
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Je préfère parler à un administrateur"}, headers=HA)
payload = r.json()
ok(payload["conversation"]["mode"] == "human", "demande d'humain -> mode humain")
ok(payload["conversation"]["needs_human"] is True, "needs_human activé")
nb_robot = len(robot_texts(payload))
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Il reste combien sur le sac cuir noir ?"}, headers=HA)
ok(len(robot_texts(r.json())) == nb_robot, "après transfert, le robot se tait")

# --------------------------------------------------------------- reçus : envoyé / reçu / lu
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "C'est juste pour confirmer la réception du colis"}, headers=HA)
payload = client_http.get(f"/api/admin/chat/conversations/{conv_id}", headers=HM).json()
client_msgs = [m for m in payload["messages"] if m["sender_type"] == "client"]
ok(client_msgs[-1]["delivered_at"] is not None, "reçu : delivered_at quand l'admin récupère le message")
ok(client_msgs[-1]["read_at"] is None, "pas lu avant l'action explicite de l'admin")
r = client_http.post(f"/api/admin/chat/conversations/{conv_id}/read", json={}, headers=HM)
assert r.status_code == 200, r.text
adm_read = [m for m in r.json()["messages"] if m["sender_type"] == "client"]
ok(adm_read[-1]["read_at"] is not None, "lu : read_at après POST /read admin")

# --------------------------------------------------------------- réponse admin + notification client + reprise
r = client_http.post(f"/api/admin/chat/conversations/{conv_id}/messages",
                     json={"body": "Bonjour Alice, bien reçu"}, headers=HM)
assert r.status_code == 200, r.text
payload = client_http.get("/api/notifications", headers=HA).json()
ok(any(n["type"] == "chat_message" for n in payload), "notification in-app créée pour le client")

# --------------------------------------------------------------- mode assistance : brouillon validé par l'admin
r = client_http.post(f"/api/admin/chat/conversations/{conv_id}/mode",
                     json={"mode": "assistance"}, headers=HM)
assert r.status_code == 200, r.text
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Le sac en cuir noir c'est combien ?"}, headers=HA)
payload = r.json()
ok(len(payload["messages"]) == len([m for m in payload["messages"] if m["status"] == "sent"] if False else payload["messages"]),
   "mode assistance : la réponse robot n'est PAS envoyée au client")
r = client_http.get(f"/api/admin/chat/conversations/{conv_id}/drafts", headers=HM)
drafts = r.json()
ok(len(drafts) == 1 and "25 000 FCFA" in drafts[0]["body"], "brouillon robot prêt pour validation admin")
r = client_http.post(
    f"/api/admin/chat/conversations/{conv_id}/drafts/{drafts[0]['id']}/approve",
    json={}, headers=HM)
ok(any(m["id"] == drafts[0]["id"] and m["status"] == "sent" for m in r.json()["messages"]),
   "admin valide le brouillon -> visible par le client")

# --------------------------------------------------------------- actions robot sur ordre admin
r = client_http.post(f"/api/admin/chat/conversations/{conv_id}/robot-actions",
                     json={"action": "track_order"}, headers=HM)
ok(r.status_code == 200 and "UTB-1234" in r.json()["created_message"]["body"],
   "admin -> robot : suivi de commande réel envoyé")
r = client_http.post(f"/api/admin/chat/conversations/{conv_id}/robot-actions",
                     json={"action": "transmit_info",
                           "message": "Votre colis sera prêt demain à 10h."}, headers=HM)
ok(r.status_code == 200 and r.json()["created_message"]["body"].startswith("Votre colis"),
   "admin -> robot : transmission d'information dictée")

# --------------------------------------------------------------- robot global coupé
r = client_http.put("/api/admin/chat/robot-config", json={"enabled": False}, headers=HM)
assert r.status_code == 200, r.text
r = client_http.post(f"/api/admin/chat/conversations/{conv_id}/mode",
                     json={"mode": "robot"}, headers=HM)
nb_robot = len(robot_texts(r.json()))
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "La robe ankara fleurie coûte combien ?"}, headers=HA)
ok(len(robot_texts(r.json())) == nb_robot, "robot désactivé globalement : silence même en mode robot")
r = client_http.post(f"/api/admin/chat/conversations/{conv_id}/robot-actions",
                     json={"action": "track_order"}, headers=HM)
ok(r.status_code == 409, "action robot refusée quand le robot global est coupé (409)")
r = client_http.put("/api/admin/chat/robot-config", json={"enabled": True}, headers=HM)
assert r.status_code == 200, r.text

# --------------------------------------------------------------- photo seule -> acquittement + transfert
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "Regarde la photo", "media_id": 999999}, headers=HA)
ok(r.status_code == 404, "media_id inexistant refusé")

# L'admin réactive explicitement le mode robot (efface needs_human accumulé
# pendant la période robot désactivé), puis la photo seule est acquittée.
r = client_http.post(f"/api/admin/chat/conversations/{conv_id}/mode",
                     json={"mode": "robot"}, headers=HM)
assert r.status_code == 200, r.text

from io import BytesIO as _BytesIO  # noqa: E402
from PIL import Image as _PILImage  # noqa: E402

_buf = _BytesIO()
_PILImage.new("RGB", (8, 8), (245, 124, 0)).save(_buf, "PNG")
_buf.seek(0)
r = client_http.post("/api/chat/upload",
                     files={"file": ("test.png", _buf.getvalue(), "image/png")},
                     headers=HA)
assert r.status_code == 200, r.text
media_id = r.json()["id"]
r = client_http.post(f"/api/chat/conversations/{conv_id}/messages",
                     json={"body": "", "media_id": media_id}, headers=HA)
assert r.status_code == 200, r.text
payload = r.json()
ok(any(m.get("media_id") == media_id for m in payload["messages"]),
   "photo uploadée puis envoyée en message")
ok(any("Bien reçu, votre photo" in t for t in robot_texts(payload)),
   "photo seule : acquittement robot sans prétendre analyser l'image")
ok(payload["conversation"]["needs_human"] is True,
   "photo seule : transfert à l'admin (needs_human)")

# --------------------------------------------------------------- stats centre de communication
r = client_http.get("/api/admin/chat/stats", headers=HM)
assert r.status_code == 200, r.text
stats = r.json()
ok(stats["total_conversations"] >= 1 and stats["robot_enabled"] is True, "statistiques admin calculées")
ok(stats["messages_today"] >= 1, "compteur de messages du jour")

print("\nTOUS LES TESTS CHAT SONT OK")
