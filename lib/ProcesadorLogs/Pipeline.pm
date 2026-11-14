package ProcesadorLogs::Pipeline;
use Mojo::Base -base, -signatures;

use Mojo::File qw(path);
use ProcesadorLogs::Pipeline::Parsear;
use ProcesadorLogs::Pipeline::Normalizar;

# Esqueleto de la tubería (patrón tubería y filtro, ms14 · tarea S5-14).
#
# Encadena los filtros activos en orden y procesa, línea a línea, los logs de un
# día en db15. Por ahora solo trae los DOS primeros filtros del catálogo:
#   1. parsear    -> extrae campos crudos con regex por servicio
#   2. normalizar -> esquema común (hora, servicio, nivel, usuario, traceId, evento)
# Los siguientes filtros (enriquecer, clasificar) y la salida a db06 se agregan
# en S6-10 sin tocar estos (composición sobre modificación).
#
# Raíz de db15. En producción es /srv/acciones-ud/logs; en pruebas se inyecta otra.
has raiz_logs => sub { $ENV{ACCIONES_UD_LOGS} // '/srv/acciones-ud/logs' };

# Filtros de la tubería, en orden. Cada uno respeta la interfaz Filtro->procesar.
has filtros => sub {
  [ProcesadorLogs::Pipeline::Parsear->new, ProcesadorLogs::Pipeline::Normalizar->new,];
};

# Procesa un registro crudo a través de todos los filtros activos.
# Devuelve el registro final, o undef si algún filtro lo descartó.
sub procesar_registro ($self, $registro) {
  for my $filtro (@{$self->filtros}) {
    $registro = $filtro->procesar($registro);
    return undef unless defined $registro;
  }
  return $registro;
}

# Procesa las líneas de un archivo de log ya abierto en memoria.
#   $servicio: ms01..ms14 (deducido del nombre de archivo).
#   $archivo:  nombre del archivo (para el id determinista).
#   $lineas:   array-ref de líneas (sin el salto de línea final).
# Devuelve { docs => [...], lineas => N, ok => N, descartadas => N }.
sub procesar_lineas ($self, $servicio, $archivo, $lineas) {
  my @docs;
  my ($total, $ok, $descartadas) = (0, 0, 0);
  my %niveles;

  my $nro = 0;
  for my $linea (@$lineas) {
    $nro++;
    $total++;
    my $registro = $self->procesar_registro(
      {
        servicio  => $servicio,
        archivo   => $archivo,
        linea_nro => $nro,
        linea     => $linea,
      }
    );
    if ($registro && $registro->{doc}) {
      push @docs, $registro->{doc};
      $niveles{$registro->{doc}{nivel}}++;
      $ok++;
    }
    else {
      $descartadas++;
    }
  }

  return {docs => \@docs, lineas => $total, ok => $ok, descartadas => $descartadas, niveles => \%niveles};
}

# Procesa todos los servicios de un día leyendo db15.
#   /srv/acciones-ud/logs/{servicio}/{servicio}-AAAA-MM-DD.log
# Devuelve un resumen por servicio y agregado.
sub procesar_dia ($self, $fecha) {
  die "fecha inválida (se espera AAAA-MM-DD): $fecha\n"
    unless defined $fecha && $fecha =~ /^\d{4}-\d{2}-\d{2}$/;

  my $raiz = path($self->raiz_logs);
  my %por_servicio;
  my @docs;
  my ($lineas, $ok, $descartadas) = (0, 0, 0);
  my %niveles;

  if (-d $raiz) {
    for my $dir (sort { $a->basename cmp $b->basename } @{$raiz->list({dir => 1})}) {
      next unless -d $dir;
      my $servicio = $dir->basename;
      my $archivo  = "$servicio-$fecha.log";
      my $ruta     = $dir->child($archivo);
      next unless -f $ruta;

      my @ls = split /\r?\n/, $ruta->slurp;
      my $r  = $self->procesar_lineas($servicio, $archivo, \@ls);

      $por_servicio{$servicio} = {
        lineas      => $r->{lineas},
        ok          => $r->{ok},
        descartadas => $r->{descartadas},
        niveles     => $r->{niveles},
      };
      $niveles{$_} += $r->{niveles}{$_} for keys %{$r->{niveles}};
      push @docs, @{$r->{docs}};
      $lineas      += $r->{lineas};
      $ok          += $r->{ok};
      $descartadas += $r->{descartadas};
    }
  }

  return {
    fecha       => $fecha,
    servicios   => \%por_servicio,
    docs        => \@docs,
    lineas      => $lineas,
    ok          => $ok,
    descartadas => $descartadas,
    niveles     => \%niveles,
  };
}

1;
