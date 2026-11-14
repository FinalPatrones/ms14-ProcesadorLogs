use Mojo::Base -strict;
use Test::More;
use Test::Mojo;

use File::Temp qw(tempdir);
use Mojo::File qw(curfile);
use ProcesadorLogs::Estado;

# El servidor corre en prefork (varios procesos): el estado no puede vivir en memoria.
# Dos instancias de la aplicación comparten el archivo, como dos procesos del prefork.
$ENV{ACCIONES_UD_LOGS} = curfile->dirname->child('fixtures', 'logs')->to_string;
my $dir = tempdir(CLEANUP => 1);
$ENV{MS14_ESTADO} = "$dir/estado.json";
my %ADMIN = ('X-Usuario-Id' => 'admin-1', 'X-Usuario-Roles' => 'INVERSIONISTA, ADMINISTRADOR');

my $proceso_a = Test::Mojo->new('ProcesadorLogs');
my $proceso_b = Test::Mojo->new('ProcesadorLogs');
$proceso_a->post_ok('/admin/tuberia/ejecutar?fecha=2026-11-04' => \%ADMIN)->status_is(202);
$proceso_b->get_ok('/admin/tuberia/estado' => \%ADMIN)->status_is(200)->json_is('/fecha' => '2026-11-04');

# El historial y las alarmas tienen tope.
my $estado = ProcesadorLogs::Estado->new(archivo => "$dir/topes.json");
for my $i (1 .. 35) {
  $estado->registrar({ejecucion_id => "e$i", alarmas => [map { {n => $_} } 1 .. 4]});
}
my $leido = $estado->leer;
is scalar @{$leido->{historial}},        30,    'conserva las últimas 30 ejecuciones';
is $leido->{historial}[0]{ejecucion_id}, 'e35', 'la más reciente primero';
is scalar @{$leido->{alarmas}},          100,   'conserva las últimas 100 alarmas';

# Un archivo dañado no rompe la lectura.
Mojo::File->new("$dir/danado.json")->spew('{no es json');
is_deeply(
  ProcesadorLogs::Estado->new(archivo => "$dir/danado.json")->leer,
  {historial => [], alarmas => []},
  'archivo dañado -> estado vacío'
);

done_testing();
