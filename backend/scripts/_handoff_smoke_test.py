"""Test de bout en bout du transfert de session natif -> UI web.

Vérifie :
- l'émission d'un code à usage unique (client et admin) ;
- l'échange du code contre un JWT ;
- le rejet du rejeu et des codes expirés ;
- la config distante (/api/app-config) et son en-tête no-store.

Usage : backend/.venv/bin/python backend/scripts/_handoff_smoke_test.py
"""
import os
import sys
import tempfile
from datetime import datetime, timedelta, timezone

DB = os.path.join(tempfile.gettempdir(), "av_handoff_test.db")
if os.path.exists(DB):
    os.remove(DB)
os.environ["DATABASE_URL"] = f"sqlite:///{DB}"
os.environ.pop("APP_CONFIG_PATH", None)

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from fastapi.testclient import TestClient  # noqa: E402

from app.core.security import create_access_token, hash_password  # noqa: E402
from app.database import SessionLocal  # noqa: E402
from app.main import app  # noqa: E402
from app.models import HandoffCode, User  # noqa: E402

client = TestClient(app)
db = SessionLocal()

client_user = User(full_name="Client Handoff", phone="+2250700000101",
                   password_hash=hash_password("x"), role="client")
admin_user = User(full_name="Admin Handoff", phone="+2250700000102",
                  password_hash=hash_password("x"), role="admin")
db.add_all([client_user, admin_user])
db.commit()

tok_client = create_access_token(client_user.id, "", "client")
tok_admin = create_access_token(admin_user.id, "", "admin")
hc = {"Authorization": f"Bearer {tok_client}"}
ha = {"Authorization": f"Bearer {tok_admin}"}

# --- émission + échange client ---
r = client.post("/api/auth/handoff", headers=hc)
assert r.status_code == 200, r.text
issued = r.json()
assert len(issued["code"]) >= 20, issued
assert issued["expires_in"] > 0, issued

r = client.post("/api/auth/handoff/exchange", json={"code": issued["code"]})
assert r.status_code == 200, r.text
exchanged = r.json()
assert exchanged["token"], exchanged
assert exchanged["user"]["role"] == "client", exchanged
assert exchanged["user"]["id"] == client_user.id, exchanged

# --- rejeu interdit ---
r = client.post("/api/auth/handoff/exchange", json={"code": issued["code"]})
assert r.status_code == 400, r.text

# --- émission + échange admin ---
r = client.post("/api/auth/handoff", headers=ha)
assert r.status_code == 200, r.text
code_admin = r.json()["code"]
r = client.post("/api/auth/handoff/exchange", json={"code": code_admin})
assert r.status_code == 200, r.text
assert r.json()["user"]["role"] == "admin", r.text

# --- code expiré ---
from app.api.auth import _handoff_hash  # noqa: E402

expired = "code-expire-pour-test-123456"
db.add(HandoffCode(
    user_id=client_user.id,
    code_hash=_handoff_hash(expired),
    role="client",
    expires_at=datetime.now(timezone.utc).replace(tzinfo=None) - timedelta(seconds=5),
    used=False,
))
db.commit()
r = client.post("/api/auth/handoff/exchange", json={"code": expired})
assert r.status_code == 400, r.text

# --- code inconnu ---
r = client.post("/api/auth/handoff/exchange", json={"code": "x" * 32})
assert r.status_code == 400, r.text

# --- auth requise pour émettre ---
r = client.post("/api/auth/handoff")
assert r.status_code == 401, r.text

# --- config distante ---
r = client.get("/api/app-config")
assert r.status_code == 200, r.text
cfg = r.json()
assert "client" in cfg and "admin" in cfg, cfg
assert cfg["client"]["remote_ui"]["url"].startswith("https://"), cfg
assert r.headers.get("cache-control", "").startswith("no-store"), r.headers

print("OK handoff client/admin, rejeu et expiration rejetés")
print("OK /api/app-config no-store, structure client/admin")
