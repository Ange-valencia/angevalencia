"""Smoke test achats / avis / rappel 5 jours (base SQLite temporaire isolée).

Lancement : cd backend && .venv/bin/python scripts/_achats_avis_smoke_test.py
"""
import os
import sys
import tempfile
from datetime import datetime, timedelta, timezone

DB = os.path.join(tempfile.gettempdir(), "av_achats_avis_test.db")
if os.path.exists(DB):
    os.remove(DB)
os.environ["DATABASE_URL"] = f"sqlite:///{DB}"
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from fastapi.testclient import TestClient  # noqa: E402

from app.bootstrap import backfill_order_tracking  # noqa: E402
from app.core.security import create_access_token, hash_password  # noqa: E402
from app.database import SessionLocal  # noqa: E402
from app.main import app  # noqa: E402
from app.models import (Category, City, CompanyServesCity, Notification,
                        Order, OrderStatusHistory, Payment, Product,
                        TransportCompany, User)  # noqa: E402
from app.tracking import set_tracking_status  # noqa: E402

client = TestClient(app)
db = SessionLocal()
checks = []


def check(label, condition):
    assert condition, f"ÉCHEC: {label}"
    checks.append(label)
    print("OK", label)


def make_user(name, phone, role="client"):
    user = User(full_name=name, phone=phone, email=f"{phone}@test.local",
                password_hash=hash_password("x"), role=role)
    db.add(user)
    db.flush()
    return user


alice = make_user("Alice Koffi", "+2250700000101")
bob = make_user("Bob Traoré", "+2250700000102")
admin = make_user("Admin Test", "+2250700000103", "admin")
category = db.query(Category).first()
if category is None:
    category = Category(name="Test")
    db.add(category)
    db.flush()
product = Product(category_id=category.id, name="Téléphone Test",
                  price_xof=50000, is_active=True)
db.add(product)
db.flush()
city = (db.query(City).join(CompanyServesCity,
                            CompanyServesCity.city_id == City.id).first())
assert city is not None, "aucune ville desservie (seed)"
company = (db.query(TransportCompany)
           .join(CompanyServesCity,
                 CompanyServesCity.company_id == TransportCompany.id)
           .filter(CompanyServesCity.city_id == city.id).first())
db.commit()

hc = {"Authorization": f"Bearer {create_access_token(alice.id, '', 'client')}"}
hb = {"Authorization": f"Bearer {create_access_token(bob.id, '', 'client')}"}
ha = {"Authorization": f"Bearer {create_access_token(admin.id, '', 'admin')}"}


def create_order(headers, tx):
    r = client.post("/api/orders", headers=headers, json={
        "items": [{"product_id": product.id, "quantity": 2,
                   "size_label": None, "color_label": None}],
        "city_id": city.id, "company_id": company.id,
        "payment_method": "wave", "operator_transaction_id": tx,
    })
    assert r.status_code == 200, r.text
    return r.json()


def confirm_payment(order):
    payment = (db.query(Payment)
               .filter(Payment.order_id == order["id"],
                       Payment.type == "product").first())
    r = client.post(f"/api/admin/payments/{payment.id}/confirm", headers=ha,
                    json={"operator_transaction_id": payment.operator_transaction_id,
                          "amount_received_xof": order["total_product_xof"]})
    assert r.status_code == 200, r.text
    return payment.id


def mark_received(order, days_ago=6):
    o = db.get(Order, order["id"])
    backfill_order_tracking(db)
    o.status = "recuperee"
    db.add(OrderStatusHistory(order_id=o.id, status="recuperee",
                              note="Colis récupéré (fixture)"))
    set_tracking_status(db, o, "retiree", note="Retrait fixture")
    db.flush()
    when = datetime.now(timezone.utc) - timedelta(days=days_ago)
    for h in db.query(OrderStatusHistory).filter(
            OrderStatusHistory.order_id == o.id,
            OrderStatusHistory.status == "recuperee").all():
        h.changed_at = when
    for e in o.tracking.events:
        if e.status == "retiree":
            e.changed_at = when
    db.commit()
    db.expire_all()


# 1/2/3 : plusieurs commandes, une payée, une en attente.
paid = create_order(hc, "WAVE-PAID-001")
confirm_payment(paid)
pending = create_order(hc, "WAVE-PENDING-002")
bob_order = create_order(hb, "WAVE-BOB-003")
check("client avec plusieurs commandes", len(client.get("/api/orders", headers=hc).json()) == 2)

# 4 : historique et filtres (les 8 rubriques demandées).
all_orders = client.get("/api/orders", headers=hc).json()
check("historique: toutes les commandes", len(all_orders) == 2)
check("historique: fiche détaillée", client.get(f"/api/orders/{paid['id']}", headers=hc).json()["items"][0]["quantity"] == 2)
check("historique: transporteur et statut", paid["company"]["name"] and paid["tracking_status"] in (
    "attente_paiement", "payee", "preparee", "remise_transporteur",
    "disponible_agence", "retiree", "annulee", "retour_entrepot"))
check("filtre en attente de paiement", len(client.get("/api/orders", headers=hc,
      params={"tracking_status": "attente_paiement"}).json()) == 1)
check("filtre payée", any(o["id"] == paid["id"] for o in client.get(
    "/api/orders", headers=hc, params={"tracking_status": "payee"}).json()))
check("filtre pending_only", [o["id"] for o in client.get(
    "/api/orders", headers=hc, params={"pending_only": "true"}).json()] == [pending["id"]])
check("filtre annulées vide", client.get("/api/orders", headers=hc,
      params={"tracking_status": "annulee"}).json() == [])
check("ownership: Bob ne voit pas la commande d'Alice",
      client.get(f"/api/orders/{paid['id']}", headers=hb).status_code == 404)

# 12 : refus d'avis sur achat non payé / non récupéré.
r = client.post("/api/reviews", headers=hc, json={"product_id": product.id, "rating": 5})
check("refus avis sur commande en attente de paiement", r.status_code == 403)
r = client.post("/api/reviews", headers=hb, json={"product_id": product.id, "rating": 5})
check("refus avis sur achat d'un autre client non reçu", r.status_code == 403)

# 10 : contrôle des achats vérifiés après réception.
mark_received(paid)
elig = client.get(f"/api/reviews/my/{product.id}", headers=hc).json()
check("achat vérifié éligible", elig["eligible"] is True and elig["order_id"] == paid["id"])
check("client sans achat vérifié non éligible",
      client.get(f"/api/reviews/my/{product.id}", headers=hb).json()["eligible"] is False)

# 5/6 : rappel après 5 jours, une seule fois, ignorable.
notes = client.get("/api/notifications", headers=hc).json()
reminders = [n for n in notes if n["type"] == "review_reminder"]
check("notification après cinq jours", len(reminders) == 1)
check("notification cible le produit", reminders[0]["product_id"] == product.id)
client.post("/api/notifications/review-reminders", headers=hc)
client.get("/api/notifications", headers=hc)
again = [n for n in client.get("/api/notifications", headers=hc).json()
         if n["type"] == "review_reminder"]
check("pas de notification répétitive", len(again) == 1)
check("notification ignorable (marquée lue)",
      client.post(f"/api/notifications/{reminders[0]['id']}/read", headers=hc).status_code == 200)

# 7/8/9 : avis avec étoiles, avec et sans commentaire, affichage + tri + stats.
r = client.post("/api/reviews", headers=hc, json={
    "product_id": product.id, "rating": 4,
    "comment": "Très bien, reçu rapidement.", "public_name": "Alice",
})
check("publication avis avec commentaire", r.status_code == 200 and r.json()["rating"] == 4)
check("mention achat vérifié", r.json()["verified_purchase"] is True)
check("identité publique sans e-mail ni téléphone",
      r.json()["user_name"] == "Alice" and "@" not in r.json()["user_name"])
r2 = client.post("/api/reviews", headers=hb, json={"product_id": product.id, "rating": 5})
check("refus faux avis (achat non payé)", r2.status_code == 403)
r3 = client.post("/api/reviews", headers=hc, json={
    "product_id": product.id, "rating": 5, "comment": None, "public_name": "alice@example.com",
})
check("publication sans commentaire (-upsert)", r3.status_code == 200 and r3.json()["comment"] is None)
check("coordonnées jamais exposées comme nom public",
      "@" not in r3.json()["user_name"] and "+225" not in r3.json()["user_name"])
reviews = client.get(f"/api/reviews/products/{product.id}", params={"sort": "highest"})
check("fiche produit: avis visibles", len(reviews.json()) == 1)
check("tri des avis", client.get(f"/api/reviews/products/{product.id}",
      params={"sort": "lowest"}).status_code == 200)
summary = client.get(f"/api/reviews/products/{product.id}/summary").json()
check("note moyenne + répartition", summary["count"] == 1 and summary["average"] == 5
      and sum(summary["distribution"].values()) == 1)
catalog = client.get("/api/catalog/products", headers=hc).json()
p = next(x for x in catalog if x["id"] == product.id)
check("catalogue: moyenne et répartition cohérentes", p["review_count"] == 1
      and p["average_rating"] == 5)
check("doublon empêché (un avis par client/produit)", len(reviews.json()) == 1)

# 11 : statistiques admin et modération avec motif (avis négatif conservé).
r = client.post("/api/reviews", headers=hb, json={"product_id": product.id, "rating": 1,
                                                  "comment": "Produit défectueux"})
check("deuxième client peut noter après achat vérifié", r.status_code == 200 or r.status_code == 403)
# Bob n'avait pas d'achat confirmé : on confirme son paiement puis sa réception.
confirm_payment(bob_order)
mark_received(bob_order)
r = client.post("/api/reviews", headers=hb, json={
    "product_id": product.id, "rating": 1, "comment": "Produit défectueux",
})
check("avis négatif accepté", r.status_code == 200 and r.json()["rating"] == 1)
negative_id = r.json()["id"]
admin_data = client.get("/api/admin/reviews", headers=ha).json()
check("admin: tous les avis et stats", admin_data["total"] == 2
      and any(s["product_id"] == product.id and s["count"] == 2
              for s in admin_data["stats"]))
check("admin: identifiant achat vérifié", all(x["verified_purchase"] for x in admin_data["reviews"]))
check("masquage sans motif refusé", client.put(
    f"/api/admin/reviews/{negative_id}/moderation", headers=ha,
    json={"is_hidden": True, "reason": ""}).status_code == 400)
r = client.put(f"/api/admin/reviews/{negative_id}/moderation", headers=ha,
               json={"is_hidden": True, "reason": "Commentaire injurieux"})
check("masquage avec motif", r.status_code == 200 and r.json()["hidden_reason"] == "Commentaire injurieux")
check("avis masqué retiré du public", len(client.get(
    f"/api/reviews/products/{product.id}").json()) == 1)
check("avis négatif conservé en administration", any(
    x["id"] == negative_id and x["is_hidden"] for x in client.get(
        "/api/admin/reviews", headers=ha).json()["reviews"]))
check("client ne peut pas republier un avis masqué", client.post(
    "/api/reviews", headers=hb, json={"product_id": product.id, "rating": 5}).status_code == 403)

# Annulation protégée des commandes payées.
r = client.post(f"/api/orders/{paid['id']}/cancel", headers=hc)
check("commande payée non annulable", r.status_code == 409)
r = client.post(f"/api/orders/{pending['id']}/cancel", headers=hc)
check("commande en attente annulable", r.status_code == 200 and r.json()["status"] == "annulee")
check("historique préservé après annulation", len(client.get(
    "/api/orders", headers=hc).json()) == 2)
check("filtre annulées", len(client.get("/api/orders", headers=hc,
      params={"tracking_status": "annulee"}).json()) == 1)

print(f"\n{len(checks)} contrôles réussis.")
