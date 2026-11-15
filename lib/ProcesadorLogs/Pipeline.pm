package ProcesadorLogs::Pipeline;
use Mojo::Base -base, -signatures;

use ProcesadorLogs::Fuente::Db15;
use ProcesadorLogs::Fuente::Loki;
use ProcesadorLogs::Pipeline::Parsear;
use ProcesadorLogs::Pipeline::Normalizar;
use ProcesadorLogs::Pipeline::Enriquecer;
use ProcesadorLogs::Pipeline::Clasificar;
use Time::Local qw(timegm);

# Tubería de logs técnicos (patrón tubería y filtro, ms14 · S5-14, S6-10b).
#
#   fuente (db15 o db07) -> parsear -> normalizar -> enriquecer -> clasificar -> sumidero (db06)
#
# Cada filtro respeta la interfaz ProcesadorLogs::Pipeline::Filtro y se prueba por separado.
# La fuente entrega las líneas de un servicio con un iterador y los documentos salen al
# sumidero por lotes: un día de db03 pasa de 60 000 líneas y ms14 corre con poca memoria.

# Raíz de db15. En producción es /srv/acciones-ud/logs; en pruebas se inyecta otra.
has raiz_logs => sub { $ENV{ACCIONES_UD_LOGS} // '/srv/acciones-ud/logs' };

# Fuente de las líneas: db15 por defecto; db07 Loki con MS14_FUENTE=loki.
has fuente => sub ($self) {
  return ($ENV{MS14_FUENTE} // '') eq 'loki'
    ? ProcesadorLogs::Fuente::Loki->new
    : ProcesadorLogs::Fuente::Db15->new(raiz => $self->raiz_logs);
};

# Filtros de la tubería, en orden.
has filtros => sub {
  [
    ProcesadorLogs::Pipeline::Parsear->new,    ProcesadorLogs::Pipeline::Normalizar->new,
    ProcesadorLogs::Pipeline::Enriquecer->new, ProcesadorLogs::Pipeline::Clasificar->new,
  ];
};

# Documentos por lote hacia el sumidero.
has lote => 500;

# Tope del mensaje con sus continuaciones (un stack trace largo no debe crecer sin fin).
my $MAX_MENSAJE = 8000;

# Una línea sin hora que sigue a un registro es CONTINUACIÓN (stack trace, banner, salida de
# migraciones, línea en blanco) y se pega al mensaje del registro anterior. Si trae una hora
# o no hay registro previo es ILEGIBLE: así la alarma LINEAS_ILEGIBLES sigue avisando de un
# formato de log nuevo.
my $HORA = qr/\d{1,2}:\d{2}:\d{2}/;

# Procesa un registro crudo a través de todos los filtros activos.
# Devuelve el registro final, o undef si algún filtro lo descartó.
sub procesar_registro ($self, $registro) {
  for my $filtro (@{$self->filtros}) {
    $registro = $filtro->procesar($registro);
    return undef unless defined $registro;
  }
  return $registro;
}

# Procesa las líneas de un arreglo (pruebas y fuentes pequeñas). Ver procesar_iterador.
sub procesar_lineas ($self, $servicio, $archivo, $lineas, $sumidero = undef) {
  my $i = 0;
  return $self->procesar_iterador($servicio, $archivo, sub { $i < @$lineas ? $lineas->[$i++] : undef }, $sumidero);
}

# Procesa las líneas que entrega $siguiente (coderef: la siguiente línea o undef).
#   $sumidero: coderef que recibe un arreglo de documentos por lote. Sin sumidero, los
#   documentos se devuelven en {docs} (pruebas).
# Devuelve { docs?, lineas, ok, continuaciones, descartadas, niveles, categorias, errores_en }.
# errores_en son las horas (epoch) de las líneas ERROR y FATAL, para detectar ráfagas.
sub procesar_iterador ($self, $servicio, $archivo, $siguiente, $sumidero = undef) {
  my (@docs, @lote, %niveles, %categorias, @errores_en);
  my ($total, $ok, $continuaciones, $descartadas) = (0, 0, 0, 0);

  my $soltar = sub ($todos) {
    my @listos = $todos ? splice(@lote) : splice(@lote, 0, @lote - 1);
    return unless @listos;
    for my $doc (@listos) {
      ProcesadorLogs::Pipeline::Clasificar->new->procesar({doc => $doc}) if delete $doc->{_continuado};
      $categorias{$doc->{categoria} // 'GENERAL'}++;
    }
    if   ($sumidero) { $sumidero->(\@listos) }
    else             { push @docs, @listos }
  };

  while (defined(my $linea = $siguiente->())) {
    $total++;
    my $registro = $self->procesar_registro(
      {
        servicio  => $servicio,
        archivo   => $archivo,
        linea_nro => $total,
        linea     => $linea,
      }
    );
    if ($registro && $registro->{doc}) {
      my $doc = $registro->{doc};
      push @lote, $doc;
      $niveles{$doc->{nivel}}++;
      push @errores_en, [_epoch($doc->{hora}), $doc->{nivel}] if $doc->{nivel} eq 'ERROR' || $doc->{nivel} eq 'FATAL';
      $ok++;
      $soltar->(0) if @lote > $self->lote;
    }
    elsif (@lote && $linea !~ $HORA) {
      _continuar($lote[-1], $linea);
      $continuaciones++;
    }
    else {
      $descartadas++;
    }
  }
  $soltar->(1);

  return {
    ($sumidero ? () : (docs => \@docs)),
    lineas         => $total,
    ok             => $ok,
    continuaciones => $continuaciones,
    descartadas    => $descartadas,
    niveles        => \%niveles,
    categorias     => \%categorias,
    errores_en     => \@errores_en,
  };
}

# Procesa todos los servicios de un día de la fuente.
#   $sumidero: igual que en procesar_iterador.
# Devuelve un resumen por servicio y agregado.
sub procesar_dia ($self, $fecha, $sumidero = undef) {
  die "fecha inválida (se espera AAAA-MM-DD): $fecha\n"
    unless defined $fecha && $fecha =~ /^\d{4}-\d{2}-\d{2}$/;

  my $fuente = $self->fuente;
  my (%por_servicio, @docs, %niveles);
  my ($lineas, $ok, $continuaciones, $descartadas) = (0, 0, 0, 0);

  for my $servicio (@{$fuente->servicios($fecha)}) {
    my $r = $self->procesar_iterador(
      $servicio,
      $fuente->archivo($servicio, $fecha),
      $fuente->lineas($servicio, $fecha), $sumidero
    );

    $por_servicio{$servicio}
      = {map { $_ => $r->{$_} } qw(lineas ok continuaciones descartadas niveles categorias errores_en)};
    $niveles{$_} += $r->{niveles}{$_} for keys %{$r->{niveles}};
    push @docs, @{$r->{docs}} unless $sumidero;
    $lineas         += $r->{lineas};
    $ok             += $r->{ok};
    $continuaciones += $r->{continuaciones};
    $descartadas    += $r->{descartadas};
  }

  return {
    fecha     => $fecha,
    fuente    => $fuente->nombre,
    servicios => \%por_servicio,
    ($sumidero ? () : (docs => \@docs)),
    lineas         => $lineas,
    ok             => $ok,
    continuaciones => $continuaciones,
    descartadas    => $descartadas,
    niveles        => \%niveles,
  };
}

sub _continuar ($doc, $linea) {
  return if $linea =~ /^\s*$/;
  my $mensaje = $doc->{mensaje} // '';
  return if length $mensaje >= $MAX_MENSAJE;
  $doc->{mensaje}     = substr(length $mensaje ? "$mensaje\n$linea" : $linea, 0, $MAX_MENSAJE);
  $doc->{_continuado} = 1;
}

# '2026-11-14T00:15:56.505Z' -> epoch UTC (segundos).
sub _epoch ($hora) {
  my ($a, $m, $d, $h, $mi, $s) = $hora =~ /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})/ or return 0;
  return timegm($s, $mi, $h, $d, $m - 1, $a);
}

1;
