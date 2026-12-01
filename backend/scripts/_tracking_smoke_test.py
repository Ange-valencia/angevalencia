import os
import sys
import tempfile

DB = os.path.join(tempfile.gettempdir(), "av_tracking_test.db")
if os.path.exists(DB):
    os.remove(DB)
os.environ["DATABASE_URL"] = f"sqlite:///{DB}"

sys.path.insert(0, "/home/ange-eudes/angevalencia/backend")

from fastapi.testclient import TestClient  # noqa: E402
from app.main import app  # noqa: E402
from app.database import SessionLocal  # noqa: E402
from app.models import (Category, City, CompanyServesCity, Notification, Order,  # noqa: E402
                        OrderStatusHistory, OrderTracking, OrderTrackingEvent,
                        Payment, Product, TransportCompany, User)
from app.core.security import create_access_token, hash_password  # noqa: E402
from app.bootstrap import backfill_order_tracking  # noqa: E402

client = TestClient(app)
db = SessionLocal()

client_user = User(full_name="Client Test", phone="+2250700000001",
                   password_hash=hash_password("x"), role="client")
admin_user = User(full_name="Admin Test", phone="+2250700000002",
                  password_hash=hash_password("x"), role="admin")
db.add_all([client_user, admin_user])
db.flush()

cat = db.query(Category).first()
if cat is None:
    cat = Category(name="Test")
    db.add(cat)
    db.flush()
product = Product(category_id=cat.id, name="Produit Test", price_xof=5000,
                  is_active=True)
db.add(product)
db.flush()

city = (db.query(City).join(CompanyServesCity,
                            CompanyServesCity.city_id == City.id).first())
assert city is not None, "pas de ville desservie par une compagnie"
company = (db.query(TransportCompany)
           .join(CompanyServesCity, CompanyServesCity.company_id == TransportCompany.id)
           .filter(CompanyServesCity.city_id == city.id).first())
db.commit()

tok_c = create_access_token(client_user.id, "", "client")
tok_a = create_access_token(admin_user.id, "", "admin")
hc = {"Authorization": f"Bearer {tok_c}"}
ha = {"Authorization": f"Bearer {tok_a}"}

r = client.post("/api/orders", headers=hc, json={
    "items": [{"product_id": product.id, "quantity": 1}],
    "city_id": city.id,
    "company_id": company.id,
    "payment_method": "wave",
    "operator_transaction_id": "WAVE-TX-001",
})
assert r.status_code == 200, r.text
order = r.json()
oid = order["id"]
assert order["tracking_status"] == "confirmee", order
assert "tracking_history" not in order, "historique interne ne doit pas fuiter client"
assert order["status"] == "commande_recue", order
assert order["paid_at"] is not None, order
assert order["payments"][0]["status"] == "success", order
db.expire_all()
status_history = [
    h.status for h in db.query(OrderStatusHistory)
    .filter(OrderStatusHistory.order_id == oid)
    .order_by(OrderStatusHistory.id)
]
assert status_history == ["commande_recue", "payee"], status_history
print("OK creation commande Wave, suivi =", order["tracking_status"])
print("OK paiement auto: statut logistique inchangé, paid_at + historique payee")

r = client.put(f"/api/orders/{oid}/tracking", headers=hc, json={"status": "preparee"})
assert r.status_code in (404, 405, 401, 403), r.status_code
r = client.put(f"/api/admin/orders/{oid}/tracking", headers=hc, json={"status": "preparee"})
assert r.status_code == 403, r.text
print("OK client ne peut pas modifier le suivi (403)")

expected = ["preparee", "remise_livreur", "en_livraison", "arrivee_destination"]
for status in expected:
    r = client.put(f"/api/admin/orders/{oid}/tracking", headers=ha,
                   json={"status": status, "note": f"test {status}"})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["tracking_status"] == status, body
    print("OK admin ->", status)

r = client.get(f"/api/orders/{oid}", headers=hc)
assert r.status_code == 200, r.text
assert r.json()["tracking_status"] == "arrivee_destination", r.json()
assert "tracking_history" not in r.json()
print("OK client voit arrivee_destination")

r = client.put(f"/api/admin/orders/{oid}/tracking", headers=ha,
               json={"status": "arrivee_destination"})
assert r.status_code == 200
db.expire_all()
notes = (db.query(Notification).filter(Notification.order_id == oid,
                                       Notification.type.like("tracking_%")).all())
types = [n.type for n in notes]
assert len(types) == len(set(types)), types
assert set(types) == {
    "tracking_confirmee", "tracking_remise_livreur",
    "tracking_en_livraison", "tracking_arrivee_destination"}, types
events = db.query(OrderTrackingEvent).filter(OrderTrackingEvent.order_id == oid).all()
assert len(events) == 5, [e.status for e in events]
print("OK notifications sans doublon:", sorted(types))
print("OK historique interne:", [e.status for e in events])

r = client.get(f"/api/admin/orders/{oid}", headers=ha)
assert r.status_code == 200, r.text
hist = r.json()["tracking_history"]
assert len(hist) == 5
assert hist[-1]["changed_at"] is not None
assert hist[-1]["changed_by_name"] == "Admin Test"
print("OK admin voit l'historique date/nom")

r = client.get(f"/api/orders/{oid}", headers=hc)
assert r.json()["payments"][0]["status"] == "success"
print("OK paiement produit intact")

db.expire_all()
paid_order = db.get(Order, oid)
assert paid_order.status == "commande_recue", paid_order.status
assert paid_order.tracking.status == "arrivee_destination", paid_order.tracking.status
print("OK 5 étapes sans modifier le statut logistique")

r = client.post("/api/orders", headers=hc, json={
    "items": [{"product_id": product.id, "quantity": 1}],
    "city_id": city.id,
    "company_id": company.id,
    "payment_method": "wave",
})
assert r.status_code == 200, r.text
manual = r.json()
mid = manual["id"]
mpid = manual["payments"][0]["id"]
assert manual["status"] == "commande_recue", manual
assert manual["paid_at"] is None, manual
assert manual["payments"][0]["status"] == "pending", manual
print("OK commande Wave sans code: paiement en attente")

r = client.post(f"/api/admin/payments/{mpid}/confirm", headers=ha)
assert r.status_code == 200, r.text
manual = r.json()
assert manual["status"] == "commande_recue", manual
assert manual["paid_at"] is not None, manual
assert manual["payments"][0]["status"] == "success", manual
db.expire_all()
mpayment = db.get(Payment, mpid)
morder = db.get(Order, mid)
assert mpayment.confirmed_at is not None
assert morder.paid_at == mpayment.confirmed_at
manual_history = [
    h.status for h in db.query(OrderStatusHistory)
    .filter(OrderStatusHistory.order_id == mid)
    .order_by(OrderStatusHistory.id)
]
assert manual_history == ["commande_recue", "payee"], manual_history
print("OK confirmation manuelle Wave: paid_at = confirmed_at, historique payee")

r = client.put(f"/api/admin/orders/{mid}/tracking", headers=ha,
               json={"status": "preparee"})
assert r.status_code == 200, r.text
body = r.json()
assert body["status"] == "commande_recue", body
assert body["tracking_status"] == "preparee", body
print("OK suivi 5 étapes intact après confirmation manuelle")

legacy = Order(code="AV-LEGACY-1", user_id=client_user.id, status="disponible_compagnie",
               total_product_xof=5000, shipping_fee_status="pending",
               city_id=city.id, company_id=company.id)
db.add(legacy)
db.commit()
backfill_order_tracking(db)
db.expire_all()
tr = db.query(OrderTracking).filter(OrderTracking.order_id == legacy.id).first()
assert tr is not None and tr.status == "arrivee_destination", tr
assert db.query(OrderTrackingEvent).filter(
    OrderTrackingEvent.order_id == legacy.id).count() == 1
backfill_order_tracking(db)
db.expire_all()
assert db.query(OrderTracking).filter(OrderTracking.order_id == legacy.id).count() == 1
print("OK backfill commandes existantes idempotent")

print("\nTOUS LES TESTS BACKEND PASSENT")
