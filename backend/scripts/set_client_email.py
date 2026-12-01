"""Associe un e-mail vérifié à un compte client existant (outil support).

À utiliser après vérification de l'identité du client par téléphone/WhatsApp.
Ne touche jamais aux comptes administrateur.

Usage (sur le serveur) :
    docker compose exec -T angevalencia-api python -m scripts.set_client_email \\
        <telephone_ou_email_actuel> <nouvel_email> [--force]
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from email_validator import EmailNotValidError, validate_email  # noqa: E402
from sqlalchemy import func  # noqa: E402

from app.database import SessionLocal  # noqa: E402
from app.models import User  # noqa: E402


def _phone_forms(value: str) -> list[str]:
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


def _find_client(db, identifier: str) -> User | None:
    if "@" in identifier:
        return db.query(User).filter(
            func.lower(User.email) == identifier.strip().lower()).first()
    for candidate in _phone_forms(identifier):
        user = db.query(User).filter(User.phone == candidate).first()
        if user is not None:
            return user
    return None


def main() -> int:
    args = [a for a in sys.argv[1:] if a != "--force"]
    force = "--force" in sys.argv[1:]
    if len(args) != 2:
        print(__doc__)
        return 2

    identifier, new_email = args
    try:
        normalized = validate_email(new_email, check_deliverability=False).normalized
    except EmailNotValidError as exc:
        print(f"E-mail invalide : {exc}")
        return 1

    db = SessionLocal()
    try:
        user = _find_client(db, identifier)
        if user is None:
            print("Aucun compte client trouvé avec cet identifiant.")
            return 1
        if user.role != "client":
            print("Cet identifiant n'appartient pas à un compte client.")
            return 1

        conflict = db.query(User).filter(
            func.lower(User.email) == normalized.lower(),
            User.id != user.id,
        ).first()
        if conflict is not None:
            print("Cet e-mail est déjà utilisé par un autre compte.")
            return 1

        if user.email and user.email.lower() != normalized.lower() and not force:
            print("Ce compte a déjà un e-mail différent. "
                  "Relance avec --force après vérification du client.")
            return 1

        user.email = normalized
        db.commit()
        print(f"E-mail associé au compte client #{user.id} : {normalized}")
        return 0
    finally:
        db.close()


if __name__ == "__main__":
    raise SystemExit(main())
