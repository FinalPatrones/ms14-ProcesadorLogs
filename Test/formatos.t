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
);
for my $formato (sort keys %casos) {
  my ($servicio, $linea, $hora, $nivel) = @{$casos{$formato}};
  my $r
    = $tuberia->procesar_registro({servicio => $servicio, archivo => "$servicio.log", linea_nro => 1, linea => $linea});
  ok $r, "$formato: se normaliza";
  is $r->{formato},       $formato,  "$formato: formato detectado";
  is $r->{doc}{hora},     $hora,     "$formato: hora";
  is $r->{doc}{nivel},    $nivel,    "$formato: nivel";
  is $r->{doc}{servicio}, $servicio, "$formato: servicio del archivo";
}

# Lo que sigue sin formato conocido se descarta (y el panel lo muestra como ilegible).
for my $linea (
  '[GIN] 2026/11/14 - 00:02:03 | 101 |   13m50s |  181.61.247.131 | GET      "/ws"',
  '{"sin":"hora ni nivel"}',
  '{json roto'
  )
{
  ok !defined $tuberia->procesar_registro({servicio => 'x', archivo => 'x', linea_nro => 1, linea => $linea}),
    "descarta: $linea";
}

done_testing();
