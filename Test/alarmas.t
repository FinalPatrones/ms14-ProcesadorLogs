use Mojo::Base -strict;
use Test::More;

use ProcesadorLogs::Alarmas;

my $resultado = {
  fecha     => '2026-11-05',
  servicios => {
    ms01 => {lineas => 100, ok => 90, descartadas => 10, niveles => {INFO  => 80, ERROR => 9, WARN => 1}},
    ms04 => {lineas => 30,  ok => 20, descartadas => 10, niveles => {ERROR => 8,  FATAL => 2}},
    ms08 => {lineas => 40,  ok => 4,  descartadas => 36, niveles => {INFO  => 4}},
    ms13 => {lineas => 10,  ok => 0,  descartadas => 10, niveles => {}},
  },
};

my $alarmas = ProcesadorLogs::Alarmas->new->detectar($resultado, '2026-11-05T10:00:00Z');
is scalar @$alarmas, 2, 'dos alarmas';
is_deeply [map { "$_->{tipo}:$_->{servicio}:$_->{severidad}" } @$alarmas],
  ['ERRORES_ALTOS:ms04:CRITICA', 'LINEAS_ILEGIBLES:ms08:MEDIA'],
  'ms04 supera el umbral de errores (con FATAL es crítica); ms08 tiene 90 % ilegible; ms13 tiene pocas líneas';
is $alarmas->[0]{valor}, 10, 'ERROR + FATAL';
like $alarmas->[0]{mensaje}, qr/ms04 registró 10 líneas ERROR\/FATAL el 2026-11-05/, 'mensaje explica';
is $alarmas->[1]{valor}, 90, 'porcentaje ilegible';

# Umbrales por variable de entorno.
{
  local $ENV{MS14_UMBRAL_ERRORES}     = '5';
  local $ENV{MS14_UMBRAL_DESCARTADAS} = 'x';    # inválido -> defecto
  my $a = ProcesadorLogs::Alarmas->new;
  is $a->umbral_errores,     5,  'umbral de errores configurable';
  is $a->umbral_descartadas, 50, 'valor inválido usa el defecto';
  my @tipos = map { "$_->{tipo}:$_->{servicio}" } @{$a->detectar($resultado, 'x')};
  ok((grep { $_ eq 'ERRORES_ALTOS:ms01' } @tipos), 'con umbral 5, ms01 (9 errores) también alarma');
}

is_deeply(ProcesadorLogs::Alarmas->new->detectar({fecha => 'x'}, 'y'), [], 'sin servicios no hay alarmas');

done_testing();
