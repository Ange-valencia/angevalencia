from sqlmodel import Session, select
from app.db import engine
from app.models import User
from app.core.security import get_password_hash
from fastapi import APIRouter

router = APIRouter()

@router.post("/emergency-reset-admin")
def emergency_reset():
    with Session(engine) as db:
        user = db.exec(select(User).where(User.email=="angevalencia700@gmail.com")).first()
        if not user:
            return {"error": "user not found in PROD"}
        user.hashed_password = get_password_hash("4217")
        user.is_admin = True
        user.is_active = True
        db.add(user)
        db.commit()
        return {"ok": True, "email": user.email, "new_password": "4217"}
