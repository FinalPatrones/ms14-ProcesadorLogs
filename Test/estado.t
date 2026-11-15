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
  $estado->registrar({ejecucion_id => "e$i", alarmas => [map { {evento_id => "$i-$_"} } 1 .. 4]});
}
my $leido = $estado->leer;
is scalar @{$leido->{historial}},        30,    'conserva las últimas 30 ejecuciones';
is $leido->{historial}[0]{ejecucion_id}, 'e35', 'la más reciente primero';
is scalar @{$leido->{alarmas}},          100,   'conserva las últimas 100 alarmas';

# Un archivo dañado no rompe la lectura.
Mojo::File->new("$dir/danado.json")->spew('{no es json');
is_deeply(
  ProcesadorLogs::Estado->new(archivo => "$dir/danado.json")->leer,
  {historial => [], alarmas => [], salida => {pendientes => [], publicadas => []}},
  'archivo dañado -> estado vacío'
);

# La misma alarma detectada en dos pasadas queda una sola vez (la más reciente).
my $dedup = ProcesadorLogs::Estado->new(archivo => "$dir/dedup.json");
$dedup->registrar({ejecucion_id => 'a', alarmas => [{evento_id => 'x', detectada_en => '1'}]});
$dedup->registrar({ejecucion_id => 'b', alarmas => [{evento_id => 'x', detectada_en => '2'}, {tipo => 'T'}]});
is_deeply [map { $_->{detectada_en} // $_->{tipo} } @{$dedup->leer->{alarmas}}], [2, 'T'], 'una alarma por evento_id';

# Ejecución programada: queda su hora.
$dedup->registrar({ejecucion_id => 'c', origen => 'programada', finalizada_en => '2026-11-15T01:00:00Z'});
is $dedup->leer->{programada}, '2026-11-15T01:00:00Z', 'hora de la última ejecución programada';

# Salida (outbox): encolar sin duplicar, confirmar y no volver a encolar lo publicado.
my $salida = ProcesadorLogs::Estado->new(archivo => "$dir/salida.json");
is $salida->encolar([{eventId => 'e1'}, {eventId => 'e2'}, {eventId => 'e1'}]), 2, 'encola dos, ignora el repetido';
is $salida->encolar([{eventId => 'e2'}, {eventId => 'e3'}]), 1, 'lo pendiente no se vuelve a encolar';
is_deeply [map { $_->{eventId} } @{$salida->pendientes}], [qw(e1 e2 e3)], 'pendientes en orden';
is $salida->confirmar(['e1', 'e3']), 1, 'quedan pendientes los no confirmados';
is_deeply [map { $_->{eventId} } @{$salida->pendientes}], ['e2'], 'solo e2 pendiente';
ok $salida->publicadas->{e1}, 'e1 publicada';
is $salida->encolar([{eventId => 'e1'}]), 0, 'lo publicado no se vuelve a encolar';
$salida->confirmar([map { "p$_" } 1 .. 2005]);
is scalar keys %{$salida->publicadas}, 2000, 'conserva los últimos 2000 eventId publicados';

done_testing();
