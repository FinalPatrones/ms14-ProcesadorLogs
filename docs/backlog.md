# Backlog de ms14 · Procesador de logs

## Hecho

- [x] 11-nov · Esqueleto de la tubería: filtros parsear y normalizar sobre db15 (S5-14).
- [x] 14-nov · Estado compartido entre procesos, detalle por servicio y nivel, historial, alarmas técnicas con umbrales, permiso de administrador y formatos reales de db15 (S6-22, AUD-211).
- [x] 14-nov · Calidad: Makefile, Perl::Critic, perltidy, Devel::Cover y calidad.yml; archivos de ejemplo de las pruebas versionados.

## Pendiente

- [ ] Leer de Loki, filtros enriquecer y clasificar, indexar en db06 (`logs-*`) y publicar `AlarmaTecnica` hacia ms08 (S6-10b, AUD-207).
- [ ] Formatos de Nest (ms08), GIN (ms13), Rails (ms11) y nginx.
- [ ] `GET/PUT /admin/tuberia/filtros` (activar, desactivar u ordenar filtros).
- [ ] Ejecución diaria automática (hoy solo bajo demanda desde el panel).
- [ ] Actualizar `docs/endpoints/openapi.yaml` con la respuesta nueva de `/estado`.
