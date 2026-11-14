use Mojo::Base -strict;
use Test::More;

use ProcesadorLogs::Pipeline::Parsear;

# Prueba del filtro PARSEAR con líneas reales de ejemplo de 3 servicios.
my $p = ProcesadorLogs::Pipeline::Parsear->new;
is $p->id,     'parsear', 'id del filtro';
is $p->nombre, 'Parsear', 'nombre del filtro';

# --- ms04: formato kv (clave=valor) -------------------------------------------
{
  my $linea
    = '2026-11-04T09:15:30.123Z level=INFO svc=ms04 user=u1001 trace=abc123 evento=OrdenCreada msg="orden market AAPL x10"';
  my $r = $p->procesar({servicio => 'ms04', archivo => 'ms04-2026-11-04.log', linea_nro => 1, linea => $linea});
  ok $r, 'ms04 kv: la línea parsea';
  is $r->{formato},       'kv',                    'ms04: formato kv';
  is $r->{crudo}{level},  'INFO',                  'ms04: nivel';
  is $r->{crudo}{svc},    'ms04',                  'ms04: servicio';
  is $r->{crudo}{user},   'u1001',                 'ms04: usuario';
  is $r->{crudo}{trace},  'abc123',                'ms04: trace';
  is $r->{crudo}{evento}, 'OrdenCreada',           'ms04: evento';
  is $r->{crudo}{msg},    'orden market AAPL x10', 'ms04: msg entre comillas completo';
}

# --- ms01: formato java/logfmt ------------------------------------------------
{
  my $linea = '2026-11-04 09:15:30.120  INFO 1 --- [ms01] [trace=abc123] u1001 : UsuarioRegistrado perfil creado';
  my $r     = $p->procesar({servicio => 'ms01', archivo => 'ms01-2026-11-04.log', linea_nro => 1, linea => $linea});
  ok $r, 'ms01 java: la línea parsea';
  is $r->{formato},         'java',              'ms01: formato java';
  is $r->{crudo}{nivel},    'INFO',              'ms01: nivel';
  is $r->{crudo}{servicio}, 'ms01',              'ms01: servicio';
  is $r->{crudo}{trace},    'abc123',            'ms01: trace';
  is $r->{crudo}{usuario},  'u1001',             'ms01: usuario';
  is $r->{crudo}{evento},   'UsuarioRegistrado', 'ms01: evento';
}

# --- ms03: formato de acceso HTTP ---------------------------------------------
{
  my $linea = '2026-11-04T09:15:30Z INFO ms03 u1001 trace=abc123 GET /cotizaciones/AAPL 200 12ms';
  my $r     = $p->procesar({servicio => 'ms03', archivo => 'ms03-2026-11-04.log', linea_nro => 1, linea => $linea});
  ok $r, 'ms03 acceso: la línea parsea';
  is $r->{formato},         'acceso',             'ms03: formato acceso';
  is $r->{crudo}{nivel},    'INFO',               'ms03: nivel';
  is $r->{crudo}{servicio}, 'ms03',               'ms03: servicio';
  is $r->{crudo}{metodo},   'GET',                'ms03: método';
  is $r->{crudo}{ruta},     '/cotizaciones/AAPL', 'ms03: ruta';
  is $r->{crudo}{estado},   '200',                'ms03: estado HTTP';
  is $r->{crudo}{ms},       '12',                 'ms03: latencia ms';
}

# --- Casos raros --------------------------------------------------------------
{
  is $p->procesar({linea => ''}),                       undef, 'línea vacía se descarta';
  is $p->procesar({linea => '   '}),                    undef, 'línea en blanco se descarta';
  is $p->procesar({linea => 'basura no estructurada'}), undef, 'línea sin formato se descarta';
}

done_testing();
