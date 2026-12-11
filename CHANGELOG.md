# Changelog

Todos los cambios relevantes de este repositorio. Formato: [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/); versionado semántico.

## [Unreleased]

### Añadido
- Infraestructura inicial: Compose (dev y producción), Caddy, scripts de despliegue/rollback, backups cifrados con age y runbooks.
- Variables de entorno de ejemplo para desarrollo, staging y producción.
- `CHANGELOG.md` del repositorio (T04).

### Cambiado
- CI por ramas de versión: validación en `pull_request` y `push` a `v*/snapshot`, `v*/release` y `main` (T04).
- `AGENTS.md` documenta el flujo de ramas por versión y el changelog obligatorio; `docs/deploy.md` documenta que producción se despliega desde tags de `release` y `snapshot` irá a staging (T04).
