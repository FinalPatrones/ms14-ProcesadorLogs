use Mojo::Base -strict;
use Test::More;

use ProcesadorLogs::Pipeline;

# Formatos reales de db15 (muestras del 14-nov en la VPS): cada uno debe normalizarse.
my $tuberia = ProcesadorLogs::Pipeline->new;
my %casos   = (
  spring => [
    'ms01',
    '2026-11-14T00:14:23.331Z  INFO 1 --- [ms01-identidad-perfil] [ntContainer#0-2] o.s.a.r.l.SimpleMessageListenerContainer : Waiting for workers to finish.',
    '2026-11-14T00:14:23.331Z',
    'INFO'
  ],
  slog => [
    'ms03',                     'time=2026-11-14T00:15:31.142Z level=WARN msg="proveedor Alpaca" autenticacion=oauth2',
    '2026-11-14T00:15:31.142Z', 'WARN'
  ],
  json => [
    'ms07',
    '{"time":"2026-11-14T00:15:37.397366216Z","level":"ERROR","msg":"db05 no responde","intento":3}',
    '2026-11-14T00:15:37.397366216Z', 'ERROR'
  ],
  gunicorn => ['ms09', '[2026-11-14 00:14:22 +0000] [1] [INFO] Handling signal: term', '2026-11-14T00:14:22Z', 'INFO'],
  python   => [
    'ms05-consumidor',      '2026-11-14 00:14:22,665 WARNING ejecucion.consumidor Reintento en 5s',
    '2026-11-14T00:14:22Z', 'WARN'
  ],

  # Muestras de db15 del 14-nov en la VM de Azure.
  logfmt => [
    'db07',
    'level=error ts=2026-11-14T00:15:56.505568467Z caller=manager.go:49 component=ingester msg="write operation failed"',
    '2026-11-14T00:15:56.505568467Z',
    'ERROR'
  ],
  mojo => [
    'ms14',                       '[2026-11-14 00:14:23.18019] [1] [warn] Stopping worker 10 immediately',
    '2026-11-14T00:14:23.18019Z', 'WARN'
  ],
  postgres => [
    'db01',                     '2026-11-14 01:33:38.402 UTC [69] LOG:  checkpoint complete: wrote 8 buffers (0.0%)',
    '2026-11-14T01:33:38.402Z', 'INFO'
  ],
  rabbitmq => [
    'inf02', "2026-11-14 00:15:52.615978+00:00 [warning] <0.10427.0> accepting AMQP connection 172.18.0.14:36830\e[0m",
    '2026-11-14T00:15:52.615978Z', 'WARN'
  ],
  redis => [
    'db04',                     '1:C 13 Nov 2026 14:13:18.788 # WARNING Memory overcommit must be enabled!',
    '2026-11-13T14:13:18.788Z', 'WARN'
  ],
  nginx => [
    'frontend',
    '172.19.0.1 - - [14/Nov/2026:12:56:44 +0000] "GET /wp-login.php HTTP/1.1" 404 153 "-" "Mozilla/5.0" "103.155.27.91"',
    '2026-11-14T12:56:44Z',
    'WARN'
  ],
  nginx_error => [
    'frontend',             '2026/11/14 12:00:00 [error] 29#29: *1 connect() failed (111: Connection refused)',
    '2026-11-14T12:00:00Z', 'ERROR'
  ],
  gin => [
    'ms13',                 '[GIN] 2026/11/14 - 17:03:23 | 401 |  58.23µs |   185.12.59.118 | GET      "/ws"',
    '2026-11-14T17:03:23Z', 'WARN'
  ],
  nest => [
    'ms08',
    "\e[33m[Nest] 1  - \e[39m11/14/2026, 5:07:20 PM \e[33m   WARN\e[39m \e[38;5;3m[BotTelegram] \e[39m\e[33mLectura fallida\e[39m",
    '2026-11-14T17:07:20Z',
    'WARN'
  ],
  nest_medianoche => [
    'ms08', '[Nest] 1  - 11/14/2026, 12:26:58 AM     LOG [ConsumidorEventos] SaldoActualizado: 1 avisos',
    '2026-11-14T00:26:58Z', 'INFO', 'nest'
  ],
  json_elasticsearch => [
    'db06',
    '{"@timestamp":"2026-11-14T01:30:00.015Z","log.level": "INFO","message":"starting SLM retention snapshot cleanup task"}',
    '2026-11-14T01:30:00.015Z',
    'INFO',
    'json'
  ],
  json_mongo => [
    'db03',
    '{"t":{"$date":"2026-11-14T12:14:38.059+00:00"},"s":"W",  "c":"NETWORK",  "id":51800, "msg":"client metadata"}',
    '2026-11-14T12:14:38.059Z', 'WARN', 'json'
  ],
);
for my $formato (sort keys %casos) {
  my ($servicio, $linea, $hora, $nivel, $esperado) = @{$casos{$formato}};
  $esperado //= $formato;
  my $r
    = $tuberia->procesar_registro({servicio => $servicio, archivo => "$servicio.log", linea_nro => 1, linea => $linea});
  ok $r, "$formato: se normaliza";
  is $r->{formato},       $esperado, "$formato: formato detectado";
  is $r->{doc}{hora},     $hora,     "$formato: hora";
  is $r->{doc}{nivel},    $nivel,    "$formato: nivel";
  is $r->{doc}{servicio}, $servicio, "$formato: servicio del archivo";
}

# Lo que sigue sin formato conocido se descarta (y el panel lo muestra como ilegible).
for my $linea ('[a1b2] Processing by WebhooksController#stripe as */*', '{"sin":"hora ni nivel"}', '{json roto') {
  ok !defined $tuberia->procesar_registro({servicio => 'x', archivo => 'x', linea_nro => 1, linea => $linea}),
    "descarta: $linea";
}

done_testing();
