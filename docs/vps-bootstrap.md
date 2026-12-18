# Preparación del VPS (runbook)

- **Repo**: valeQR-infra · **Requisitos**: RNF-SEC-01 · **Estado**: guía sin ejecutar; revisar cada paso antes de aplicarlo.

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
git clone -b v0.1.0/release git@github.com:gonzalodiazcanavate/valeQR-infra.git /opt/valeQR-infra
mkdir -p /srv/autoqr/web/releases /srv/autoqr/backups /srv/autoqr-staging/web/releases
```
Es un único checkout para producción y staging (staging usa la infraestructura de `release`); los despliegues hacen `git pull` de esa rama. Al cerrar versión, cambiar de rama a la nueva `v‹ver›/release`.

Descifrar `compose/.env` (ver `secrets.md`) y `docker login ghcr.io` con un token `read:packages`.

## 4. Primer arranque
Copiar `compose/edge/env.example` a `compose/edge/.env` (dominios) y `compose/prod.env.example` a `compose/.env`. `scripts/deploy.sh <tag>`; después la web con `scripts/web-release.sh` desde la máquina del operador ([deploy.md](deploy.md#web)). Comprobar `https://api.<dominio>/readyz` y `https://app.<dominio>/v1/app-config`. Staging: [staging.md](staging.md).

## 5. Tareas periódicas
Cron de `scripts/host-check.sh` (cada 5 min; [monitoring.md](monitoring.md)), de `scripts/backup.sh` y de `scripts/pgbackrest.sh` (activación del WAL continuo: `backups.md`), prueba de restauración trimestral, `docker image prune` mensual, revisión de actualizaciones del sistema.

## 6. DNS
A/AAAA de `app`, `api`, `staging`, `api.staging` (y `status`, opcional; `push` apunta a la máquina de monitorización), CAA, y SPF/DKIM/DMARC del dominio de correo.

**AAAA**: publicarlo solo si las redes de Docker tienen IPv6 activado. Sin él, las conexiones IPv6 llegan a Caddy con la IP de la pasarela de Docker: todos esos clientes compartirían el límite de peticiones y la auditoría registraría esa IP.

## 7. Estado real del VPS de producción (2026-12-18)

VPS en Clouding.io (Barcelona), Ubuntu 24.04, 2 vCPU / 4 GB / 40 GB NVMe, IP `79.143.92.38`. Hecho: usuario `deploy` con sudo y clave SSH (RSA, porque Clouding no admite ed25519; privada en el equipo del operador), `PermitRootLogin no` y sin contraseñas (`/etc/ssh/sshd_config.d/10-valeqr.conf`), `ufw` (22, 80, 443/tcp, 443/udp), `fail2ban`, `unattended-upgrades`, Docker y directorios `/srv/autoqr*`. Además hay un firewall del proveedor (`valeqr-web`) con los mismos puertos. Pendiente: clonar el repo, secretos, dominio y DNS (§3, §4, §6), cron (§5).

**Correo saliente**: Clouding bloquea por defecto la salida a los puertos 25, 465 y 587 (comprobado desde el VPS). Está abierta la 2525 (Brevo) y la 2587 (Resend). Usa un SMTP transaccional con puerto alternativo (`SMTP_PORT=2525`, o `2587` con Resend), o pide al soporte de Clouding que desbloquee el 587.
