package ProcesadorLogs::Alarmas;
use Mojo::Base -base, -signatures;

# Detección de alarmas técnicas sobre el resultado de un día de la tubería (S6-22).
#
# Mira el resumen por servicio que deja la tubería y marca:
#   ERRORES_ALTOS     -> líneas ERROR o FATAL de un servicio >= umbral_errores
#   LINEAS_ILEGIBLES  -> porcentaje de líneas descartadas de un servicio >= umbral_descartadas
#                        (solo si el servicio tiene al menos minimo_lineas)
#
# Los umbrales son configurables por variable de entorno. Publicar AlarmaTecnica hacia
# ms08 e indexar en db06 (logs-*) es la tarea S6-10b (AUD-207); aquí solo se detectan
# para el panel de administración.

has umbral_errores     => sub { _entero($ENV{MS14_UMBRAL_ERRORES},     10) };
has umbral_descartadas => sub { _entero($ENV{MS14_UMBRAL_DESCARTADAS}, 50) };
has minimo_lineas      => sub { _entero($ENV{MS14_MINIMO_LINEAS},      20) };

sub _entero ($valor, $defecto) {
  return defined $valor && $valor =~ /^\d+$/ ? $valor + 0 : $defecto;
}

sub umbrales ($self) {
  return {
    errores       => $self->umbral_errores,
    descartadas   => $self->umbral_descartadas,
    minimo_lineas => $self->minimo_lineas,
  };
}

# $resultado: lo que devuelve Pipeline->procesar_dia. Devuelve un array-ref de alarmas,
# de la más grave a la menos grave.
sub detectar ($self, $resultado, $detectada_en) {
  my @alarmas;
  my $servicios = $resultado->{servicios} // {};
  for my $servicio (sort keys %$servicios) {
    my $s       = $servicios->{$servicio};
    my $niveles = $s->{niveles} // {};
    my $errores = ($niveles->{ERROR} // 0) + ($niveles->{FATAL} // 0);
    if ($errores >= $self->umbral_errores) {
      push @alarmas,
        {
        tipo      => 'ERRORES_ALTOS',
        severidad => ($niveles->{FATAL} ? 'CRITICA' : 'ALTA'),
        servicio  => $servicio,
        fecha     => $resultado->{fecha},
        valor     => $errores,
        umbral    => $self->umbral_errores,
        mensaje   => "$servicio registró $errores líneas ERROR/FATAL el $resultado->{fecha} (umbral "
          . $self->umbral_errores . ').',
        detectada_en => $detectada_en,
        };
    }
    my $lineas = $s->{lineas} // 0;
    next if $lineas < $self->minimo_lineas;
    my $porcentaje = int(100 * ($s->{descartadas} // 0) / $lineas);
    if ($porcentaje >= $self->umbral_descartadas) {
      push @alarmas,
        {
        tipo      => 'LINEAS_ILEGIBLES',
        severidad => 'MEDIA',
        servicio  => $servicio,
        fecha     => $resultado->{fecha},
        valor     => $porcentaje,
        umbral    => $self->umbral_descartadas,
        mensaje   => "El $porcentaje % de las líneas de $servicio no se pudo leer el $resultado->{fecha} "
          . '(¿formato de log nuevo?).',
        detectada_en => $detectada_en,
        };
    }
  }
  my %peso = (CRITICA => 0, ALTA => 1, MEDIA => 2);
  return [sort { $peso{$a->{severidad}} <=> $peso{$b->{severidad}} || $a->{servicio} cmp $b->{servicio} } @alarmas];
}

1;
