from fastapi import APIRouter
import json
import os

router = APIRouter()


@router.get("/app-version")
def app_version():
    config_path = "/data/app_versions.json"
    default = {
        "latest_version": "1.0.5",
        "version_code": 6,
        "download_url": "https://2-29-14-242.sslip.io/AngeValencia-Client-2026-11-26-r1.apk",
        "admin_download_url": "https://2-29-14-242.sslip.io/AngeValencia-Admin-2026-11-26-r1.apk",
        "min_version": "1.0.0",
        "mandatory": False,
        "changelog": "Version initiale"
    }
    if os.path.exists(config_path):
        try:
            with open(config_path, "r", encoding="utf-8") as f:
                data = json.load(f)
                return data
        except Exception:
            return default
    return default
