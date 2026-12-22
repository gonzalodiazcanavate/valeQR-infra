# Changelog

Todos los cambios relevantes de este repositorio. Formato: [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/); versionado semántico.

## [Unreleased]

### Documentación
- El versionado es independiente por repositorio: regla explícita y sin versiones «en curso» escritas a mano.

### Añadido (formulario de contacto)
- `valeqr.es` pasa `/v1/contact` a la API de producción; variables `CONTACT_EMAIL_TO`, `CONTACT_RATE_LIMIT_MAX` y `CONTACT_DAILY_MAX` en `api`.

### Añadido
- Sitio estático de `valeqr.es` en Caddy (`SITE_DOMAIN`, `SITE_ROOT`; inactivo por defecto; `www` → 301 al apex; 404 real, CSP, HSTS y caché inmutable para `/_astro/*`) y scripts `site-release.sh` / `site-deploy.sh` (producción desde tag, despliegue atómico) (T135).

### Seguridad
- `X-Robots-Tag: noindex, nofollow` en la SPA de producción (`APP_DOMAIN`), sin tocar `/v1/*` (N9, T135).

### Cambiado
- `v1.0.2` cerrada y etiquetada; el VPS pasa a clonar `v1.1.0/release`; producción desplegada con la API `v1.0.2` y la web `v1.1.0`.

## [1.0.2] - 2026-12-21

### Añadido
- `SESSION_SHORT_TTL_DAYS` (1): duración de la sesión sin «Recuérdame»; `SESSION_TTL_DAYS` (30) queda para cuando se marca.

### Cambiado
- `v1.0.1` cerrada y etiquetada; el VPS pasa a clonar `v1.0.2/release`.

## [1.0.1] - 2026-12-19

### Cambiado
- `v1.0.0` cerrada y etiquetada; el VPS pasa a clonar `v1.0.1/release` y la web de producción sale del tag `v1.0.0`.

## [1.0.0] - 2026-12-19

### Cambiado
- El VPS pasa a clonar `v1.0.0/release` y la web se reconstruye desde el tag `v0.1.0` (producción) y `v1.0.0/snapshot` (staging).

## [0.1.0] - 2026-12-19

### Cambiado
- Dominio real `valeqr.es`: Caddy sirve `app.`, `api.`, `staging.` y `api.staging.valeqr.es` con TLS de Let's Encrypt; `APP_PUBLIC_URL`, `VAPID_SUBJECT` y `EMAIL_FROM` (`no-reply@valeqr.es`, dominio autenticado en Brevo con SPF, DKIM y DMARC) actualizados; plantillas `.env` con el dominio y la marca valeQR (T70, T71, D125; `docs/vps-bootstrap.md` §9, `docs/staging.md`).
- Sin bucket S3 ni pgBackRest: las copias quedan solo en el VPS, RPO real ≤ 24 h (T73 cerrada con alcance reducido, D124; `docs/backups.md`, `index.md`, `stack.md`, `vps-bootstrap.md`).
- Documentación de Sentry: `api` y `worker` ya lo integran (inactivo sin `SENTRY_DSN`); sin cambios de configuración (T118).
- Push con Web Push (VAPID) en lugar de FCM: `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` y `VAPID_SUBJECT` sustituyen a `FCM_SERVICE_ACCOUNT_JSON` y `FCM_DRY_RUN` en Compose y en las plantillas `.env` (la privada solo en `worker`; `api` recibe la pública); runbook de generación y rotación en `docs/secrets.md`. Requiere una imagen de la API con T123 (T123, RF-NTF-02).
- Decisión «solo web» (ADR-018): sin app nativa ni FCM/APNs. T92 (app links) aplazada; las variables `FCM_*` de Compose y de las plantillas `.env` son provisionales y T123 las sustituye por `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY` y `VAPID_SUBJECT` (anotado en `docs/secrets.md`, `staging.md` y `stack.md`; sin cambios de configuración todavía).

### Corregido
- `vps-bootstrap.md`: el alta del primer administrador de producción se ejecuta con el servicio `migrate` y no con `docker exec` en `api` (fallaba con «permission denied for table users»).

### Añadido
- Lista de pendientes del VPS en `docs/vps-bootstrap.md` §9.
- SMTP de Brevo (puerto 2525, STARTTLS) en producción y staging y remitente provisional verificado (`docs/vps-bootstrap.md` §8, `docs/secrets.md`).
- Primer despliegue real en el VPS sin dominio (T70, T71, T73, T74 parciales): clon, secretos con sops+age, imagen cargada con `docker load`, PostgreSQL+migraciones+API+worker+Caddy en producción y staging, web, cron de `host-check` y `backup` (`docs/vps-bootstrap.md` §8, D123).
- Estado real del VPS de producción y nota sobre el bloqueo de SMTP saliente en `docs/vps-bootstrap.md` §7.
- CSP de la web abierta solo al host de ingesta de Sentry UE mediante `SENTRY_CONNECT_SRC` (Caddy `edge`; vacía = `connect-src 'self'` como hasta ahora), para los errores de la web (T119, RNF-OBS-01, D121).
- Variables `FCM_SERVICE_ACCOUNT_JSON` y `FCM_DRY_RUN` en el `worker` de Compose y en las plantillas `.env` de producción y staging (push FCM; vacía = push inactivo) (T79, RF-NTF-02).
- Caddy: `/v1/events` (SSE de la API) con `flush_interval -1` en el dominio de la web y en el de la API, para que el flujo de eventos no se bufferice (T77, RF-RDM-06).

### Corregido
- `deploy.sh`: la comprobación final admite un dominio con `http://` (pruebas por IP sin TLS) en lugar de componer `https://http://…`.

### Eliminado
- CI de GitHub Actions eliminada hasta que el proyecto esté más avanzado (`.github/workflows/ci.yml`).

### Corregido
- Compose pasa a `api` `TERMS_VERSION`, `PRIVACY_VERSION`, `TERMS_URL`, `PRIVACY_URL`, `SESSION_TTL_DAYS`, `PLATFORM_MFA_MAX_AGE_MIN` y los límites `RATE_LIMIT_MAX`, `AUTH_RATE_LIMIT_MAX`, `REDEMPTION_RATE_LIMIT_MAX` y `REDEMPTION_USER_RATE_LIMIT_MAX`, con los valores por defecto de la API; antes no se podía publicar una versión nueva de los términos sin editar el Compose. Añadidas a los `*.env.example` de producción y staging (T109, RF-AUTH-10).
- `web-deploy.sh` elegía las versiones a conservar por la fecha del directorio (la del build): redesplegar un paquete antiguo borraba la versión recién activada y dejaba la web rota (T71).
- Runbooks: el VPS debe clonar `v‹ver›/release`; `main` aún no tiene la infraestructura de staging (T70).
- La web no podía llamar a la API (D68): Caddy sirve `/v1` en el dominio de la web (mismo origen, sin CORS y con la cookie CSRF legible); la CSP queda en `connect-src 'self'` (T70).
- `web-deploy.sh` creaba el enlace `current` con ruta absoluta del host, roto dentro del contenedor de Caddy (la web habría dado 404) (T70).
- `index.html` servido en rutas internas de la SPA ya se revalida (`Cache-Control: no-cache`) (T70).
- `docker-compose.yml` pasa `MFA_ENCRYPTION_KEY` a `api` y `worker`: sin ella no arrancaban en producción. Exige además `APP_PUBLIC_URL` y `EMAIL_FROM`, que vacías también impedían arrancar (T56).
- Ejemplos de entorno: las contraseñas de BD se generan en hexadecimal (un `/` de base64 rompe `DATABASE_URL`) y `EMAIL_FROM` va entre comillas (sin ellas, `backup.sh` fallaba al cargar `compose/.env`) (T56).
- `docs/secrets.md`: comandos de sops corregidos para cifrar y descifrar `secrets/prod.env.enc` (T56).
- `docs/stack.md` ya no dice que CORS esté pendiente (lo implementa la API con `CORS_ORIGINS`); `docs/deploy.md` ya no cita `ci.yml` ni una validación de CI en `snapshot`.

### Añadido
- Monitorización y gestión de errores (T74): Uptime Kuma en una máquina aparte (`compose/monitoring/`, solo los latidos son públicos), `scripts/host-check.sh` (disco, contenedores y worker), latidos de copias, variables `SENTRY_DSN` para `api`, `worker` y `app` (aún sin integrar en el código) y runbook `docs/monitoring.md`. Ensayado en local; sin activar.
- Archivado WAL y PITR con pgBackRest a un S3 cifrado, desactivado por defecto: imagen de PostgreSQL propia, relés para que la BD siga sin salida a internet, `scripts/pgbackrest.sh`, `restore-test.sh --pitr` y runbook en `docs/backups.md`. Ensayado en local contra un S3 simulado; sin activar (T73, RNF-DUR-01..03).
- Despliegue de la web con `scripts/web-release.sh` y el workflow manual `deploy-web.yml`: construye `valeQR-app` desde `v‹ver›/snapshot` (staging) o un tag `v‹ver›` (producción, con aprobación) y lo envía al VPS. Sin disparo automático mientras no haya CI; sin probar en un VPS (T71).
- Entorno staging preparado (sin desplegar): stack separado en el mismo VPS (`compose/staging/`), `deploy.sh`, `rollback.sh` y `web-deploy.sh` con entorno `staging`, workflow manual `deploy-staging.yml` y runbook `docs/staging.md` (T70).
- Gestión y rotación de claves de firma de QR: `QR_SIGNING_KEYS` en Compose y ejemplos de entorno, y runbook de rotación en `docs/secrets.md` (T56).
- Infraestructura inicial: Compose (dev y producción), Caddy, scripts de despliegue/rollback, backups cifrados con age y runbooks.
- Variables de entorno de ejemplo para desarrollo, staging y producción.
- `CHANGELOG.md` del repositorio (T04).
- Servicio worker y Mailpit para desarrollo (T12).

### Cambiado
- Caddy pasa a un proyecto Compose propio (`compose/edge/`, `scripts/edge.sh`), común a producción y staging; los dominios y `WEB_ROOT` van en `compose/edge/.env`. `deploy.sh` recarga su configuración y comprueba `/v1` a través de él. Compose pasa `CORS_ORIGINS` (opcional) a la API (T70).
- `docs/stack.md`: las tareas periódicas (caducidad de tickets) las programa pg-boss en el worker; no se necesita cron en el host (T49).
- Documentación (`docs/deploy.md`, `docs/stack.md`, `AGENTS.md`, agente devops) sin referencias a una CI inexistente: las validaciones se hacen en local y se documenta que ningún workflow publica ya la imagen de la API (se construye y sube a mano antes de desplegar).
- Secreto `CONTRACT_DEPLOY_KEY` documentado como innecesario y plantillas/agentes sin referencias a `valeQR-contract` (retirado, ADR-017 de `valeQR-docs`).
- `deploy.sh` descarga y reinicia también el worker y lo comprueba tras el despliegue; variables `SMTP_URL`, `EMAIL_FROM` y `APP_PUBLIC_URL` en los `*.env.example` (T12).
- CI por ramas de versión: validación en `pull_request` y `push` a `v*/snapshot`, `v*/release` y `main` (T04).
- `AGENTS.md` documenta el flujo de ramas por versión y el changelog obligatorio; `docs/deploy.md` documenta que producción se despliega desde tags de `release` y `snapshot` irá a staging (T04).
