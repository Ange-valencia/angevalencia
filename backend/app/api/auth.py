import hashlib
import hmac
import secrets
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import func
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..config import settings
from ..core import mailer
from ..core.dependencies import get_current_user, require_client
from ..core.security import create_access_token, hash_password
from ..database import get_db
from ..models import HandoffCode, OtpCode, PinResetRequest, User
from ..schemas import (AuthOut, HandoffExchangeIn, HandoffOut, LoginRequestIn,
                       LoginVerifyIn, MessageOut, PinResetConfirmIn,
                       PinResetRequestIn, ProfileUpdateIn, RegisterIn,
                       RegisterVerifyIn, UserOut)

router = APIRouter()


def _phone_forms(value: str) -> list[str]:
    """Toutes les écritures possibles d'un même numéro ivoirien."""
    raw = value.strip()
    digits = raw.lstrip("+")
    if digits.startswith("225"):
        digits = digits[3:]
    forms = {raw, digits}
    if digits.startswith("0") and len(digits) <= 12:
        forms.update({"+225" + digits, "225" + digits})
    elif len(digits) == 8:
        forms.update({"0" + digits, "+225" + digits, "225" + digits})
    return sorted(f for f in forms if f)


def _find_client(db: Session, identifier: str) -> User | None:
    """Retrouve un compte par e-mail ou téléphone (formes +225 incluses)."""
    identifier = identifier.strip()
    if not identifier:
        return None
    if "@" in identifier:
        return db.query(User).filter(
            func.lower(User.email) == identifier.lower()).first()
    for candidate in _phone_forms(identifier):
        user = db.query(User).filter(User.phone == candidate).first()
        if user is not None:
            return user
    return None


def _mask_email(address: str) -> str:
    local, _, domain = address.partition("@")
    if not domain:
        return "ton adresse e-mail"
    return f"{local[:1]}***@{domain}"


def _client_token(user: User) -> AuthOut:
    token = create_access_token(user.id, user.email or user.phone or "", user.role)
    return AuthOut(token=token, user=UserOut.model_validate(user))


def _handoff_hash(code: str) -> str:
    return hmac.new(settings.secret_key.encode(),
                    f"handoff:{code}".encode(), hashlib.sha256).hexdigest()


@router.post("/handoff", response_model=HandoffOut)
def create_handoff(user: User = Depends(get_current_user),
                   db: Session = Depends(get_db)):
    """Émet un code à usage unique pour ouvrir l'UI web distante connectée.

    Appelé par le shell Android juste avant de charger la WebView. Le code est
    ensuite placé dans le fragment d'URL (non journalisé par le proxy), puis
    échangé par l'UI web contre un JWT classique.
    """
    now = datetime.now(timezone.utc)
    # Nettoyage opportuniste : on ne conserve pas de codes expirés/consommés.
    db.query(HandoffCode).filter(HandoffCode.expires_at < now).delete(
        synchronize_session=False)
    code = secrets.token_urlsafe(32)
    db.add(HandoffCode(
        user_id=user.id,
        code_hash=_handoff_hash(code),
        role=user.role,
        expires_at=now + timedelta(seconds=settings.handoff_ttl_seconds),
        used=False,
    ))
    db.commit()
    return HandoffOut(code=code, expires_in=settings.handoff_ttl_seconds)


@router.post("/handoff/exchange", response_model=AuthOut)
def exchange_handoff(data: HandoffExchangeIn, db: Session = Depends(get_db)):
    """Échange un code de transfert contre un JWT (usage unique, courte durée)."""
    digest = _handoff_hash(data.code.strip())
    record = (db.query(HandoffCode)
              .filter(HandoffCode.code_hash == digest,
                      HandoffCode.used.is_(False))
              .order_by(HandoffCode.id.desc())
              .first())
    if record is None:
        raise HTTPException(400, "Code de session invalide ou déjà utilisé")

    now = datetime.now(timezone.utc)
    expires = record.expires_at
    if expires.tzinfo is None:  # SQLite renvoie des datetimes naïfs
        expires = expires.replace(tzinfo=timezone.utc)
    if expires < now:
        record.used = True
        db.commit()
        raise HTTPException(400, "Code de session expiré")

    # Consommation atomique : un deuxième échange simultané échoue.
    consumed = (db.query(HandoffCode)
                .filter(HandoffCode.id == record.id,
                        HandoffCode.used.is_(False))
                .update({"used": True}, synchronize_session=False))
    db.commit()
    if consumed != 1:
        raise HTTPException(400, "Code de session invalide ou déjà utilisé")

    user = db.get(User, record.user_id)
    if user is None:
        raise HTTPException(400, "Compte introuvable")
    return _client_token(user)


def _utcnow() -> datetime:
    return datetime.now(timezone.utc).replace(tzinfo=None)


def _otp_hash(email: str, code: str) -> str:
    payload = f"{email}:{code}".encode()
    return hmac.new(settings.secret_key.encode(), payload, hashlib.sha256).hexdigest()


def _issue_code(db: Session, *, purpose: str, email: str, phone: str,
                full_name: str, recipient: str) -> str:
    """Génère et envoie un OTP ; renvoie l'adresse destinataire masquée."""
    email = email.lower()
    now = _utcnow()
    last = (db.query(OtpCode)
            .filter(func.lower(OtpCode.email) == email,
                    OtpCode.purpose == purpose)
            .order_by(OtpCode.id.desc())
            .first())
    if last is not None and not last.used and last.created_at is not None:
        age = (now - last.created_at.replace(tzinfo=None)).total_seconds()
        if age < settings.otp_resend_seconds:
            raise HTTPException(
                429, "Patiente une minute avant de demander un nouveau code.")

    if not mailer.is_configured():
        raise HTTPException(
            503, "L'envoi des codes est momentanément indisponible.")

    code = f"{secrets.randbelow(10000):04d}"
    db.query(OtpCode).filter(
        func.lower(OtpCode.email) == email,
        OtpCode.purpose == purpose,
        OtpCode.used.is_(False),
    ).update({"used": True}, synchronize_session=False)

    record = OtpCode(
        purpose=purpose,
        email=email,
        phone=phone,
        full_name=full_name,
        code_hash=_otp_hash(email, code),
        expires_at=now + timedelta(minutes=settings.otp_expire_minutes),
        used=False,
    )
    db.add(record)
    db.commit()

    action = "créer ton compte" if purpose == "register" else "te connecter"
    try:
        mailer.send_email(
            recipient,
            "Votre code AngeValencia",
            f"Bonjour {full_name},\n\n"
            f"Ton code pour {action} est : {code}\n\n"
            f"Il expire dans {settings.otp_expire_minutes} minutes. "
            "Si tu n'es pas à l'origine de cette demande, ignore ce message.\n\n"
            "— AngeValencia",
        )
    except mailer.MailerError:
        record.used = True
        db.commit()
        raise HTTPException(
            502,
            "Impossible d'envoyer le code pour le moment. Réessaie plus tard.")

    return _mask_email(recipient)


def _consume_code(db: Session, *, purpose: str, email: str, code: str) -> OtpCode:
    """Vérifie un OTP ; lève une erreur ou marque le code comme utilisé."""
    email = email.lower()
    record = (db.query(OtpCode)
              .filter(func.lower(OtpCode.email) == email,
                      OtpCode.purpose == purpose,
                      OtpCode.used.is_(False))
              .order_by(OtpCode.id.desc())
              .first())
    if record is None:
        raise HTTPException(400, "Aucun code actif. Demande un nouveau code.")

    now = _utcnow()
    if record.expires_at.replace(tzinfo=None) < now:
        raise HTTPException(400, "Code expiré. Demande un nouveau code.")
    if record.attempts >= settings.otp_max_attempts:
        raise HTTPException(
            429, "Trop de tentatives. Demande un nouveau code.")

    if not hmac.compare_digest(record.code_hash, _otp_hash(email, code)):
        record.attempts += 1
        db.commit()
        remaining = max(settings.otp_max_attempts - record.attempts, 0)
        raise HTTPException(
            400, f"Code incorrect ({remaining} essai(s) restant(s)).")

    record.used = True
    return record


@router.post("/register", response_model=MessageOut)
def register_legacy():
    """Ancien point d'inscription : remplacé par la vérification OTP."""
    raise HTTPException(
        410,
        "Mise à jour de l'application requise pour créer un compte.")


@router.post("/register/request-code", response_model=MessageOut)
def register_request_code(data: RegisterIn, db: Session = Depends(get_db)):
    """Étape 1 : vérifie les informations et envoie un code OTP à 4 chiffres."""
    email = str(data.email).strip().lower()
    phone = data.phone.strip()
    full_name = data.full_name.strip()
    phone_forms = _phone_forms(phone)

    email_user = db.query(User).filter(func.lower(User.email) == email).first()
    phone_user = db.query(User).filter(User.phone.in_(phone_forms)).first()

    if email_user is not None and email_user.role != "client":
        raise HTTPException(400, "Cette adresse e-mail ne peut pas être utilisée")
    if phone_user is not None and phone_user.role != "client":
        raise HTTPException(400, "Ce numéro de téléphone ne peut pas être utilisé")
    if email_user and phone_user and email_user.id != phone_user.id:
        raise HTTPException(
            400, "Cet email et ce téléphone appartiennent à deux comptes différents")

    target = email_user or phone_user
    if target is not None:
        if not target.email:
            raise HTTPException(
                409,
                "Ce compte n'a pas d'e-mail. Contacte le support AngeValencia "
                "pour associer une adresse e-mail.")
        if target.email.lower() != email:
            raise HTTPException(
                409,
                "Ce numéro est associé à un autre e-mail. Connecte-toi avec "
                "l'e-mail associé à ton compte.")
        if target.phone and target.phone not in phone_forms:
            raise HTTPException(
                409,
                "Ce compte est associé à un autre numéro de téléphone. "
                "Connecte-toi ou contacte le support.")
        recipient = target.email
    else:
        recipient = email

    masked = _issue_code(
        db, purpose="register", email=email, phone=phone,
        full_name=full_name, recipient=recipient)
    return MessageOut(
        message=f"Un code à 4 chiffres a été envoyé à {masked}.")


@router.post("/register/verify", response_model=AuthOut)
def register_verify(data: RegisterVerifyIn, db: Session = Depends(get_db)):
    """Étape 2 : valide le code OTP puis crée (ou retrouve) le compte client."""
    email = str(data.email).strip().lower()
    record = _consume_code(
        db, purpose="register", email=email, code=data.code)

    user = db.query(User).filter(func.lower(User.email) == email).first()
    phone_user = db.query(User).filter(
        User.phone.in_(_phone_forms(record.phone))).first()
    if phone_user is not None and (user is None or phone_user.id != user.id):
        raise HTTPException(
            400, "Ce numéro est déjà associé à un autre compte.")
    if user is not None and user.role != "client":
        raise HTTPException(400, "Ce compte n'est pas un compte client")

    if user is None:
        user = User(
            email=email,
            phone=record.phone,
            full_name=record.full_name,
            # Le mot de passe n'est plus utilisé par les clients : on stocke
            # un secret aléatoire interne pour satisfaire la contrainte NOT NULL.
            password_hash=hash_password(secrets.token_urlsafe(32)),
            role="client",
        )
        db.add(user)
    else:
        if not user.phone:
            user.phone = record.phone
        if not user.full_name:
            user.full_name = record.full_name

    record.used = True
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(400, "Email ou téléphone déjà enregistré")
    db.refresh(user)
    return _client_token(user)


@router.post("/find", response_model=MessageOut)
def find_legacy():
    """Ancienne connexion directe : remplacée par la vérification OTP."""
    raise HTTPException(
        410, "Mise à jour de l'application requise pour te connecter.")


@router.post("/login", response_model=MessageOut)
def login_legacy():
    """Ancienne connexion par mot de passe : remplacée par l'OTP."""
    raise HTTPException(
        410, "Mise à jour de l'application requise pour te connecter.")


@router.post("/login/request-code", response_model=MessageOut)
def login_request_code(data: LoginRequestIn, db: Session = Depends(get_db)):
    """Envoie un code OTP à l'e-mail du compte client identifié."""
    user = _find_client(db, data.identifier)
    if user is None or user.role != "client":
        raise HTTPException(
            404, "Aucun compte client trouvé avec ces informations")
    if not user.email:
        raise HTTPException(
            409,
            "Ce compte n'a pas d'e-mail. Contacte le support AngeValencia "
            "pour associer une adresse e-mail.")
    masked = _issue_code(
        db, purpose="login", email=user.email, phone=user.phone or "",
        full_name=user.full_name, recipient=user.email)
    return MessageOut(
        message=f"Un code à 4 chiffres a été envoyé à {masked}.")


@router.post("/login/verify", response_model=AuthOut)
def login_verify(data: LoginVerifyIn, db: Session = Depends(get_db)):
    """Valide le code OTP puis ouvre la session client."""
    user = _find_client(db, data.identifier)
    if user is None or user.role != "client":
        raise HTTPException(
            404, "Aucun compte client trouvé avec ces informations")
    if not user.email:
        raise HTTPException(
            409,
            "Ce compte n'a pas d'e-mail. Contacte le support AngeValencia "
            "pour associer une adresse e-mail.")
    _consume_code(db, purpose="login", email=user.email, code=data.code)
    db.commit()
    return _client_token(user)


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

    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(400, "Email, téléphone ou WhatsApp déjà enregistré")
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