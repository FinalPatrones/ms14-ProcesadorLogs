# Indexación en db06 y AlarmaTecnica (S6-10b, AUD-207) — 15 nov 2026

## Contexto

AUD-207 pedía completar la tubería: leer de Loki, enriquecer, clasificar, detectar patrones técnicos, indexar en `logs-*` (db06) y publicar `AlarmaTecnica` hacia ms08. Criterio de terminado: un día de logs queda indexado y una ráfaga de errores produce una `AlarmaTecnica` que llega a ms08.

## Decisiones

1. **Fuente: db15, con Loki como opción.** El stack de observabilidad (inf03 Alloy, db07 Loki) está apagado en la VPS desde el 12-nov (apunte global `2026-11-12-observabilidad-apagada.md`).
   - La fuente por defecto lee db15 línea a línea (`Fuente::Db15`).
   - `Fuente::Loki` (con `MS14_FUENTE=loki`) consulta `query_range` paginado con la etiqueta `servicio`.
   - Los filtros no cambian: solo cambia la entrada (tubería y filtro).
2. **Filtros nuevos:**
   - *Enriquecer* agrega componente del catálogo, proceso, tipo, dominio, día, datos HTTP y origen (archivo y línea).
   - *Clasificar* asigna una categoría técnica (`CONEXION`, `BASE_DATOS`, `HTTP_5XX`, `SONDEO`…).
   - Las continuaciones (stack traces) se pegan al mensaje del registro anterior y se vuelve a clasificar.
3. **Indexación sin duplicar.**
   - `_bulk` con `create` y `_id` = sha1(servicio | archivo | línea) sobre `logs-AAAA.MM.DD`.
   - Reprocesar responde 409, que se cuenta como repetido.
   - El usuario `ms14` de db06 solo necesita `create_doc` (append-only, como ms09).
   - La plantilla usa `logs-20*` con prioridad 500 para no chocar con la `logs-*-*` que trae Elasticsearch.
4. **Por lotes.** La tubería entrega documentos al sumidero de a 500 y lee con un iterador.
   - Un día de 70 000 líneas de db03 se procesa e indexa en ~30 s con un pico de 55 MB.
   - El límite de 96 MB de inf04 alcanza.
5. **Ráfagas.** `RAFAGA_ERRORES`: al menos 10 líneas ERROR/FATAL de un servicio en 300 s (configurable), sin solaparse; es crítica si hay un FATAL.
   - Se publican `RAFAGA_ERRORES` y `ERRORES_ALTOS`.
   - `LINEAS_ILEGIBLES` queda solo en el panel: es un problema de formato.
6. **Sin avisos repetidos.** Cada alarma tiene un `eventId` determinista (tipo, servicio, día y comienzo de la ráfaga). El día en curso se reprocesa cada 15 min y la misma alarma no se vuelve a encolar ni a avisar.
7. **Outbox en archivo.** ms14 no tiene base de datos; la regla del proyecto es outbox en todo publicador. Funciona así:
   - el evento se guarda en la salida del estado antes de publicarse;
   - solo sale de ahí con el `basic.ack` (publisher confirms, `Net::AMQP::RabbitMQ` 2.40014);
   - si inf02 cae, lo pendiente se publica en la siguiente ejecución;
   - para que no se pierda al recrear el contenedor, el estado va en un volumen nuevo: **db22 · `ms14_estado`** (`/var/lib/ms14`), en inf04.
8. **Ejecución automática.** Cada worker del prefork hereda un temporizador de 60 s. Antes de correr revisa dos cosas:
   - un `flock` sin espera deja pasar a un solo worker;
   - la hora de la última ejecución programada evita correr más seguido que `MS14_CADA_SEGUNDOS` (900 en producción).

   Antes de la 01:00 UTC también procesa el día anterior para cerrarlo. Tanto esta ejecución como la del panel corren en `Mojo::IOLoop->subprocess`, para no bloquear al worker (el prefork lo reinicia si deja de latir).

## Verificación

- `make calidad` en `perl:5.42-slim`:
  - `perl -c`, Perl::Critic y perltidy sin hallazgos;
  - **505 pruebas**, con un db06 simulado, Loki simulado y un RabbitMQ falso;
  - cobertura del 92,7 %;
  - hadolint sin hallazgos.
- **Integración con servicios reales** en Docker: Elasticsearch 9.5.5 y RabbitMQ 4, con la topología de inf05 (exchange topic `acciones.eventos` y cola `ms08.eventos` con `#`), y ms14 en su imagen de producción (prefork):
  - primera ejecución del 05-nov: 44 documentos en `logs-2026.11.05` y 2 `AlarmaTecnica` en `ms08.eventos` (ráfaga de ms09 con 12 errores en 11 s, y errores altos);
  - reproceso: 0 documentos nuevos y 0 publicaciones;
  - el evento tiene el sobre que valida ms08 (`eventId` UUID, `tipo`, `ocurridoEn`) y los campos de su plantilla `alarmaTecnica`;
  - Postman (`make integracion`): 10 peticiones, 23 aserciones, 0 fallas;
  - programador con `MS14_CADA_SEGUNDOS=60` en prefork de 4 workers: una ejecución por minuto.

## Pendiente

- inf05: usuario `ms14` en db06 (`logs-*`). inf04: volumen db22 y `MS14_ESTADO`.
- Retención de `logs-*` (ILM o borrado por fecha).
- En la VPS: ver que una ráfaga real llegue por correo o Telegram a `ALARMAS_TECNICAS_DESTINOS` vía ms08.
