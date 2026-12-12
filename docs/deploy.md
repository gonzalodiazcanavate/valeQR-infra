# Despliegue y rollback

- **Repo**: valeQR-infra · **Requisitos**: RNF-DISP-02

## API (`scripts/deploy.sh <tag>`)
Se ejecuta en el VPS, en la raíz del repo, con `compose/.env` presente.

1. Guarda el tag actual en `.deploy/previous_tag` y escribe el nuevo `API_TAG`.
2. `pull` de `api`, `worker`, `migrate` y `caddy`.
3. Arranca `postgres` y ejecuta **migraciones** (`migrate`, una sola vez).
4. `up -d api worker caddy` (el worker siempre después de las migraciones).
5. Espera `healthy` de la API y el worker en `running` (hasta 60 s). Si falla: muestra logs y avisa para hacer rollback.

**Rollback**: `scripts/rollback.sh` (vuelve al tag de `.deploy/previous_tag`). Las migraciones no se revierten: deben ser expand/contract.

Tags: `sha-<commit>` o `vX.Y.Z` de `ghcr.io/gonzalodiazcanavate/valeqr-api`. **No usar `latest` en producción.** Ningún workflow construye ni publica la imagen hoy (ese paso existía solo en el antiguo `ci.yml` de `valeQR-api`, ya eliminado): hay que construirla y subirla a mano desde `valeQR-api` (`docker build`, `docker tag`, `docker push`; ver `valeQR-api/docs/dev-and-ci.md`) **antes** de lanzar el despliegue, que solo hace `pull`.

## Web (`scripts/web-deploy.sh <dist.tar.gz>`)
Descomprime en `${WEB_ROOT}/releases/<timestamp>`, comprueba `index.html`, cambia el symlink `current` de forma atómica y conserva las últimas 5 versiones. Procedimiento manual por ahora:
```bash
tar -czf dist.tar.gz -C dist .          # en valeQR-app tras pnpm build
scp dist.tar.gz <vps>:/tmp/ && ssh <vps> 'cd /opt/valeQR-infra && scripts/web-deploy.sh /tmp/dist.tar.gz'
```

## Workflow de GitHub (`.github/workflows/deploy.yml`)
`workflow_dispatch` con el tag como entrada, sobre el *environment* `production`. **Configurar en GitHub**: reviewers obligatorios en ese environment y los secretos `DEPLOY_HOST`, `DEPLOY_USER`, `DEPLOY_SSH_KEY`, `DEPLOY_KNOWN_HOSTS`. Ejecuta por SSH `git pull` + `scripts/deploy.sh <tag>`.

## Ramas y entornos
- **Producción** se despliega desde **tags** (`sha-<commit>` o `vX.Y.Z`) de imágenes construidas a mano a partir de `v‹ver›/release`, lanzando manualmente el workflow de despliegue. Nunca desde ramas de tarea ni `snapshot`.
- **`v‹ver›/snapshot`** desplegará automáticamente a staging cuando exista (T70); hoy no dispara nada (no hay CI).
- Este repo no tiene CI: su único workflow es `.github/workflows/deploy.yml` (despliegue manual). Las validaciones se ejecutan en local (ver `stack.md`).

## Pendiente
Despliegue automático de la web, smoke test externo tras el deploy, blue/green si el reinicio visible molesta.
