use Mojo::Base -strict, -signatures;
use Test::More;

use FindBin;
use lib "$FindBin::Bin/lib";
use Db06Falso;
use ProcesadorLogs::Indexador;

my ($ua, $db06) = Db06Falso->nuevo;
my $url = $ua->server->url->to_string;

ok !ProcesadorLogs::Indexador->new(url => undef)->activo, 'sin URL queda inactivo';

my $ix = ProcesadorLogs::Indexador->new(url => $url, usuario => 'ms14', clave => 'x', ua => $ua);
ok $ix->activo, 'con URL está activo';
is_deeply $ix->indexar([]), {nuevos => 0, repetidos => 0, fallidos => 0}, 'lote vacío';

my @docs = map {
  {
    id       => "id$_",
    hora     => "2026-11-1${_}T00:00:00Z",
    fecha    => "2026-11-1$_",
    servicio => 'ms04',
    nivel    => 'INFO',
    mensaje  => "m$_"
  }
} 4 .. 5;
is_deeply $ix->indexar(\@docs), {nuevos => 2, repetidos => 0, fallidos => 0}, 'dos documentos nuevos';
my $doc = $db06->{docs}{'logs-2026.11.14/id4'};
ok $doc, 'índice diario logs-AAAA.MM.DD con el _id determinista';
is $doc->{'@timestamp'}, '2026-11-14T00:00:00Z', 'hora en @timestamp';
ok !exists $doc->{id},      'el id no va en el documento';
ok !exists $doc->{hora},    'la hora va solo en @timestamp';
ok !exists $doc->{usuario}, 'los campos vacíos no se indexan';

my $plantilla = $db06->{plantillas}{'acciones-ud-logs'};
is_deeply $plantilla->{index_patterns}, ['logs-20*'], 'plantilla para logs-AAAA.MM.DD';
is $plantilla->{priority},                                    500,       'prioridad sobre logs-*-* de Elasticsearch';
is $plantilla->{template}{mappings}{properties}{nivel}{type}, 'keyword', 'mapeo del esquema común';
is $db06->{auth},                                             'ms14:x',  'usuario ms14 de db06';

# Reprocesar: lo que ya existe responde 409 y se cuenta como repetido. Un rechazo se cuenta aparte.
push @docs, {id => 'malo', hora => '2026-11-15T00:00:00Z', fecha => '2026-11-15', mensaje => 'rechazar'};
is_deeply $ix->indexar(\@docs), {nuevos => 0, repetidos => 2, fallidos => 1}, 'sin duplicar y con el rechazo';
is scalar keys %{$db06->{docs}}, 2, 'db06 sigue con dos documentos';
is_deeply $ix->resumen,
  {
  activa    => \1,
  nuevos    => 2,
  repetidos => 2,
  fallidos  => 1,
  indices   => ['logs-2026.11.14', 'logs-2026.11.15'],
  error     => 'mapper_parsing_exception'
  },
  'resumen de la ejecución';

# db06 caído: die con el motivo.
$db06->{falla} = 1;
eval { $ix->indexar([$docs[0]]) };
like $@, qr/db06 respondió 503 a _bulk: db06 en mantenimiento/, 'error HTTP de _bulk';

my $app = Mojolicious->new;
$app->log->level('fatal');
$app->routes->put('/_index_template/:n' => sub ($c) { $c->render(status => 403, text => 'sin permiso') });
my $ua2 = Mojo::UserAgent->new;
$ua2->server->app($app);
eval { ProcesadorLogs::Indexador->new(url => $ua2->server->url->to_string, ua => $ua2)->indexar([$docs[0]]) };
like $@, qr/db06 rechazó la plantilla de logs-\*: 403 sin permiso/, 'error al crear la plantilla';

done_testing();
