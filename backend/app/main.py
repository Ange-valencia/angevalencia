import asyncio
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .api import (admin, ads, app_config, app_update, auth, catalog, chat, notifications,
                  payment_providers, orders, payments, reviews, stock_robot, suppliers,
                  transport, uploads)
from .bootstrap import bootstrap
from .config import settings
from .database import Base, engine
from . import models  # noqa: F401  (enregistre les tables)
from .robot.robot import stock_robot as stock_robot_service

Base.metadata.create_all(bind=engine)

def _ensure_schema():
    """Migration légère additive (sans toucher au reste)."""
    import secrets
    from sqlalchemy import inspect, text
    insp = inspect(engine)
    tables = set(insp.get_table_names())
    with engine.begin() as conn:
        if "orders" in tables:
            cols = {c["name"] for c in insp.get_columns("orders")}
            if "unique_code" not in cols:
                conn.execute(text("ALTER TABLE orders ADD COLUMN unique_code VARCHAR(20)"))
            # backfill : un code unique CMD-XXXX par commande existante, jamais réutilisé
            rows = conn.execute(text("SELECT id FROM orders WHERE unique_code IS NULL OR unique_code = ''")).fetchall()
            taken = {r[0] for r in conn.execute(text("SELECT unique_code FROM orders WHERE unique_code IS NOT NULL AND unique_code <> ''")).fetchall()}
            for (oid,) in rows:
                while True:
                    cand = f"CMD-{secrets.randbelow(10000):04d}"
                    if cand not in taken:
                        break
                taken.add(cand)
                conn.execute(text("UPDATE orders SET unique_code = :c WHERE id = :i"), {"c": cand, "i": oid})
            conn.execute(text("CREATE UNIQUE INDEX IF NOT EXISTS ix_orders_unique_code ON orders(unique_code)"))
        if "payments" in tables:
            pcols = {c["name"] for c in insp.get_columns("payments")}
            if "payer_number" not in pcols:
                conn.execute(text("ALTER TABLE payments ADD COLUMN payer_number VARCHAR(50)"))
            if "amount_received_xof" not in pcols:
                conn.execute(text("ALTER TABLE payments ADD COLUMN amount_received_xof INTEGER"))
                conn.execute(text("UPDATE payments SET amount_received_xof = amount_xof WHERE amount_received_xof IS NULL"))

_ensure_schema()
bootstrap()


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Démarre le robot intelligent de stock en arrière-plan + reprise après redémarrage."""
    stock_robot_service.start_background()
    try:
        yield
    finally:
        await stock_robot_service.stop_background()


app = FastAPI(
    title=settings.app_name,
    version="0.1.0",
    description="API AngeValencia — produits disponibles en Côte d'Ivoire et retrait auprès de compagnies de transport locales.",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.middleware("http")
async def _no_store_api_responses(request, call_next):
    """Empêche le cache (navigateur/proxy) sur les réponses API dynamiques.

    Sans cet en-tête, l'admin web peut afficher des listes périmées (produits,
    commandes, paiements...) même quand les données ont changé côté serveur.
    Les endpoints qui gèrent eux-mêmes leur cache (ex. médias avec Cache-Control
    explicite, app-config) ne sont pas écrasés.
    """
    response = await call_next(request)
    path = request.url.path
    if path.startswith(settings.api_prefix) and "cache-control" not in response.headers:
        response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate"
        response.headers["Pragma"] = "no-cache"
        response.headers["Expires"] = "0"
    return response

prefix = settings.api_prefix
app.include_router(auth.router, prefix=f"{prefix}/auth", tags=["auth"])
app.include_router(transport.router, prefix=f"{prefix}/transport", tags=["transport"])
app.include_router(catalog.router, prefix=f"{prefix}/catalog", tags=["catalogue"])
app.include_router(orders.router, prefix=f"{prefix}/orders", tags=["commandes"])
app.include_router(notifications.router, prefix=f"{prefix}/notifications", tags=["notifications"])
app.include_router(payment_providers.router, prefix=f"{prefix}", tags=["payment-providers"])
app.include_router(payments.router, prefix=f"{prefix}/payments", tags=["paiements"])
app.include_router(reviews.router, prefix=f"{prefix}", tags=["avis"])
app.include_router(ads.router, prefix=f"{prefix}", tags=["publicites"])
app.include_router(uploads.router, prefix=f"{prefix}", tags=["médias"])
app.include_router(admin.router, prefix=f"{prefix}/admin", tags=["administration"])
app.include_router(app_update.router, prefix=f"{prefix}", tags=["app-update"])
app.include_router(app_config.router, prefix=f"{prefix}", tags=["app-config"])
# Robot intelligent de stock
app.include_router(stock_robot.router, prefix=f"{prefix}/admin/stock-robot", tags=["robot-stock"])
app.include_router(suppliers.router, prefix=f"{prefix}/admin/suppliers", tags=["fournisseurs"])
# Messagerie écrite Assistance + robot de communication (aucun appel vocal/vidéo)
app.include_router(chat.router, prefix=f"{prefix}/chat", tags=["assistance"])
app.include_router(chat.admin_router, prefix=f"{prefix}/admin/chat", tags=["centre-de-communication"])


@app.get("/")
def root():
    return {"name": settings.app_name, "status": "ok"}


@app.get("/health")
def health():
    return {"status": "ok"}
