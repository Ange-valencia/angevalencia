from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")

    app_name: str = "AngeValencia API"
    debug: bool = True
    api_prefix: str = "/api"

    # Base de données : sqlite en développement, postgresql en production.
    database_url: str = "sqlite:///./angevalencia.db"

    secret_key: str = "a-changer-en-production"
    jwt_algorithm: str = "HS256"
    access_token_minutes: int = 60 * 24 * 30  # session longue pour mobiles

    # Délai affiché sur les fiches produits / avant commande (D3)
    default_delivery_delay: str = "À confirmer"

    # Règle retours (D2) : jours de garde du colis
    collection_grace_days: int = 14

    # Compte administrateur créé au premier lancement (scripts/seed_db.py)
    admin_email: str = ""
    admin_phone: str = ""
    admin_password: str = ""
    admin_name: str = "AngeValencia"

    # Envoi des codes OTP par e-mail via l'API transactionnelle Brevo.
    # La clé est lue uniquement depuis l'environnement (.env serveur), jamais
    # codée en dur ni incluse dans un APK.
    brevo_api_key: str = ""
    brevo_api_url: str = "https://api.brevo.com/v3/smtp/email"
    brevo_sender_email: str = ""
    brevo_sender_name: str = "AngeValencia"

    # Réponses IA génératives optionnelles. Désactivé par défaut; les secrets
    # restent dans l'environnement serveur et ne sont jamais stockés en base.
    assistant_ai_enabled: bool = False
    assistant_ai_api_key: str = ""
    assistant_ai_base_url: str = ""
    assistant_ai_model: str = ""
    assistant_ai_timeout_seconds: float = 8.0

    otp_expire_minutes: int = 10
    otp_resend_seconds: int = 60
    otp_max_attempts: int = 5

    # Transfert de session natif -> interface web distante (WebView).
    # Code à usage unique, courte durée de vie, transmis via le fragment d'URL.
    handoff_ttl_seconds: int = 60

    # Images (produits + chat) : stockage fichier persistant + limites.
    # En production le volume /data est monté depuis l'hôte (persistant) ;
    # si le dossier n'est pas accessible, repli automatique en base.
    media_storage_dir: str = "/data/media"
    max_upload_mb: int = 15  # taille maximale du fichier source accepté
    # Base publique explicite (ex. https://2-29-14-242.sslip.io). Vide =
    # déduite par requête (X-Forwarded-Proto/Host de Caddy, sinon Host).
    public_base_url: str = ""


settings = Settings()
