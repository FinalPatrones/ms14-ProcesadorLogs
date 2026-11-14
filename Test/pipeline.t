use Mojo::Base -strict;
use Test::More;

use Mojo::File qw(curfile);
use ProcesadorLogs::Pipeline;

# Prueba de integración: procesa UN DÍA de logs de 3 servicios (ms01, ms03, ms04)
# y comprueba que produce registros normalizados. Es el criterio de terminado de
# la tarea S5-14: "Procesa un día de logs de 3 servicios y produce registros
# normalizados".
my $raiz    = curfile->dirname->child('fixtures', 'logs')->to_string;
my $tuberia = ProcesadorLogs::Pipeline->new(raiz_logs => $raiz);

# La tubería del esqueleto trae exactamente los dos primeros filtros.
is scalar(@{$tuberia->filtros}), 2,            'la tubería tiene 2 filtros (parsear, normalizar)';
is $tuberia->filtros->[0]->id,   'parsear',    'filtro 1 = parsear';
is $tuberia->filtros->[1]->id,   'normalizar', 'filtro 2 = normalizar';

my $res = $tuberia->procesar_dia('2026-11-04');

is $res->{fecha}, '2026-11-04', 'fecha del resultado';

# 3 servicios detectados en db15.
is scalar(keys %{$res->{servicios}}), 3, 'procesa 3 servicios';
ok $res->{servicios}{ms01}, 'ms01 procesado';
ok $res->{servicios}{ms03}, 'ms03 procesado';
ok $res->{servicios}{ms04}, 'ms04 procesado';

# ms01 tiene 3 líneas válidas + 1 basura (descartada) + 1 en blanco (descartada).
is $res->{servicios}{ms01}{ok},          3, 'ms01: 3 líneas normalizadas';
is $res->{servicios}{ms01}{descartadas}, 2, 'ms01: 2 líneas descartadas (basura + blanco)';

is $res->{servicios}{ms03}{ok}, 3, 'ms03: 3 líneas normalizadas';
is $res->{servicios}{ms04}{ok}, 3, 'ms04: 3 líneas normalizadas';

# Agregado: 9 registros normalizados de los 3 servicios.
is $res->{ok},              9, 'total: 9 registros normalizados';
is scalar(@{$res->{docs}}), 9, 'total: 9 documentos producidos';

# Todo documento cumple el esquema común del catálogo.
for my $doc (@{$res->{docs}}) {
  ok defined $doc->{hora},     'doc tiene hora';
  ok defined $doc->{servicio}, 'doc tiene servicio';
  ok defined $doc->{nivel},    'doc tiene nivel';
  ok defined $doc->{id},       'doc tiene id determinista';
  like $doc->{hora},     qr/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/, 'hora en ISO-8601';
  like $doc->{servicio}, qr/^ms\d{2}$/,                            'servicio ms##';
}

# Idempotencia de extremo a extremo: reprocesar el día produce los mismos ids.
my $res2 = $tuberia->procesar_dia('2026-11-04');
my @ids1 = sort map { $_->{id} } @{$res->{docs}};
my @ids2 = sort map { $_->{id} } @{$res2->{docs}};
is_deeply \@ids2, \@ids1, 'reprocesar el día no cambia los ids (idempotente)';

# Un día sin archivos no rompe: devuelve resultado vacío.
my $vacio = $tuberia->procesar_dia('2000-01-01');
is $vacio->{ok}, 0, 'día sin logs -> 0 registros';

done_testing();
