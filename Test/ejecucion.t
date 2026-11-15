use Mojo::Base -strict, -signatures;
use Test::More;

use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/lib";
use Db06Falso;
use Mojo::File qw(curfile);
use ProcesadorLogs::Ejecucion;
use ProcesadorLogs::Estado;
use ProcesadorLogs::Indexador;
use ProcesadorLogs::Pipeline;

# Prueba de punta a punta de S6-10b: un día de logs queda indexado en db06 sin duplicar y una
# ráfaga de errores produce una AlarmaTecnica publicada en inf02 (que ms08 avisa al equipo).
package PublicadorFalso {
  use Mojo::Base -base, -signatures;
  has publicados => sub { [] };
  has activo     => 1;
  has falla      => 0;
  has cierres    => 0;

  sub publicar ($self, $eventos) {
    die "inf02 no responde\n" if $self->falla;
    push @{$self->publicados}, @$eventos;
    return [map { $_->{eventId} } @$eventos];
  }
  sub cerrar ($self) { $self->cierres($self->cierres + 1) }
}

my $logs = curfile->dirname->child('fixtures', 'logs')->to_string;
my $dir  = tempdir(CLEANUP => 1);
my ($ua, $db06) = Db06Falso->nuevo;
my $pub    = PublicadorFalso->new;
my $estado = ProcesadorLogs::Estado->new(archivo => "$dir/estado.json");
my $nueva  = sub (%extra) {
  ProcesadorLogs::Ejecucion->new(
    pipeline   => ProcesadorLogs::Pipeline->new(raiz_logs => $logs),
    indexador  => ProcesadorLogs::Indexador->new(url => $ua->server->url->to_string, ua => $ua),
    publicador => $pub,
    estado     => $estado,
    %extra,
  );
};

my $e = $nueva->()->ejecutar('2026-11-05', origen => 'manual', solicitada_por => 'admin-1');
is $e->{estado},             'completada',               'completada';
is $e->{fuente},             'db15',                     'fuente db15';
is $e->{indexacion}{nuevos}, $e->{documentos_indexados}, 'todo lo normalizado quedó en db06';
ok $e->{indexacion}{nuevos} > 40, 'un día de varios servicios indexado';
is_deeply $e->{indexacion}{indices}, ['logs-2026.11.05'], 'índice del día';
my ($rafaga) = grep { $_->{tipo} eq 'RAFAGA_ERRORES' } @{$e->{alarmas}};
ok $rafaga,                 'la ráfaga de ms09 (12 errores en 11 s) se detecta';
ok ${$rafaga->{publicada}}, 'y queda publicada';
is $e->{publicacion}{publicadas}, 2, 'ráfaga y errores altos publicados';
is $e->{publicacion}{pendientes}, 0, 'nada pendiente';
my ($evento) = grep { $_->{regla} eq 'RAFAGA_ERRORES' } @{$pub->publicados};
is_deeply [@$evento{qw(tipo componente nivel ocurrencias ventanaSegundos)}],
  ['AlarmaTecnica', 'ms09', 'ADVERTENCIA', 12, 300],
  'AlarmaTecnica con las ocurrencias y la ventana';
my ($ilegible) = grep { $_->{tipo} eq 'LINEAS_ILEGIBLES' } @{$e->{alarmas}};
ok !${$ilegible->{publicable}},               'líneas ilegibles: solo panel';
ok !exists $e->{servicios}{ms09}{errores_en}, 'las horas de los errores no van al estado';
is $estado->leer->{historial}[0]{solicitada_por}, 'admin-1', 'queda en el historial';
my $docs = keys %{$db06->{docs}};

# Reprocesar el mismo día: nada nuevo en db06 y la alarma no se vuelve a publicar.
my $e2 = $nueva->()->ejecutar('2026-11-05');
is $e2->{indexacion}{nuevos},     0,                        'reproceso sin documentos nuevos';
is $e2->{indexacion}{repetidos},  $e->{indexacion}{nuevos}, 'todo repetido';
is scalar keys %{$db06->{docs}},  $docs,                    'db06 sin duplicados';
is $e2->{publicacion}{encoladas}, 0,                        'la misma alarma no se vuelve a encolar';
is scalar @{$pub->publicados},    2,                        'ni a publicar';
ok ${(grep { $_->{tipo} eq 'RAFAGA_ERRORES' } @{$e2->{alarmas}})[0]{publicada}}, 'sigue marcada como publicada';

# inf02 caído: la alarma queda en la salida y sale en la siguiente ejecución.
$pub->falla(1);
my $e3 = $nueva->()->ejecutar('2026-11-04');
$pub->falla(0);
my $antes = scalar @{$estado->pendientes};
my $e4    = $nueva->()->ejecutar('2026-11-04');
is $e4->{publicacion}{pendientes}, 0,                              'lo pendiente se publica al volver inf02';
is $antes,                         $e3->{publicacion}{pendientes}, 'pendientes conservados entre ejecuciones';
like $e3->{publicacion}{error} // '', qr/inf02 no responde/, 'el error de inf02 queda anotado'
  if $e3->{publicacion}{pendientes};

# db06 caído: la ejecución termina y anota el error; sin indexador ni publicador también.
$db06->{falla} = 1;
my $e5 = $nueva->()->ejecutar('2026-11-04');
is $e5->{estado}, 'completada', 'db06 caído no tumba la ejecución';
like $e5->{indexacion}{error}, qr/db06 respondió 503/, 'error de indexación anotado';
my $sin = $nueva->(
  indexador  => ProcesadorLogs::Indexador->new(url => undef),
  publicador => PublicadorFalso->new(activo => 0),
)->ejecutar('2026-11-04');
is_deeply [@{$sin->{indexacion}}{qw(activa nuevos)}], [\0, 0], 'sin db06 configurado no indexa';
is ${$sin->{publicacion}{activa}}, 0, 'sin inf02 configurado no publica';

# Un fallo de la tubería queda como ejecución fallida.
my $mala = $nueva->(pipeline => ProcesadorLogs::Pipeline->new(raiz_logs => $logs))->ejecutar('no-es-fecha');
is $mala->{estado}, 'fallida', 'fecha inválida -> fallida';
like $mala->{mensaje_error}, qr/fecha inválida/, 'con el motivo';

done_testing();
