package ProcesadorLogs::Pipeline::Clasificar;
use Mojo::Base 'ProcesadorLogs::Pipeline::Filtro', -signatures;

# Filtro 4 de la tubería: CLASIFICAR (S6-10b).
#
# Pone a cada documento una `categoria` técnica a partir del código HTTP, la ruta y el
# texto del mensaje. Sirve para filtrar en db06 (logs-*) y para que las alarmas digan qué
# tipo de error domina. Gana la primera regla que case (el orden importa).

my @REGLAS = (

  # Barridos automáticos contra el sitio (wp-login, .env…): no son errores de la aplicación.
  [
    SONDEO =>
      sub ($d) { (_http($d)->{ruta} // '') =~ m{wp-(?:login|admin|includes)|/\.env\b|phpmyadmin|xmlrpc|\.php\b}i }
  ],
  [HTTP_5XX => sub ($d) { (_http($d)->{estado} // 0) >= 500 }],
  [HTTP_4XX => sub ($d) { (_http($d)->{estado} // 0) >= 400 }],
  [
    CONEXION => sub ($d) {
      _texto($d)
        =~ /connection (?:refused|reset|closed)|ECONNREFUSED|ECONNRESET|could not connect|no route to host|timed? ?out|ENOTFOUND|getaddrinfo|broken pipe|unreachable|no responde/i;
    }
  ],
  [
    BASE_DATOS => sub ($d) {
      _texto($d)
        =~ /PG::|SQLSTATE|relation "[^"]+" does not exist|deadlock|duplicate key|psycopg|JDBC|Hibernate\w*Exception|MongoServerError|could not serialize/i;
    }
  ],
  [
    AUTENTICACION => sub ($d) {
      _texto($d)
        =~ /authentication failed|not authenticating|unauthori[sz]ed|invalid (?:token|signature)|firma inv|access denied|forbidden/i;
    }
  ],
  [
    PROVEEDOR_EXTERNO =>
      sub ($d) { _texto($d) =~ /\b(?:alpaca|stripe|twilio|resend|telegram|polygon|alpha ?vantage)\b/i }
  ],
  [
    RECURSOS => sub ($d) {
      _texto($d) =~ /out ?of ?memory|\bOOM\b|memory overcommit|no space left|too many open files|heap space/i;
    }
  ],
  [
    EXCEPCION => sub ($d) {
      _texto($d) =~ /exception|traceback|\bpanic\b|stack ?trace|^\s*at [\w.\$]+\(/im;
    }
  ],
  [
    ARRANQUE => sub ($d) {
      _texto($d)
        =~ /\b(?:started|starting|booting|listening|ready to accept|initialized|stopping|stopped|shutdown|escuchando|activo|detenido)\b/i;
    }
  ],
);

sub new ($class, %args) {
  my $self = $class->SUPER::new(%args);
  $self->id('clasificar')     unless defined $self->id;
  $self->nombre('Clasificar') unless defined $self->nombre;
  return $self;
}

sub procesar ($self, $registro) {
  my $doc = $registro->{doc} or return undef;
  $doc->{categoria} = categoria($doc);
  return $registro;
}

sub categoria ($doc) {
  for my $regla (@REGLAS) {
    return $regla->[0] if $regla->[1]->($doc);
  }
  return 'GENERAL';
}

sub _texto ($doc) { $doc->{mensaje} // '' }

# Sin crear la clave http en los documentos que no la tienen.
sub _http ($doc) { $doc->{http} // {} }

# Categorías posibles, en el orden en que se evalúan (para el panel y la documentación).
sub categorias {
  return ((map { $_->[0] } @REGLAS), 'GENERAL');
}

1;
