use Mojo::Base -strict, -signatures;
use Test::More;

use File::Temp qw(tempdir);
use Mojo::File qw(path);
use Mojo::UserAgent;
use Mojolicious;
use ProcesadorLogs::Fuente::Db15;
use ProcesadorLogs::Fuente::Loki;
use ProcesadorLogs::Pipeline;

# db15: archivos por servicio, leídos línea a línea y decodificados en UTF-8.
my $raiz = tempdir(CLEANUP => 1);
path($raiz, 'ms05')->make_path->child('ms05-2026-11-14.log')->spew("liquidaci\xc3\xb3n uno\r\nbyte \xff suelto\n");
path($raiz, 'ms09')->make_path;                     # sin archivo del día
path($raiz, 'suelto.txt')->spew('no es carpeta');
my $db15 = ProcesadorLogs::Fuente::Db15->new(raiz => $raiz);
is $db15->nombre, 'db15', 'nombre de la fuente';
is_deeply $db15->servicios('2026-11-14'), ['ms05'], 'solo los servicios con archivo del día';
is $db15->archivo('ms05', '2026-11-14'), 'ms05-2026-11-14.log', 'archivo de origen';
my $sig = $db15->lineas('ms05', '2026-11-14');
is $sig->(), "liquidación uno",  'decodifica UTF-8 y quita \r\n';
is $sig->(), "byte \xff suelto", 'bytes inválidos quedan tal cual';
ok !defined $sig->(), 'fin del archivo';
ok !defined $sig->(), 'sigue en fin';
is_deeply(ProcesadorLogs::Fuente::Db15->new(raiz => "$raiz/no-existe")->servicios('2026-11-14'), [], 'sin raíz');
eval { $db15->lineas('ms09', '2026-11-14') };
like $@, qr/No se pudo abrir/, 'archivo inexistente';

# Loki (db07) simulado: etiqueta servicio y query_range paginado hacia adelante.
my @pedidos;
my $app = Mojolicious->new;
$app->log->level('fatal');
$app->routes->get('/loki/api/v1/label/servicio/values' => sub ($c) { $c->render(json => {data => ['ms13', 'ms03']}) });
$app->routes->get(
  '/loki/api/v1/query_range' => sub ($c) {
    push @pedidos, {map { $_ => $c->param($_) } qw(query start end limit direction)};
    my $start = $c->param('start');
    my @todas
      = map { [1794614400000000000 + $_ * 1000000000, "time=2026-11-14T00:00:0${_}Z level=INFO msg=\"n$_\""] } 0 .. 4;
    my @pagina = (grep { $_->[0] >= $start } @todas)[0 .. 1];
    @pagina = grep { defined } @pagina;
    $c->render(
      json => {
        data => {result => [{stream => {servicio => 'ms03'}, values => [map { ["$_->[0]", $_->[1]] } reverse @pagina]}]}
      }
    );
  }
);
my $ua = Mojo::UserAgent->new;
$ua->server->app($app);
my $loki = ProcesadorLogs::Fuente::Loki->new(url => $ua->server->url->to_string, ua => $ua, limite => 2);
is $loki->nombre, 'db07', 'nombre de la fuente';
is_deeply $loki->servicios('2026-11-14'), ['ms03', 'ms13'], 'servicios por la etiqueta';
is $loki->archivo('ms03', '2026-11-14'), 'loki:ms03-2026-11-14', 'origen';
my $it = $loki->lineas('ms03', '2026-11-14');
my @lineas;
while (defined(my $l = $it->())) { push @lineas, $l }
is scalar @lineas, 5, 'cinco líneas en tres páginas';
like $lineas[0], qr/msg="n0"/, 'en orden de la más vieja a la más nueva';
like $lineas[4], qr/msg="n4"/, 'la última';
is $pedidos[0]{query},     '{servicio="ms03"}',   'consulta por servicio';
is $pedidos[0]{start},     '1794614400000000000', 'inicio del día en ns';
is $pedidos[0]{end},       '1794700800000000000', 'fin del día en ns';
is $pedidos[0]{direction}, 'forward',             'hacia adelante';
is $pedidos[1]{start},     '1794614401000000001', 'la página siguiente empieza después de la última línea';

# La tubería usa Loki con MS14_FUENTE=loki y procesa sus líneas como las de db15.
{
  local $ENV{MS14_FUENTE} = 'loki';
  isa_ok(ProcesadorLogs::Pipeline->new->fuente, 'ProcesadorLogs::Fuente::Loki');
}
my $res = ProcesadorLogs::Pipeline->new(fuente => $loki)->procesar_dia('2026-11-14');
is $res->{fuente},              'db07', 'resultado dice la fuente';
is $res->{servicios}{ms03}{ok}, 5,      'ms03 normalizado desde Loki';

my $app_caida = Mojolicious->new;
$app_caida->log->level('fatal');
$app_caida->routes->any('/*todo' => sub ($c) { $c->render(status => 503, text => 'no') });
my $ua_caido = Mojo::UserAgent->new;
$ua_caido->server->app($app_caida);
my $caido = ProcesadorLogs::Fuente::Loki->new(url => $ua_caido->server->url->to_string, ua => $ua_caido);
eval { $caido->servicios('2026-11-14') };
like $@, qr/Loki respondió 503/, 'error de Loki';

done_testing();
