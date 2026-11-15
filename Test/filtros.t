use Mojo::Base -strict, -signatures;
use Test::More;

use ProcesadorLogs::Pipeline;
use ProcesadorLogs::Pipeline::Clasificar;
use ProcesadorLogs::Pipeline::Enriquecer;

# Filtros 3 y 4 (S6-10b): cada uno se prueba por separado.
my $enriquecer = ProcesadorLogs::Pipeline::Enriquecer->new;
is $enriquecer->id, 'enriquecer', 'id del filtro';
ok !defined $enriquecer->procesar({}), 'sin documento no hay nada que enriquecer';

my $r = $enriquecer->procesar(
  {
    servicio  => 'ms05-trabajador',
    archivo   => 'ms05-trabajador-2026-11-14.log',
    linea_nro => 7,
    crudo     => {estado => '503', metodo => 'GET', ruta => '/x'},
    doc       => {hora   => '2026-11-14T00:28:00Z', servicio => 'ms05-trabajador'},
  }
);
my $d = $r->{doc};
is $d->{componente},      'ms05',          'componente del catálogo';
is $d->{proceso},         'trabajador',    'proceso del contenedor';
is $d->{tipo_componente}, 'microservicio', 'tipo';
is $d->{dominio},         'Trading',       'dominio del diagrama';
is $d->{fecha},           '2026-11-14',    'día del índice';
is_deeply $d->{http}, {estado => 503, metodo => 'GET', ruta => '/x'}, 'datos HTTP';
is_deeply $d->{origen}, {archivo => 'ms05-trabajador-2026-11-14.log', linea => 7}, 'origen de la línea';

my %casos = (
  db01              => ['db01',     undef,        'almacenamiento',  'Infraestructura'],
  inf02             => ['inf02',    undef,        'infraestructura', 'Infraestructura'],
  frontend          => ['frontend', undef,        'aplicacion',      undef],
  ms13              => ['ms13',     undef,        'microservicio',   'Plataforma'],
  'ms09-consumidor' => ['ms09',     'consumidor', 'microservicio',   'Transparencia'],
);
for my $servicio (sort keys %casos) {
  my $doc = $enriquecer->procesar({servicio => $servicio, doc => {hora => '2026-11-14T00:00:00Z'}})->{doc};
  is_deeply [@$doc{qw(componente proceso tipo_componente dominio)}], $casos{$servicio}, "enriquece $servicio";
  ok !exists $doc->{http}, "$servicio: sin datos HTTP no agrega http";
}

my $clasificar = ProcesadorLogs::Pipeline::Clasificar->new;
is $clasificar->id, 'clasificar', 'id del filtro';
ok !defined $clasificar->procesar({}), 'sin documento no clasifica';
my %categorias = (
  SONDEO            => {http    => {estado => 404, ruta => '/wp-login.php'}},
  HTTP_5XX          => {http    => {estado => 502, ruta => '/api/ordenes'}},
  HTTP_4XX          => {http    => {estado => 401, ruta => '/ws'}},
  CONEXION          => {mensaje => 'dial tcp 172.18.0.7:5672: connect: connection refused'},
  BASE_DATOS        => {mensaje => 'PG::UndefinedTable: ERROR:  relation "eventos_outbox" does not exist'},
  AUTENTICACION     => {mensaje => 'Connection not authenticating'},
  PROVEEDOR_EXTERNO => {mensaje => 'Alpaca POST transfers (INCOMING) respondió 200'},
  RECURSOS          => {mensaje => 'WARNING Memory overcommit must be enabled!'},
  EXCEPCION         => {mensaje => "Error de la saga\n\tat co.edu.Saga.avanzar(Saga.java:42)"},
  ARRANQUE          => {mensaje => 'Started Ms01IdentidadPerfilApplication in 18.01 seconds'},
  GENERAL           => {mensaje => 'checkpoint complete: wrote 8 buffers'},
);
for my $esperada (sort keys %categorias) {
  is $clasificar->procesar({doc => $categorias{$esperada}})->{doc}{categoria}, $esperada, "categoría $esperada";
}
is_deeply [ProcesadorLogs::Pipeline::Clasificar::categorias()],
  [
  qw(SONDEO HTTP_5XX HTTP_4XX CONEXION BASE_DATOS AUTENTICACION PROVEEDOR_EXTERNO RECURSOS EXCEPCION ARRANQUE GENERAL)],
  'categorías en orden de evaluación';

# Continuaciones: el stack trace se pega al mensaje y vuelve a clasificar el registro.
my $tuberia = ProcesadorLogs::Pipeline->new;
my $res     = $tuberia->procesar_lineas(
  'ms04',
  'ms04.log',
  [
    '2026-11-14T00:45:15.758Z ERROR 1 --- [ms04-ordenes] [exec-1] c.e.u.Saga : La saga de la orden falló',
    'java.lang.IllegalStateException: sin cotización',
    "\tat co.edu.udistrital.Saga.avanzar(Saga.java:42)", '',
  ]
);
is $res->{ok},             1, 'un registro';
is $res->{continuaciones}, 3, 'tres continuaciones (incluida la línea en blanco)';
like $res->{docs}[0]{mensaje}, qr/falló\njava\.lang\.IllegalStateException.*\n\tat co\.edu/s,
  'el mensaje junta el stack trace';
is $res->{docs}[0]{categoria}, 'EXCEPCION', 'se reclasifica con las continuaciones';
ok !exists $res->{docs}[0]{_continuado}, 'la marca interna no sale en el documento';
is_deeply $res->{errores_en}, [[1794617115, 'ERROR']], 'hora del error para las ráfagas';

# El mensaje no crece sin fin.
my $largo = $tuberia->procesar_lineas('ms04', 'ms04.log',
  ['2026-11-14T00:45:15.758Z ERROR 1 --- [ms04-ordenes] [exec-1] c.e.u.Saga : x', map { 'y' x 1000 } 1 .. 20]);
is length $largo->{docs}[0]{mensaje}, 8000, 'mensaje con tope de 8000 caracteres';

# Lotes: el sumidero recibe los documentos por partes y la continuación se pega aunque el
# registro anterior ya esté por salir.
my @lotes;
my $lineas = [map { "2026-11-14 00:15:32,323 INFO modulo linea $_" } 1 .. 7];
splice @$lineas, 3, 0, '  detalle de la 3';
my $p    = ProcesadorLogs::Pipeline->new(lote => 2);
my $res2 = $p->procesar_lineas('ms05-consumidor', 'a.log', $lineas, sub ($docs) { push @lotes, [@$docs] });
ok !exists $res2->{docs}, 'con sumidero no se acumulan documentos';
is $res2->{ok}, 7, '7 registros';
is_deeply [map { scalar @$_ } @lotes], [2, 2, 2, 1], 'lotes de 2 (el último completa)';
like $lotes[1][0]{mensaje}, qr/linea 3\n  detalle de la 3/, 'la continuación quedó en su registro';
is_deeply $res2->{categorias}, {GENERAL => 7}, 'conteo por categoría';

# Aun con lotes de un documento, el último registro espera a sus continuaciones.
my $p1   = ProcesadorLogs::Pipeline->new(lote => 0);
my $res3 = $p1->procesar_lineas('x', 'x.log', ['2026-11-14 00:15:32,323 INFO m uno', 'sigue'], sub { });
is $res3->{continuaciones}, 1, 'la continuación se pega al último registro';

done_testing();
