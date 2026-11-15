use Mojo::Base -strict;
use Test::More;
use Test::Mojo;

use File::Temp  qw(tempdir);
use Mojo::File  qw(path);
use POSIX       qw(strftime);
use Time::Local qw(timegm_modern);
use Mojo::JSON  qw(true false);
use Mojo::Util  qw(encode);

use ProcesadorLogs::Controller::Respaldos;

my $dir = tempdir(CLEANUP => 1);
$ENV{ACCIONES_UD_LOGS} = $dir;
delete $ENV{RESPALDOS_ESTADO};

my $t     = Test::Mojo->new('ProcesadorLogs');
my %ADMIN = ('X-Usuario-Id' => 'admin-1', 'X-Usuario-Roles' => 'ADMINISTRADOR');

# Misma autorización de la tubería.
$t->get_ok('/admin/tuberia/respaldos')->status_is(401);
$t->get_ok('/admin/tuberia/respaldos' => {'X-Usuario-Id' => 'u', 'X-Usuario-Roles' => 'INVERSIONISTA'})->status_is(403);

# Sin archivo todavía.
$t->get_ok('/admin/tuberia/respaldos' => \%ADMIN)->status_is(200)->json_is('/disponible' => false);

# El script escribió el estado en <logs>/respaldos/estado.json.
my $archivo = path($dir, 'respaldos', 'estado.json');
$archivo->dirname->make_path;
my $hace_una_hora = strftime('%Y-%m-%dT%H:%M:%SZ', gmtime(time - 3600));
$archivo->spew(
  encode(
    'UTF-8',
    qq({"fecha":"2026-11-14","terminadoEn":"$hace_una_hora","resultado":"error","etapa":"azure","azure":"error",)
      . qq("cifrado":"si","tamano":"3.4M","detalle":"Falló en la etapa azure (código 22)."})
  )
);
$t->get_ok('/admin/tuberia/respaldos' => \%ADMIN)
  ->status_is(200)
  ->json_is('/disponible' => true)
  ->json_is('/resultado'  => 'error')
  ->json_is('/azure'      => 'error')
  ->json_is('/atrasado'   => false);
ok(abs($t->tx->res->json('/horasDesde') - 1) < 0.2, 'horas desde el último respaldo');

# Viejo: atrasado.
$archivo->spew('{"fecha":"2026-11-01","terminadoEn":"2026-11-01T08:15:00Z","resultado":"ok","azure":"si"}');
$t->get_ok('/admin/tuberia/respaldos' => \%ADMIN)->json_is('/resultado' => 'ok')->json_is('/atrasado' => true);

# Archivo dañado.
$archivo->spew('no es json');
$t->get_ok('/admin/tuberia/respaldos' => \%ADMIN)->status_is(200)->json_is('/disponible' => false);

# Ruta explícita por variable y fecha ilegible.
$ENV{RESPALDOS_ESTADO} = "$dir/otro.json";
is(ProcesadorLogs::Controller::Respaldos::archivo(),           "$dir/otro.json", 'RESPALDOS_ESTADO manda');
is(ProcesadorLogs::Controller::Respaldos::horas_desde('ayer'), undef,            'fecha ilegible');
is(ProcesadorLogs::Controller::Respaldos::horas_desde(undef),  undef,            'sin fecha');
is(ProcesadorLogs::Controller::Respaldos::horas_desde('2026-11-14T10:00:00Z', timegm_modern(0, 0, 13, 14, 10, 2026)),
  3, 'tres horas');

done_testing;
