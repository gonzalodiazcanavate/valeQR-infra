# Changelog

Todos los cambios relevantes de este repositorio. Formato: [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/); versionado semántico.

## [Unreleased]

### Eliminado
- CI de GitHub Actions eliminada hasta que el proyecto esté más avanzado (`.github/workflows/ci.yml`).

### Corregido
- `docker-compose.yml` pasa `MFA_ENCRYPTION_KEY` a `api` y `worker`: sin ella no arrancaban en producción. Exige además `APP_PUBLIC_URL` y `EMAIL_FROM`, que vacías también impedían arrancar (T56).
- Ejemplos de entorno: las contraseñas de BD se generan en hexadecimal (un `/` de base64 rompe `DATABASE_URL`) y `EMAIL_FROM` va entre comillas (sin ellas, `backup.sh` fallaba al cargar `compose/.env`) (T56).
- `docs/secrets.md`: comandos de sops corregidos para cifrar y descifrar `secrets/prod.env.enc` (T56).
- `docs/stack.md` ya no dice que CORS esté pendiente (lo implementa la API con `CORS_ORIGINS`); `docs/deploy.md` ya no cita `ci.yml` ni una validación de CI en `snapshot`.

### Añadido
- Gestión y rotación de claves de firma de QR: `QR_SIGNING_KEYS` en Compose y ejemplos de entorno, y runbook de rotación en `docs/secrets.md` (T56).
- Infraestructura inicial: Compose (dev y producción), Caddy, scripts de despliegue/rollback, backups cifrados con age y runbooks.
- Variables de entorno de ejemplo para desarrollo, staging y producción.
- `CHANGELOG.md` del repositorio (T04).
- Servicio worker y Mailpit para desarrollo (T12).

### Cambiado
- `docs/stack.md`: las tareas periódicas (caducidad de tickets) las programa pg-boss en el worker; no se necesita cron en el host (T49).
- Documentación (`docs/deploy.md`, `docs/stack.md`, `AGENTS.md`, agente devops) sin referencias a una CI inexistente: las validaciones se hacen en local y se documenta que ningún workflow publica ya la imagen de la API (se construye y sube a mano antes de desplegar).
- Secreto `CONTRACT_DEPLOY_KEY` documentado como innecesario y plantillas/agentes sin referencias a `valeQR-contract` (retirado, ADR-017 de `valeQR-docs`).
- `deploy.sh` descarga y reinicia también el worker y lo comprueba tras el despliegue; variables `SMTP_URL`, `EMAIL_FROM` y `APP_PUBLIC_URL` en los `*.env.example` (T12).
- CI por ramas de versión: validación en `pull_request` y `push` a `v*/snapshot`, `v*/release` y `main` (T04).
- `AGENTS.md` documenta el flujo de ramas por versión y el changelog obligatorio; `docs/deploy.md` documenta que producción se despliega desde tags de `release` y `snapshot` irá a staging (T04).
