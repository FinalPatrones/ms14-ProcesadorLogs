package ProcesadorLogs::Fuente::Db15;
use Mojo::Base -base, -signatures;

use Mojo::File qw(path);
use Mojo::Util qw(decode);

# Fuente de la tubería: los logs planos diarios de db15
# (/srv/acciones-ud/logs/{servicio}/{servicio}-AAAA-MM-DD.log), que escribe cada hora el
# timer acciones-ud-logs-diarios de inf05. Es la fuente por defecto desde que el stack de
# observabilidad (inf03 Alloy, db07 Loki) se apagó en la VPS el 12-nov.
#
# Lee línea a línea (un día de db03 pasa de 60 000 líneas) y entrega texto ya decodificado
# en UTF-8; una línea con bytes inválidos se deja tal cual.

has raiz => sub { $ENV{ACCIONES_UD_LOGS} // '/srv/acciones-ud/logs' };

sub nombre ($self) { 'db15' }

# Servicios con archivo para la fecha, en orden alfabético.
sub servicios ($self, $fecha) {
  my $raiz = path($self->raiz);
  return [] unless -d $raiz;
  return [
    grep { -f $raiz->child($_, "$_-$fecha.log") }
    sort map { $_->basename } grep { -d $_ } @{$raiz->list({dir => 1})}
  ];
}

# Iterador de las líneas de un servicio: cada llamada devuelve la siguiente o undef.
sub lineas ($self, $servicio, $fecha) {
  my $ruta = path($self->raiz)->child($servicio, "$servicio-$fecha.log");
  open my $fh, '<:raw', "$ruta" or die "No se pudo abrir $ruta: $!\n";
  return sub {
    return undef unless $fh;
    my $linea = readline $fh;
    unless (defined $linea) {
      close $fh;
      undef $fh;
      return undef;
    }
    $linea =~ s/\r?\n\z//;
    return decode('UTF-8', $linea) // $linea;
  };
}

# Nombre del archivo de origen (para el id determinista de cada línea).
sub archivo ($self, $servicio, $fecha) { "$servicio-$fecha.log" }

1;
