package ProcesadorLogs::Pipeline::Filtro;
use Mojo::Base -base, -signatures;

# Interfaz común de los filtros de la tubería (patrón tubería y filtro, ms14).
#
# Un filtro recibe UN registro y devuelve:
#   - un registro transformado  -> continúa por la tubería
#   - undef                     -> el registro se descarta (p. ej. línea ilegible)
#
# Cada filtro es independiente, reemplazable y probable por separado. La tubería
# (ProcesadorLogs::Pipeline) solo conoce esta interfaz, no la implementación.

# Identificador corto y estable del filtro (p. ej. "parsear", "normalizar").
# Lo usa /admin/tuberia/filtros para activar, desactivar u ordenar filtros.
has 'id';

# Nombre legible para mostrar en la administración.
has 'nombre';

# Procesa un registro. Las subclases DEBEN sobrescribir este método.
#   $registro: hash-ref con el estado acumulado del registro.
# Devuelve un hash-ref transformado, o undef para descartar el registro.
sub procesar ($self, $registro) {
  my $clase = ref $self;
  die "El filtro $clase debe implementar procesar()\n";
}

1;
