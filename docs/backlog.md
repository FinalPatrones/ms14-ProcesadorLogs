# Backlog de ms14 · Procesador de logs

## Hecho

- [x] 14-nov · `GET /admin/tuberia/respaldos`: estado del último respaldo a Azure Blob que inf05 deja en db15 (UI-ADM-08). Rama `feat/ms14/administracion/estado-respaldos`. Apunte `2026-11-14-estado-respaldos.md`.
- [x] 11-nov · Esqueleto de la tubería: filtros parsear y normalizar sobre db15 (S5-14).
- [x] 14-nov · Estado compartido entre procesos, detalle por servicio y nivel, historial, alarmas técnicas con umbrales, permiso de administrador y formatos reales de db15 (S6-22, AUD-211).
- [x] 14-nov · Formatos de la infraestructura y de los servicios que faltaban (PostgreSQL, MongoDB, Redis, Elasticsearch, logfmt de Loki/Alloy, RabbitMQ, Nest, GIN, nginx, Mojolicious) y líneas de continuación contadas aparte de las ilegibles. Rama `feat/ms14/tuberia/formatos-infra-y-continuaciones`.
- [x] 14-nov · Calidad: Makefile, Perl::Critic, perltidy, Devel::Cover y calidad.yml; archivos de ejemplo de las pruebas versionados.

## Pendiente

- [ ] Leer de Loki, filtros enriquecer y clasificar, indexar en db06 (`logs-*`) y publicar `AlarmaTecnica` hacia ms08 (S6-10b, AUD-207).
- [ ] ms11 (Rails y su publicador) escribe sin hora: sus líneas siguen ilegibles. Se arregla en ms11 con `config.log_formatter = ::Logger::Formatter.new` (o `log_tags` con la hora) y `Logger` en el publicador; no en ms14.
- [ ] `GET/PUT /admin/tuberia/filtros` (activar, desactivar u ordenar filtros).
- [ ] Ejecución diaria automática (hoy solo bajo demanda desde el panel).
- [ ] Actualizar `docs/endpoints/openapi.yaml` con la respuesta nueva de `/estado`.
