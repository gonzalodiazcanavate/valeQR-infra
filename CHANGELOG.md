# Changelog

Todos los cambios relevantes de este repositorio. Formato: [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/); versionado semántico.

## [Unreleased]

### Eliminado
- CI de GitHub Actions eliminada hasta que el proyecto esté más avanzado (`.github/workflows/ci.yml`).

### Añadido
- Infraestructura inicial: Compose (dev y producción), Caddy, scripts de despliegue/rollback, backups cifrados con age y runbooks.
- Variables de entorno de ejemplo para desarrollo, staging y producción.
- `CHANGELOG.md` del repositorio (T04).
- Servicio worker y Mailpit para desarrollo (T12).

### Cambiado
- Secreto `CONTRACT_DEPLOY_KEY` documentado como innecesario y plantillas/agentes sin referencias a `valeQR-contract` (retirado, ADR-017 de `valeQR-docs`).
- `deploy.sh` descarga y reinicia también el worker y lo comprueba tras el despliegue; variables `SMTP_URL`, `EMAIL_FROM` y `APP_PUBLIC_URL` en los `*.env.example` (T12).
- CI por ramas de versión: validación en `pull_request` y `push` a `v*/snapshot`, `v*/release` y `main` (T04).
- `AGENTS.md` documenta el flujo de ramas por versión y el changelog obligatorio; `docs/deploy.md` documenta que producción se despliega desde tags de `release` y `snapshot` irá a staging (T04).
