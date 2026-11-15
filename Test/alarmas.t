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

# Ráfagas (S6-10b): N errores dentro de la ventana, sin solaparse.
{
  my $a   = ProcesadorLogs::Alarmas->new(umbral_rafaga => 3, ventana_rafaga => 60, umbral_errores => 1000);
  my $t0  = 1794617115;
  my @err = (
    (map { [$t0 + $_, 'ERROR'] } 0, 10, 20, 30),
    [$t0 + 200, 'ERROR'],
    (map { [$t0 + 500 + $_, $_ == 2 ? 'FATAL' : 'ERROR'] } 0 .. 2),
    [0, 'ERROR']
  );
  my $alarmas
    = $a->detectar({fecha => '2026-11-14', servicios => {ms04 => {lineas => 9, niveles => {}, errores_en => \@err}}},
    'ahora');
  my @rafagas = grep { $_->{tipo} eq 'RAFAGA_ERRORES' } @$alarmas;
  is scalar @rafagas,        2,         'dos ráfagas (la línea suelta no alcanza y la de hora 0 se ignora)';
  is $rafagas[0]{severidad}, 'CRITICA', 'con FATAL es crítica';
  is $rafagas[1]{valor},     4,         'la primera junta cuatro errores';
  is $rafagas[1]{desde},     '2026-11-14T00:45:15Z', 'desde';
  is $rafagas[1]{hasta},     '2026-11-14T00:45:45Z', 'hasta';
  like $rafagas[1]{mensaje}, qr/4 errores entre las 00:45:15 y las 00:45:45 UTC del 2026-11-14 \(umbral: 3 en 60 s\)/,
    'mensaje';
  ok ${$rafagas[0]{publicable}}, 'la ráfaga se publica';
  like $rafagas[0]{evento_id}, qr/^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/,
    'evento_id con forma de UUID';
  isnt $rafagas[0]{evento_id}, $rafagas[1]{evento_id}, 'cada ráfaga con su id';
  my $otra
    = $a->detectar({fecha => '2026-11-14', servicios => {ms04 => {lineas => 9, niveles => {}, errores_en => \@err}}},
    'luego');
  is $otra->[0]{evento_id}, $alarmas->[0]{evento_id}, 'el id no depende de cuándo se detecta';

  my $e = ProcesadorLogs::Alarmas::a_evento($rafagas[1]);
  is_deeply [@$e{qw(tipo version productor componente nivel regla ocurrencias ventanaSegundos ocurridoEn)}],
    ['AlarmaTecnica', 1, 'ms14', 'ms04', 'ADVERTENCIA', 'RAFAGA_ERRORES', 4, 60, '2026-11-14T00:45:45Z'], 'evento E30';
  is $e->{eventId},                                           $rafagas[1]{evento_id}, 'eventId = evento_id';
  is ProcesadorLogs::Alarmas::a_evento($rafagas[0])->{nivel}, 'CRITICA',              'nivel CRITICA';
}
{
  my $e = ProcesadorLogs::Alarmas::a_evento(
    {
      tipo         => 'ERRORES_ALTOS',
      severidad    => 'ALTA',
      servicio     => 'ms09',
      fecha        => 'f',
      mensaje      => 'm',
      evento_id    => 'x',
      detectada_en => 'd',
      valor        => 12
    }
  );
  ok !exists $e->{ocurrencias}, 'ERRORES_ALTOS sin ocurrencias por ventana';
  is $e->{ocurridoEn}, 'd', 'ocurrió cuando se detectó';
}
is_deeply(
  ProcesadorLogs::Alarmas->new->umbrales,
  {errores => 10, descartadas => 50, minimo_lineas => 20, rafaga => 10, ventana_rafaga => 300},
  'umbrales por defecto'
);

done_testing();
