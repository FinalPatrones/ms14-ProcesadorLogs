# Formatos de la infraestructura y líneas de continuación — 14 nov 2026

## Contexto

En *Administración → Alarmas* casi todo salía como ilegible el 13-nov. Por ejemplo:

- db03: 69 257 líneas ilegibles;
- frontend: 705;
- inf02: 670;
- ms05-trabajador: 515;
- ms08: todas.

Se tomaron muestras de cada carpeta de db15 en la VM de Azure (solo lectura). Había dos causas.

1. **Formatos sin regla.** El parser conocía Spring, `slog`, gunicorn y `logging` de Python. Faltaban las bases y la infraestructura (PostgreSQL, MongoDB en JSON, Redis, Elasticsearch ECS, logfmt de Loki y Alloy, RabbitMQ), Nest (ms08, con colores ANSI), GIN (ms03 y ms13), nginx (frontend) y Mojolicious (el propio ms14).
2. **Líneas de continuación.** Los stack traces de Java y Python, el banner de Spring, el detalle de Hikari, la salida de `migrate` y las líneas en blanco no traen hora. Cada una contaba como ilegible.

## Decisión

- **Formatos nuevos en `Parsear`**, cada uno con su regex y un ajuste (`%AJUSTE`) que lleva la hora a ISO-8601 y el nivel a una palabra conocida:
  - letra de Mongo (`F/E/W/I/D`);
  - símbolo de Redis (`. - * #`);
  - `LOG`/`STATEMENT` de PostgreSQL → INFO;
  - `LOG`/`VERBOSE` de Nest;
  - código HTTP en nginx y GIN: 5xx → ERROR, 4xx → WARN.

  Los códigos ANSI se quitan antes de parsear. Las horas sin zona (Redis, GIN, Nest, Mojolicious) se toman en UTC, que es la zona de los contenedores.
- **Continuaciones** (`Pipeline::procesar_lineas`):
  - una línea que no casa con ningún formato, **no trae hora** y viene después de un registro del mismo archivo es continuación de ese registro;
  - se cuenta aparte (`continuaciones`) y no dispara `LINEAS_ILEGIBLES`;
  - si trae hora, o no hay registro previo, sigue siendo ilegible, para que la alarma siga detectando un formato nuevo.
- **API:** `GET /admin/tuberia/estado` agrega `continuaciones` en la ejecución, en el historial y por servicio. `errores` sigue siendo el número de ilegibles.

## Pendiente fuera de ms14

**ms11** (Rails y su publicador) escribe sin hora (`[request-id] Processing by …`, `* Listening on …`), así que esas líneas siguen ilegibles. Se arregla en ms11 con un formateador de `Logger` que incluya la hora.

## Verificación

- `make calidad` en `perl:5.42-slim`: `perl -c`, Perl::Critic, perltidy y **303 pruebas**, con cobertura del 90,2 %.
- `Test/formatos.t` tiene una muestra real de cada formato nuevo.
- Muestras de db15 pasadas por la tubería nueva: todos los servicios normalizan salvo ms11.
