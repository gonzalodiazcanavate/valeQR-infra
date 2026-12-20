# Preparación del VPS (runbook)

- **Repo**: valeQR-infra · **Requisitos**: RNF-SEC-01 · **Estado**: ejecutada en el VPS de producción, con dominio y TLS (§7, §8 y §9); revisar cada paso antes de aplicarlo.

Proveedor: UE (preferible España), ~2 vCPU / 4 GB / 40+ GB (ver `valeQR-docs/docs/11`). Ubuntu LTS.

## 1. Acceso y usuarios
```bash
adduser deploy && usermod -aG sudo deploy
# copiar la clave pública SSH del operador a /home/deploy/.ssh/authorized_keys
# /etc/ssh/sshd_config: PermitRootLogin no, PasswordAuthentication no
systemctl reload ssh
```

## 2. Firewall y protección
```bash
ufw default deny incoming && ufw default allow outgoing
ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw allow 443/udp
ufw enable
apt install -y fail2ban unattended-upgrades
```
Restringe el 22 por IP si es posible. Ojo: Docker publica puertos saltándose `ufw`; por eso Compose solo publica 80/443 y PostgreSQL no tiene `ports`.

## 3. Docker y repo
```bash
curl -fsSL https://get.docker.com | sh && usermod -aG docker deploy
# -b: `main` solo recibe versiones cerradas y aún no tiene estos ficheros. Con deploy key de solo lectura.
git clone -b v1.1.0/release git@github.com:gonzalodiazcanavate/valeQR-infra.git /opt/valeQR-infra
mkdir -p /srv/autoqr/web/releases /srv/autoqr/backups /srv/autoqr-staging/web/releases
```
Es un único checkout para producción y staging (staging usa la infraestructura de `release`); los despliegues hacen `git pull` de esa rama. Al cerrar versión, cambiar de rama a la nueva `v‹ver›/release`.

Descifrar `compose/.env` (ver `secrets.md`) y `docker login ghcr.io` con un token `read:packages`.

## 4. Primer arranque
Copiar `compose/edge/env.example` a `compose/edge/.env` (dominios) y `compose/prod.env.example` a `compose/.env`. `scripts/deploy.sh <tag>`; después la web con `scripts/web-release.sh` desde la máquina del operador ([deploy.md](deploy.md#web)). Comprobar `https://api.<dominio>/readyz` y `https://app.<dominio>/v1/app-config`. Staging: [staging.md](staging.md).

## 5. Tareas periódicas
Cron de `scripts/host-check.sh` (cada 5 min; [monitoring.md](monitoring.md)), de `scripts/backup.sh` (sin pgBackRest, D124), prueba de restauración trimestral, `docker image prune` mensual, revisión de actualizaciones del sistema.

## 6. DNS
A/AAAA de `app`, `api`, `staging`, `api.staging` (y `status`, opcional; `push` apunta a la máquina de monitorización), CAA, y SPF/DKIM/DMARC del dominio de correo.

**AAAA**: publicarlo solo si las redes de Docker tienen IPv6 activado. Sin él, las conexiones IPv6 llegan a Caddy con la IP de la pasarela de Docker: todos esos clientes compartirían el límite de peticiones y la auditoría registraría esa IP.

## 7. Estado real del VPS de producción (2026-12-18)

VPS en Clouding.io (Barcelona), Ubuntu 24.04, 2 vCPU / 4 GB / 40 GB NVMe, IP `79.143.92.38`. Hecho: usuario `deploy` con sudo y clave SSH (RSA, porque Clouding no admite ed25519; privada en el equipo del operador), `PermitRootLogin no` y sin contraseñas (`/etc/ssh/sshd_config.d/10-valeqr.conf`), `ufw` (22, 80, 443/tcp, 443/udp), `fail2ban`, `unattended-upgrades`, Docker y directorios `/srv/autoqr*`. Además hay un firewall del proveedor (`valeqr-web`) con los mismos puertos. Dominio y DNS: hechos (§9). El resto (repo, secretos, despliegue, cron) está en §8.

**Correo saliente**: Clouding bloquea por defecto la salida a los puertos 25, 465 y 587 (comprobado desde el VPS). Está abierta la 2525 (Brevo) y la 2587 (Resend). Usa un SMTP transaccional con puerto alternativo (`SMTP_PORT=2525`, o `2587` con Resend), o pide al soporte de Clouding que desbloquee el 587.

## 8. Primer despliegue sin dominio (2026-12-18)

Hecho en el VPS `79.143.92.38` (sin dominio; SMTP de Brevo activo desde el final del día; sin bucket S3, descartado en D124):

- **Repo**: `/opt/valeQR-infra`, rama `v1.1.0/release` (desde el cierre de `v1.0.2`, 2026-12-21; antes `v1.0.2/release`, `v1.0.1/release`, `v1.0.0/release` y `v0.1.0/release`), con la deploy key de solo lectura ya configurada. Instalados `age` (apt) y `sops` v3.13.3 (binario oficial con su suma de comprobación).
- **Imagen de la API**: sin CI ni token de GHCR, se construye en la máquina del operador (`docker build` en `valeQR-api`, etiqueta `ghcr.io/gonzalodiazcanavate/valeqr-api:sha-<commit>`) y se carga con `docker save <imagen> | gzip | ssh deploy@<vps> 'gunzip | docker load'`; después `DEPLOY_SKIP_PULL=1 scripts/deploy.sh <tag> [prod|staging]`. Desplegada: `v1.0.1` (2026-12-19, prod y staging; imagen construida desde el tag y cargada igual; antes `sha-76df7c4`). Web de prod desde el tag `v1.0.1` y la de staging desde `v1.0.1/snapshot`; el repo del VPS está en `v1.0.2/release`. Desde el 2026-12-20 **staging** va por delante de producción: API `sha-2c0faea` y web de `v1.0.2/snapshot` («Recuérdame»); producción sigue en `v1.0.1`.
- **Secretos**: generados en el VPS (`openssl rand`, par VAPID con la imagen) en `compose/.env` y `compose/staging/.env` (600, no versionados), distintos por entorno. Cifrados con sops en `secrets/{prod,staging}.env.enc` y `.sops.yaml` (ambos en `.git/info/exclude` del VPS: no se versionan; la copia cifrada vive también en el equipo del operador). Clave age de sops: `~/.config/sops/age/keys.txt` en el VPS y copia en `~/.valeqr-secrets/` del operador. Clave age de **backups**: generada y retirada del VPS; solo el operador la tiene (`~/.valeqr-secrets/backup-age-key.txt`), en el VPS solo su pública (`BACKUP_AGE_RECIPIENT`).
- **Caddy sin dominio**: `compose/edge/.env` con `APP_DOMAIN=http://79.143.92.38` (el esquema `http://` desactiva TLS y sirve por el 80; ojo: la cookie de sesión es `Secure`, así que el login desde un navegador por HTTP **no** funciona hasta tener dominio con TLS) y staging en `staging.localhost` / `api.staging.localhost` (CA interna de Caddy; solo accesible desde el propio VPS con `curl -k --resolve staging.localhost:443:127.0.0.1`). `API_DOMAIN` sin definir: `/readyz` solo se comprueba dentro (`docker exec autoqr-api-1 node -e "fetch('http://127.0.0.1:3000/readyz')..."`).
- **Web**: build de `valeQR-app` rama `snapshot` (no hay tag `v0.1.0` aún) con `web-release.sh build staging …`, enviado a staging y a prod por SSH con `web-deploy.sh` (`web-release.sh send` hace `git pull` y no admite `-i`).
- **Tareas periódicas** (cron de `deploy`, logs en `/var/log/autoqr/` con logrotate): `host-check.sh prod` y `staging` cada 5 min, `backup.sh` a las 03:15, `docker image prune` el día 1.
- **SMTP**: Brevo (`smtp-relay.brevo.com`) por el puerto **2525** (Clouding bloquea 25/465/587) con `SMTP_URL=smtp://<usuario>:<clave>@smtp-relay.brevo.com:2525?requireTLS=true` (usuario y clave con codificación URL; STARTTLS obligatorio) en los `.env` de producción y staging, re-cifrados con sops. `EMAIL_FROM="valeQR <gonzalodiazca@gmail.com>"` (remitente verificado en Brevo, provisional: el DKIM/SPF de `valeqr.es` es posterior). Aplicado con `up -d api worker` (`restart` no relee el `.env`). Probado: envío real desde el worker de staging, respuesta `250 2.0.0 OK: queued`.
- **Sin activar**: monitorización (Kuma exige otra máquina y dominio `push.`), Sentry. pgBackRest queda descartado (D124): copias solo en el VPS (`backups.md`).
- Usuario de pruebas de staging (`smoke@valeqr.es`, administrador de plataforma; contraseña solo en el equipo del operador). **No** se ha ejecutado ningún seed en producción.

(Hecho en §9.) Cuando haya dominio: poner `APP_DOMAIN`/`API_DOMAIN`/`STAGING_*` reales en `compose/edge/.env`, `APP_PUBLIC_URL` y `EMAIL_FROM` en los `.env` (volver a cifrar), `scripts/edge.sh`, y comprobar `https://api.<dominio>/readyz`.

## 9. Dominio, TLS y correo (2026-12-18, hecho) y pendiente del VPS

**Hecho (2026-12-18, D125)**: DNS en Cloudflare activo; `compose/edge/.env` con `app.valeqr.es`, `api.valeqr.es`, `staging.valeqr.es` y `api.staging.valeqr.es` (Caddy recreado, no recargado); certificados de Let's Encrypt emitidos para los cuatro hosts (ECDSA, caducan el 2027-03-18; Caddy renueva solo), HTTP→HTTPS con 308, HTTP/2 y `alt-svc: h3` anunciado (UDP 443 abierto en `ufw` y en el firewall del proveedor); `APP_PUBLIC_URL` y `VAPID_SUBJECT=mailto:no-reply@valeqr.es` en los `.env` cifrados; `CORS_ORIGINS` vacío (la web usa `/v1` en su propio dominio). Brevo: dominio `valeqr.es` autenticado (brevo-code, DKIM `brevo1`/`brevo2` como CNAME, DMARC `p=none` con `rua` de Brevo y SPF `v=spf1 include:spf.brevo.com ~all`, todos en «DNS only») y remitente `no-reply@valeqr.es` dado de alta; `EMAIL_FROM="valeQR <no-reply@valeqr.es>"` en producción y staging, con envío real entregado (log de Brevo). Login real en `https://staging.valeqr.es` (cookie `Secure`) verificado con el administrador de pruebas.

**Primer administrador de producción** (no se ha sembrado nada en producción; hoy no hay ninguno): hay que ejecutarlo con el servicio `migrate` (rol propietario, `MIGRATION_DATABASE_URL`), **no** con `docker exec` en el contenedor `api`, que solo trae el rol restringido de la aplicación y falla con `permission denied for table users`. En el VPS, desde `/opt/valeQR-infra` (contraseña de 10+ caracteres, por entorno y sin dejarla en el historial; idempotente: repetirlo cambia la contraseña):
```bash
read -rs BOOTSTRAP_PASSWORD && export BOOTSTRAP_PASSWORD BOOTSTRAP_EMAIL='‹correo›' BOOTSTRAP_NAME='‹nombre›'
docker compose --project-directory compose --env-file compose/.env -f compose/docker-compose.yml --profile tools \
  run --rm -e BOOTSTRAP_EMAIL -e BOOTSTRAP_NAME -e BOOTSTRAP_PASSWORD migrate node dist/db/create-admin-cli.js
unset BOOTSTRAP_PASSWORD
```
Después, iniciar sesión en `https://app.valeqr.es` y dar de alta el MFA (obligatorio para `platform_admin`).

Pendiente, en orden recomendado. Los dominios son `app`, `api`, `staging` y `api.staging` de `valeqr.es`, con DNS en Cloudflare (plan Free, registros A en «DNS only» hacia `79.143.92.38`) y el registro en DonDominio con servidores personalizados `lee.ns.cloudflare.com` y `ollie.ns.cloudflare.com`.


1. ~~DNS, dominios en Caddy, Brevo y VAPID~~ (hechos, arriba). **VAPID_SUBJECT** apunta a `no-reply@valeqr.es`, que no tiene buzón: si se quiere un contacto real, cambiarlo por un buzón que exista.
5. **Restauración de copias sin probar**: ejecutar `AGE_IDENTITY=~/.valeqr-secrets/backup-age-key.txt scripts/restore-test.sh <copia>`. Requiere `age`.
6. **Avisos de monitorización**: `BACKUP_PING_URL` vacío (nadie se entera si el backup falla) y sin Uptime Kuma (exige otra máquina o un servicio externo como Healthchecks.io o UptimeRobot).
7. **Sentry** (opcional): cuenta en la UE, DPA, `VITE_SENTRY_DSN`, `SENTRY_DSN` y `SENTRY_CONNECT_SRC`.
8. **CI (T120/T121)**: workflows de GitHub Actions, token de GHCR con `write:packages` y secretos `DEPLOY_*`. Hoy el despliegue es manual (`docker save | ssh | docker load`, `DEPLOY_SKIP_PULL=1`).
9. **Tag `v0.1.0`** al cerrar versión, para reconstruir la web de producción desde él y no desde `snapshot`.
10. **DonDominio**: la renovación está en manual y vence el 2027-12-18; activar la automática.
11. **Copia externa (opcional)**: un `rsync` nocturno de `/srv/autoqr/backups` a otro sitio, porque las copias solo están en el VPS (D124).
