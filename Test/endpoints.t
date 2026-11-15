use Mojo::Base -strict;
use Test::More;
use Test::Mojo;
use Mojo::JSON qw(false);

use File::Temp qw(tempdir);
use Mojo::File qw(curfile);

# Apunta la tubería a los logs de ejemplo del repo (db15 simulado) y el estado a un
# archivo temporal (en producción, /tmp/ms14-estado.json dentro del contenedor).
$ENV{ACCIONES_UD_LOGS} = curfile->dirname->child('fixtures', 'logs')->to_string;
$ENV{MS14_ESTADO}      = tempdir(CLEANUP => 1) . '/estado.json';
delete @ENV{qw(ELASTICSEARCH_URL RABBITMQ_URL_SOPORTE MS14_CADA_SEGUNDOS MS14_FUENTE)};

my $t     = Test::Mojo->new('ProcesadorLogs');
my %ADMIN = ('X-Usuario-Id' => 'admin-1', 'X-Usuario-Roles' => 'ADMINISTRADOR');

# Salud: pública.
$t->get_ok('/salud')->status_is(200)->json_is({servicio => 'ms14', estado => 'ok'});

# Permisos: sin sesión 401, otro rol 403 (inf01 pone las cabeceras tras validar el JWT).
$t->get_ok('/admin/tuberia/estado')->status_is(401)->json_is('/codigo' => 'no_autenticado');
$t->post_ok(
  '/admin/tuberia/ejecutar?fecha=2026-11-04' => {'X-Usuario-Id' => 'u-1', 'X-Usuario-Roles' => 'INVERSIONISTA'})
  ->status_is(403)
  ->json_is('/codigo' => 'sin_permiso');

# Antes de ejecutar no hay estado.
$t->get_ok('/admin/tuberia/estado' => \%ADMIN)->status_is(404)->json_is('/codigo' => 'sin_ejecucion');

# Ejecutar la tubería de un día con 3 servicios de ejemplo.
$t->post_ok('/admin/tuberia/ejecutar?fecha=2026-11-04' => \%ADMIN)
  ->status_is(202)
  ->json_is('/fecha'   => '2026-11-04')
  ->json_is('/estado'  => 'completada')
  ->json_is('/alarmas' => 0);

# Estado refleja la última ejecución: 12 líneas leídas, 9 normalizadas, 2 continuaciones, 1 ilegible.
$t->get_ok('/admin/tuberia/estado' => \%ADMIN)
  ->status_is(200)
  ->json_is('/fecha'                         => '2026-11-04')
  ->json_is('/estado'                        => 'completada')
  ->json_is('/lineas_procesadas'             => 12)
  ->json_is('/documentos_indexados'          => 9)
  ->json_is('/errores'                       => 1)
  ->json_is('/continuaciones'                => 2)
  ->json_is('/historial/0/continuaciones'    => 2)
  ->json_is('/solicitada_por'                => 'admin-1')
  ->json_is('/servicios/ms01/descartadas'    => 1)
  ->json_is('/servicios/ms01/continuaciones' => 2)
  ->json_is('/servicios/ms01/niveles/ERROR'  => 1)
  ->json_is('/niveles/WARN'                  => 2)
  ->json_is('/umbrales/errores'              => 10)
  ->json_is('/historial/0/fecha'             => '2026-11-04');

# Reprocesar otro día con formatos reales: aparecen las alarmas y el historial crece.
$t->post_ok('/admin/tuberia/ejecutar?fecha=2026-11-05' => \%ADMIN)->status_is(202)->json_is('/alarmas' => 3);
$t->get_ok('/admin/tuberia/estado' => \%ADMIN)
  ->status_is(200)
  ->json_is('/fecha'                          => '2026-11-05')
  ->json_is('/historial/1/fecha'              => '2026-11-04')
  ->json_is('/historial/0/alarmas'            => 3)
  ->json_is('/historial/0/origen'             => 'manual')
  ->json_is('/alarmas_recientes/0/tipo'       => 'RAFAGA_ERRORES')
  ->json_is('/alarmas_recientes/0/servicio'   => 'ms09')
  ->json_is('/alarmas_recientes/0/valor'      => 12)
  ->json_is('/alarmas_recientes/1/tipo'       => 'ERRORES_ALTOS')
  ->json_is('/alarmas_recientes/2/tipo'       => 'LINEAS_ILEGIBLES')
  ->json_is('/alarmas_recientes/2/servicio'   => 'ms11')
  ->json_is('/alarmas_recientes/2/publicable' => false)
  ->json_is('/salida/pendientes'              => 2)
  ->json_is('/indexacion/activa'              => false)
  ->json_is('/publicacion/activa'             => false)
  ->json_is('/programacion/cada_segundos'     => 0)
  ->json_is('/servicios/ms13/ok'              => 25);

# Fecha inválida -> 400.
for my $fecha ('04-11-2026', '2026-13-01', '') {
  $t->post_ok("/admin/tuberia/ejecutar?fecha=$fecha" => \%ADMIN)
    ->status_is(400)
    ->json_is('/codigo' => 'fecha_invalida');
}

# Un día sin archivos no falla: 0 líneas.
$t->post_ok('/admin/tuberia/ejecutar?fecha=2000-01-01' => \%ADMIN)->status_is(202);
$t->get_ok('/admin/tuberia/estado' => \%ADMIN)
  ->json_is('/lineas_procesadas' => 0)
  ->json_is('/historial/2/fecha' => '2026-11-04');

done_testing();
