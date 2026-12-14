# Despliegue y rollback

- **Repo**: valeQR-infra · **Requisitos**: RNF-DISP-02

## API (`scripts/deploy.sh <tag> [prod|staging]`)
Se ejecuta en el VPS, en la raíz del repo, con el `.env` del entorno presente (por defecto producción: `compose/.env`) y `compose/edge/.env` (dominios). Staging: [staging.md](staging.md).

1. Guarda el tag actual en `.deploy/previous_tag` (staging: `.deploy/staging/`) y escribe el nuevo `API_TAG`.
2. Crea las redes del proxy si faltan y hace `pull` de `api`, `worker` y `migrate`.
3. Arranca `postgres` y ejecuta **migraciones** (`migrate`, una sola vez).
4. `up -d api worker` (el worker siempre después de las migraciones).
5. `scripts/edge.sh`: actualiza y arranca Caddy o le hace recargar el Caddyfile.
6. Espera `healthy` de la API y el worker en `running` (hasta 60 s). Si falla: muestra logs y avisa para hacer rollback.
7. Comprueba `https://<dominio web>/v1/app-config` pasando por Caddy. Solo **avisa** si falla (DNS, certificado o proxy): un rollback no lo arreglaría.

**Rollback**: `scripts/rollback.sh [prod|staging]` (vuelve al tag de `.deploy/previous_tag`). Las migraciones no se revierten: deben ser expand/contract.

Tags: `sha-<commit>` o `vX.Y.Z` de `ghcr.io/gonzalodiazcanavate/valeqr-api`. **No usar `latest` en producción.** Ningún workflow construye ni publica la imagen hoy (ese paso existía solo en el antiguo `ci.yml` de `valeQR-api`, ya eliminado): hay que construirla y subirla a mano desde `valeQR-api` (`docker build`, `docker tag`, `docker push`; ver `valeQR-api/docs/dev-and-ci.md`) **antes** de lanzar el despliegue, que solo hace `pull`.

## Web (`scripts/web-deploy.sh <dist.tar.gz> [prod|staging]`)
Descomprime en `<carpeta web>/releases/<timestamp>` (`/srv/autoqr/web` o `/srv/autoqr-staging/web`; `WEB_ROOT` lo cambia), comprueba `index.html`, cambia el symlink relativo `current` de forma atómica y conserva las últimas 5 versiones. El build va **sin** `VITE_API_URL` (la web usa `/v1` en su propio dominio). Procedimiento manual por ahora:
```bash
tar -czf dist.tar.gz -C dist .          # en valeQR-app tras pnpm build
scp dist.tar.gz <vps>:/tmp/ && ssh <vps> 'cd /opt/valeQR-infra && scripts/web-deploy.sh /tmp/dist.tar.gz'
```

## Workflow de GitHub (`.github/workflows/deploy.yml`)
`workflow_dispatch` con el tag como entrada, sobre el *environment* `production`. **Configurar en GitHub**: reviewers obligatorios en ese environment y los secretos `DEPLOY_HOST`, `DEPLOY_USER`, `DEPLOY_SSH_KEY`, `DEPLOY_KNOWN_HOSTS`. Ejecuta por SSH `git pull` + `scripts/deploy.sh <tag>`.

## Ramas y entornos
- **Producción** se despliega desde **tags** (`sha-<commit>` o `vX.Y.Z`) de imágenes construidas a mano a partir de `v‹ver›/release`, lanzando manualmente el workflow de despliegue. Nunca desde ramas de tarea ni `snapshot`.
- **Staging** se despliega con imágenes `sha-<commit>` construidas desde `v‹ver›/snapshot` ([staging.md](staging.md)). Fusionar en `snapshot` no dispara nada (no hay CI).
- Este repo no tiene CI: sus workflows son `deploy.yml` y `deploy-staging.yml` (despliegues manuales). Las validaciones se ejecutan en local (ver `stack.md`).

## Pendiente
Despliegue automático de la web, smoke test externo tras el deploy, blue/green si el reinicio visible molesta.
