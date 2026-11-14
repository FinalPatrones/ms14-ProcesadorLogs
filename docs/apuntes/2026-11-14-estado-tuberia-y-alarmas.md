# 2026-11-14 · Estado de la tubería y alarmas técnicas para el panel (S6-22, AUD-211)

## Qué se hizo

- **`GET /admin/tuberia/estado`:**
  - la última ejecución con el detalle por servicio y por nivel;
  - el historial (últimas 30);
  - las alarmas técnicas recientes (últimas 100) y los umbrales vigentes.
- **`POST /admin/tuberia/ejecutar`** responde también cuántas alarmas detectó.
- **Permiso:** solo `ADMINISTRADOR`; 401 sin sesión y 403 con otro rol. Antes no se revisaba el rol.
- **Alarmas** (`ProcesadorLogs::Alarmas`), con umbrales por variable de entorno:
  - `ERRORES_ALTOS`: muchas líneas ERROR/FATAL en un servicio;
  - `LINEAS_ILEGIBLES`: alto porcentaje de líneas que el parser no entiende, señal de un formato de log nuevo.
- **Parser:** reconoce los formatos reales de db15 (Spring Boot, `slog` en texto y JSON, gunicorn y `logging` de Python), tomados de muestras de la VPS del 14-nov.

## Correcciones encontradas

1. **Estado perdido con prefork.** ms14 corre con `prefork` (varios procesos) y guardaba la última ejecución en una variable. `GET /estado` respondía 404 si caía en un proceso distinto del que ejecutó. Ahora el estado está en un archivo JSON (`MS14_ESTADO`, por defecto `/tmp/ms14-estado.json`), escrito con `flock` y reemplazo atómico. Lo comprueba `Test/estado.t` con dos instancias de la aplicación.
2. **Pruebas rotas en cualquier clon.** El `.gitignore` excluye `*.log` y los archivos de ejemplo de `Test/fixtures/logs` nunca se subieron. Se recrearon con los conteos que exigían las pruebas (11 líneas: 9 válidas y 2 descartadas) y se agregó la excepción `!Test/fixtures/**/*.log`.
3. **Formatos.** Los formatos del esqueleto no reconocían las líneas reales: Spring escribe `[ms01-identidad-perfil]`, no `[ms01]`; `slog` empieza con `time=`; gunicorn usa `[fecha +0000] [pid] [NIVEL]`. Casi todo se habría descartado.

## Calidad (primer contacto, regla §9)

- `Makefile` con `make calidad`: `perl -c`, Perl::Critic (severidad 3, `.perlcriticrc`), perltidy `--assert-tidy` (`.perltidyrc`, estilo de Mojolicious) y pruebas con Devel::Cover (mínimo 80 %). `make integracion` corre Postman.
- `.github/workflows/calidad.yml` corre lo mismo en `perl:5.42-slim` en los PR hacia `main`.
- Excepciones de Perl::Critic, cada una justificada en `.perlcriticrc`:
  - prototipos: PPI confunde las firmas con prototipos;
  - `return undef`: es el contrato de los filtros y del `under`;
  - `/x` en regex cortas;
  - tope de largo en las regex de formatos.
- Se aplicó perltidy a todos los archivos existentes, así que el diff incluye cambios de formato.

## Verificación

- `make calidad`: sintaxis, Perl::Critic y perltidy sin hallazgos; **232 pruebas**; cobertura **90,3 %** (99,2 % de sentencias).
- Postman (`make integracion`) contra ms14 en Docker con los logs de ejemplo: **7 peticiones, 11 aserciones, 0 fallas**.

## Pendiente (AUD-207, Carlos)

- Leer de Loki, enriquecer y clasificar, indexar en db06 (`logs-*`) con el id determinista y publicar `AlarmaTecnica` hacia ms08. Las alarmas que se detectan aquí son la base para publicarlas.
- Formatos que todavía se descartan: Nest (ms08, con colores ANSI), GIN (ms13), Rails (ms11) y nginx (frontend).
