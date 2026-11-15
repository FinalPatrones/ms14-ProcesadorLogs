# Backlog de ms14 · Procesador de logs

## Hecho

- [x] 15-nov · **AUD-207 (S6-10b):** filtros enriquecer y clasificar; indexación en db06 (`logs-AAAA.MM.DD`, `_bulk` con `create` e id determinista, sin duplicar); ráfagas de errores por ventana; `AlarmaTecnica` hacia inf02 `/soporte` con outbox en archivo y publisher confirms; ejecución en subproceso; programador cada 15 min con candado entre workers; fuente Loki opcional (`MS14_FUENTE=loki`). Rama `feat/ms14/tuberia/indexar-db06-y-alarmas`.
- [x] 14-nov · `GET /admin/tuberia/respaldos`: estado del último respaldo a Azure Blob que inf05 deja en db15 (UI-ADM-08). Rama `feat/ms14/administracion/estado-respaldos`. Apunte `2026-11-14-estado-respaldos.md`.
- [x] 11-nov · Esqueleto de la tubería: filtros parsear y normalizar sobre db15 (S5-14).
- [x] 14-nov · Estado compartido entre procesos, detalle por servicio y nivel, historial, alarmas técnicas con umbrales, permiso de administrador y formatos reales de db15 (S6-22, AUD-211).
- [x] 14-nov · Formatos de la infraestructura y de los servicios que faltaban (PostgreSQL, MongoDB, Redis, Elasticsearch, logfmt de Loki/Alloy, RabbitMQ, Nest, GIN, nginx, Mojolicious) y líneas de continuación contadas aparte de las ilegibles. Rama `feat/ms14/tuberia/formatos-infra-y-continuaciones`.
- [x] 14-nov · Calidad: Makefile, Perl::Critic, perltidy, Devel::Cover y calidad.yml; archivos de ejemplo de las pruebas versionados.

## Pendiente

- [ ] Desplegar con inf05 (usuario `ms14` de db06) e inf04 (volumen db22 y `MS14_ESTADO`); probar en la VPS una ráfaga real que llegue a ms08.
- [ ] Política de retención de `logs-*` en db06 (ILM o borrado por fecha) para no llenar db12.
- [ ] `secrets` de Mojolicious desde `SECRET_APP` (hoy fijo en `procesador_logs.yml`; ms14 no usa cookies firmadas).

- [x] 14-nov · ms11 escribe con hora (logfmt): FinalPatrones/ms11-Suscripciones#11.
- [ ] `GET/PUT /admin/tuberia/filtros` (activar, desactivar u ordenar filtros).
- [ ] Actualizar `docs/endpoints/openapi.yaml` con la respuesta nueva de `/estado`.
