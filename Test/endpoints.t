use Mojo::Base -strict;
use Test::More;
use Test::Mojo;

use Mojo::File qw(curfile);

# Apunta la tubería a los logs de ejemplo del repo (db15 simulado).
$ENV{ACCIONES_UD_LOGS} = curfile->dirname->child('fixtures', 'logs')->to_string;

my $t = Test::Mojo->new('ProcesadorLogs');

# Salud (ya existente en el esqueleto).
$t->get_ok('/salud')->status_is(200)->json_is({servicio => 'ms14', estado => 'ok'});

# Ejecutar la tubería de un día con 3 servicios de ejemplo.
$t->post_ok('/admin/tuberia/ejecutar?fecha=2026-11-04')
  ->status_is(202)
  ->json_is('/fecha'  => '2026-11-04')
  ->json_is('/estado' => 'completada');

# Estado refleja la última ejecución: 11 líneas leídas, 9 normalizadas, 2 descartadas.
$t->get_ok('/admin/tuberia/estado')
  ->status_is(200)
  ->json_is('/fecha'                => '2026-11-04')
  ->json_is('/estado'               => 'completada')
  ->json_is('/documentos_indexados' => 9);

# Fecha inválida -> 400.
$t->post_ok('/admin/tuberia/ejecutar?fecha=04-11-2026')
  ->status_is(400)
  ->json_has('/codigo');

done_testing();
