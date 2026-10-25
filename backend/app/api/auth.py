import secrets
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ..core.dependencies import get_current_user, require_client
from ..core.security import create_access_token, hash_password, verify_password
from ..database import get_db
from ..models import PinResetRequest, User
from ..schemas import (AuthOut, LoginIn, MessageOut, PinResetConfirmIn,
                       PinResetRequestIn, ProfileUpdateIn, RegisterIn, UserOut)

router = APIRouter()


def _identifier_candidates(identifier: str) -> list[str]:
    """Suppose qu'un numéro local (ex. 0102030405) cache un +225…"""
    candidates = [identifier]
    if identifier.startswith("0") and len(identifier) <= 12:
        candidates += ["+225" + identifier, "225" + identifier]
    return candidates


@router.post("/register", response_model=AuthOut)
def register(data: RegisterIn, db: Session = Depends(get_db)):
    if data.email is None and data.phone is None:
        raise HTTPException(400, "Email ou téléphone requis pour l'inscription")

    if data.email and db.query(User).filter(User.email == data.email).first():
        raise HTTPException(400, "Cet email est déjà enregistré")
    if data.phone and db.query(User).filter(User.phone == data.phone).first():
        raise HTTPException(400, "Ce numéro est déjà enregistré")

    user = User(
        email=data.email,
        phone=data.phone,
        whatsapp_number=data.whatsapp,
        full_name=data.full_name,
        password_hash=hash_password(data.password),
        role="client",
    )
    db.add(user)
    db.commit()
    db.refresh(user)

    token = create_access_token(user.id, user.email or user.phone or "", user.role)
    return AuthOut(token=token, user=UserOut.model_validate(user))


@router.post("/login", response_model=AuthOut)
def login(data: LoginIn, db: Session = Depends(get_db)):
    user = None
    for candidate in _identifier_candidates(data.identifier):
        user = db.query(User).filter(
            (User.email == data.identifier) | (User.phone == candidate)
        ).first()
        if user is not None:
            break
    if user is None or not verify_password(data.password, user.password_hash):
        raise HTTPException(401, "Identifiant ou mot de passe incorrect")
    token = create_access_token(user.id, user.email or user.phone or "", user.role)
    return AuthOut(token=token, user=UserOut.model_validate(user))


@router.get("/me", response_model=UserOut)
def me(user: User = Depends(require_client)):
    return UserOut.model_validate(user)


@router.put("/profile", response_model=UserOut)
def update_profile(data: ProfileUpdateIn, user: User = Depends(require_client),
                   db: Session = Depends(get_db)):
    if data.full_name is not None:
        user.full_name = data.full_name
    if data.email is not None:
        exists = db.query(User).filter(User.email == data.email, User.id != user.id).first()
        if exists:
            raise HTTPException(400, "Cet email est déjà enregistré")
        user.email = data.email
    if data.phone is not None:
        exists = db.query(User).filter(User.phone == data.phone, User.id != user.id).first()
        if exists:
            raise HTTPException(400, "Ce numéro est déjà enregistré")
        user.phone = data.phone
    if data.whatsapp is not None:
        exists = db.query(User).filter(
            User.whatsapp_number == data.whatsapp, User.id != user.id).first()
        if exists:
            raise HTTPException(400, "Ce numéro WhatsApp est déjà enregistré")
        user.whatsapp_number = data.whatsapp
    if data.city_id is not None:
        user.city_id = data.city_id
    if data.preferred_company_id is not None:
        user.preferred_company_id = data.preferred_company_id

    db.commit()
    db.refresh(user)
    return UserOut.model_validate(user)


@router.get("/", response_model=UserOut)
def current_user(user: User = Depends(get_current_user)):
    return UserOut.model_validate(user)


# ---------------------------------------------------------------- code oublié (PIN)
def _normalize(candidate: str) -> list[str]:
    """Toutes les formes d'un même numéro ivoirien (0708091011 ⇄ +225…)."""
    raw = candidate.strip()
    digits = raw.lstrip("+")
    if digits.startswith("225") and digits[3] == "0":
        digits = digits[3:]  # forme internationale → locale
    forms = {raw, digits}
    if digits.startswith("0") and len(digits) <= 12:
        forms.update({"+225" + digits, "225" + digits})
    return sorted(forms)


def _find_request(db: Session, whatsapp: str) -> PinResetRequest | None:
    """Dernière demande en attente correspondant au numéro WhatsApp."""
    codes = _normalize(whatsapp)
    return (
        db.query(PinResetRequest)
        .filter(
            PinResetRequest.status == "pending",
            PinResetRequest.whatsapp.in_(codes),
        )
        .order_by(PinResetRequest.id.desc())
        .first()
    )


@router.post("/pin-reset/request", response_model=MessageOut)
def pin_reset_request(data: PinResetRequestIn, db: Session = Depends(get_db)):
    """Demande d'un code de déverrouillage (envoyé via WhatsApp par l'équipe).

    Réponse générique : on ne révèle pas si le numéro est enregistré, pour
    éviter d'exposer quels comptes existent.
    """
    user = None
    for candidate in _normalize(data.whatsapp):
        user = db.query(User).filter(
            (User.whatsapp_number == candidate) | (User.phone == candidate)
        ).first()
        if user is not None:
            break

    # Les comptes administrateur ne passent pas par ce flux (sécurité).
    if user is not None and user.role != "admin":
        db.add(PinResetRequest(
            user_id=user.id,
            full_name=user.full_name,
            whatsapp=user.whatsapp_number or user.phone or data.whatsapp,
            code=f"{secrets.randbelow(1_000_000):06d}",
            status="pending",
            expires_at=datetime.now(timezone.utc) + timedelta(minutes=30),
        ))
        db.commit()

    return MessageOut(
        message="Demande enregistrée. Si ce numéro est enregistré, "
                "notre équipe vous enverra un code de déverrouillage via WhatsApp.")


@router.post("/pin-reset/confirm", response_model=MessageOut)
def pin_reset_confirm(data: PinResetConfirmIn, db: Session = Depends(get_db)):
    """Valide le code reçu et définit un nouveau code PIN (4 chiffres)."""
    request = _find_request(db, data.whatsapp)
    if request is None:
        raise HTTPException(400, "Aucune demande active pour ce numéro")
    # SQLite renvoie des datetimes naïfs : compare en UTC sans fuseau.
    if request.expires_at < datetime.now(timezone.utc).replace(tzinfo=None):
        raise HTTPException(400, "Code expiré. Faites une nouvelle demande.")
    if request.code != data.code:
        raise HTTPException(400, "Code incorrect")

    user = db.get(User, request.user_id)
    if user is None or user.role == "admin":
        raise HTTPException(400, "Compte introuvable")

    user.password_hash = hash_password(data.password)
    request.status = "resolved"
    db.commit()
    return MessageOut(message="Code mis à jour. Connectez-vous avec votre nouveau code.")