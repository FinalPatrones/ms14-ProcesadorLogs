use Mojo::Base -strict, -signatures;
use Test::More;

use ProcesadorLogs::Pipeline::Parsear;
use ProcesadorLogs::Pipeline::Normalizar;

# Prueba del filtro NORMALIZAR: lleva el crudo al esquema común del catálogo
# (hora, servicio, nivel, usuario, traceId, evento) + id determinista.
my $parsear    = ProcesadorLogs::Pipeline::Parsear->new;
my $normalizar = ProcesadorLogs::Pipeline::Normalizar->new;

is $normalizar->id,     'normalizar', 'id del filtro';
is $normalizar->nombre, 'Normalizar', 'nombre del filtro';

# Helper: parsea y normaliza una línea de un servicio.
sub norm ($servicio, $archivo, $nro, $linea) {
  my $r = $parsear->procesar({servicio => $servicio, archivo => $archivo, linea_nro => $nro, linea => $linea});
  return undef unless $r;
  $r = $normalizar->procesar($r);
  return $r ? $r->{doc} : undef;
}

# --- ms04 (kv): nombres svc/user/trace/evento -> esquema común ----------------
{
  my $doc = norm('ms04', 'ms04-2026-11-04.log', 1,
    '2026-11-04T09:15:30.123Z level=INFO svc=ms04 user=u1001 trace=abc123 evento=OrdenCreada msg="x"');
  ok $doc, 'ms04 normaliza';
  is $doc->{hora},     '2026-11-04T09:15:30.123Z', 'ms04: hora ISO-8601 UTC';
  is $doc->{servicio}, 'ms04',                     'ms04: servicio';
  is $doc->{nivel},    'INFO',                     'ms04: nivel canónico';
  is $doc->{usuario},  'u1001',                    'ms04: usuario';
  is $doc->{traceId},  'abc123',                   'ms04: traceId canónico';
  is $doc->{evento},   'OrdenCreada',              'ms04: evento';
}

# --- ms01 (java): fecha con espacio -> T, nivel en mayúsculas ------------------
{
  my $doc = norm('ms01', 'ms01-2026-11-04.log', 1,
    '2026-11-04 09:15:30.120  INFO 1 --- [ms01] [trace=abc123] u1001 : UsuarioRegistrado perfil');
  ok $doc, 'ms01 normaliza';
  is $doc->{hora},     '2026-11-04T09:15:30.120Z', 'ms01: fecha con espacio pasa a T y UTC';
  is $doc->{servicio}, 'ms01',                     'ms01: servicio';
  is $doc->{nivel},    'INFO',                     'ms01: nivel';
  is $doc->{traceId},  'abc123',                   'ms01: traceId';
  is $doc->{evento},   'UsuarioRegistrado',        'ms01: evento';
}

# --- ms03 (acceso): sin usuario (guion) -> usuario undef ----------------------
{
  my $doc = norm('ms03', 'ms03-2026-11-04.log', 3,
    '2026-11-04T09:15:40Z ERROR ms03 - trace=abc150 GET /cotizaciones/XXXX 500 8ms');
  ok $doc, 'ms03 normaliza';
  is $doc->{nivel},    'ERROR', 'ms03: nivel ERROR';
  is $doc->{servicio}, 'ms03',  'ms03: servicio';
  is $doc->{traceId},  'abc150','ms03: traceId';
  is $doc->{usuario},  '-',     'ms03: usuario "-" se conserva como crudo del acceso';
}

# --- Idempotencia: mismo servicio/archivo/línea -> mismo id -------------------
{
  my $a = norm('ms04', 'ms04-2026-11-04.log', 7,
    '2026-11-04T09:15:30Z level=INFO svc=ms04 user=u1 trace=t1 evento=E');
  my $b = norm('ms04', 'ms04-2026-11-04.log', 7,
    '2026-11-04T09:15:30Z level=INFO svc=ms04 user=u1 trace=t1 evento=E');
  is $a->{id}, $b->{id}, 'id determinista: reprocesar la misma línea da el mismo id';

  my $c = norm('ms04', 'ms04-2026-11-04.log', 8,
    '2026-11-04T09:15:30Z level=INFO svc=ms04 user=u1 trace=t1 evento=E');
  isnt $a->{id}, $c->{id}, 'líneas distintas -> ids distintos';
}

# --- Casos raros --------------------------------------------------------------
{
  # Sin crudo (Parsear no corrió) -> se descarta.
  is $normalizar->procesar({}), undef, 'sin campos crudos se descarta';

  # Crudo sin hora reconocible -> se descarta.
  my $r = $normalizar->procesar({servicio => 'ms04', crudo => {level => 'INFO'}});
  is $r, undef, 'sin hora válida se descarta';
}

done_testing();
