package ProcesadorLogs::Pipeline::Enriquecer;
use Mojo::Base 'ProcesadorLogs::Pipeline::Filtro', -signatures;

# Filtro 3 de la tubería: ENRIQUECER (S6-10b).
#
# Agrega al documento normalizado el contexto que no está en la línea:
#   componente       -> ID del catálogo (ms05-trabajador -> ms05; frontend se queda igual)
#   proceso          -> el sufijo del contenedor (trabajador, consumidor, publicador…), o undef
#   tipo_componente  -> microservicio | almacenamiento | infraestructura | aplicacion
#   dominio          -> el del diagrama (Cuenta, Mercado, Trading, Transparencia, Plataforma)
#                       o Infraestructura para db# e inf#
#   fecha            -> día UTC de la línea (AAAA-MM-DD), para el índice diario de db06
#   http             -> { estado, metodo, ruta } si la línea es de acceso HTTP
#   origen           -> { archivo, linea }: de dónde salió, para volver a la línea cruda

my %DOMINIO = (
  (map { $_ => 'Cuenta' } qw(ms01 ms11 ms12)),
  (map { $_ => 'Mercado' } qw(ms02 ms03 ms07)),
  (map { $_ => 'Trading' } qw(ms04 ms05 ms06)),
  (map { $_ => 'Transparencia' } qw(ms08 ms09 ms10 ms14)),
  ms13 => 'Plataforma',
);

sub new ($class, %args) {
  my $self = $class->SUPER::new(%args);
  $self->id('enriquecer')     unless defined $self->id;
  $self->nombre('Enriquecer') unless defined $self->nombre;
  return $self;
}

sub procesar ($self, $registro) {
  my $doc = $registro->{doc} or return undef;
  my ($componente, $proceso) = _componente($registro->{servicio} // $doc->{servicio});

  $doc->{componente}      = $componente;
  $doc->{proceso}         = $proceso;
  $doc->{tipo_componente} = _tipo($componente);
  $doc->{dominio}         = $DOMINIO{$componente} // ($componente =~ /^(?:db|inf)\d{2}$/ ? 'Infraestructura' : undef);
  $doc->{fecha}           = substr $doc->{hora}, 0, 10;
  $doc->{origen}          = {archivo => $registro->{archivo}, linea => $registro->{linea_nro}};

  my $crudo = $registro->{crudo} // {};
  if (defined $crudo->{estado} && $crudo->{estado} =~ /^\d{3}$/) {
    $doc->{http} = {estado => $crudo->{estado} + 0, metodo => $crudo->{metodo}, ruta => $crudo->{ruta}};
  }
  return $registro;
}

# 'ms05-trabajador' -> ('ms05', 'trabajador'); 'frontend' -> ('frontend', undef).
sub _componente ($servicio) {
  if (my ($componente, $proceso) = ($servicio // '') =~ /^((?:ms|db|inf)\d{2})(?:-(.+))?$/) {
    return ($componente, $proceso);
  }
  return ($servicio, undef);
}

sub _tipo ($componente) {
  return 'microservicio'   if $componente =~ /^ms\d{2}$/;
  return 'almacenamiento'  if $componente =~ /^db\d{2}$/;
  return 'infraestructura' if $componente =~ /^inf\d{2}$/;
  return 'aplicacion';
}

1;
