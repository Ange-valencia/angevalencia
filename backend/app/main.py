import asyncio
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .api import (admin, app_config, app_update, auth, catalog, notifications, orders,
                  payments, reviews, stock_robot, suppliers, transport, uploads)
from .bootstrap import bootstrap
from .config import settings
from .database import Base, engine
from . import models  # noqa: F401  (enregistre les tables)
from .robot.robot import stock_robot as stock_robot_service

Base.metadata.create_all(bind=engine)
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
    description="API AngeValencia — produits importés de Chine vendus en Côte d'Ivoire.",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

prefix = settings.api_prefix
app.include_router(auth.router, prefix=f"{prefix}/auth", tags=["auth"])
app.include_router(transport.router, prefix=f"{prefix}/transport", tags=["transport"])
app.include_router(catalog.router, prefix=f"{prefix}/catalog", tags=["catalogue"])
app.include_router(orders.router, prefix=f"{prefix}/orders", tags=["commandes"])
app.include_router(notifications.router, prefix=f"{prefix}/notifications", tags=["notifications"])
app.include_router(payments.router, prefix=f"{prefix}/payments", tags=["paiements"])
app.include_router(reviews.router, prefix=f"{prefix}", tags=["avis"])
app.include_router(uploads.router, prefix=f"{prefix}", tags=["médias"])
app.include_router(admin.router, prefix=f"{prefix}/admin", tags=["administration"])
app.include_router(app_update.router, prefix=f"{prefix}", tags=["app-update"])
app.include_router(app_config.router, prefix=f"{prefix}", tags=["app-config"])
# Robot intelligent de stock
app.include_router(stock_robot.router, prefix=f"{prefix}/admin/stock-robot", tags=["robot-stock"])
app.include_router(suppliers.router, prefix=f"{prefix}/admin/suppliers", tags=["fournisseurs"])


@app.get("/")
def root():
    return {"name": settings.app_name, "status": "ok"}


@app.get("/health")
def health():
    return {"status": "ok"}
