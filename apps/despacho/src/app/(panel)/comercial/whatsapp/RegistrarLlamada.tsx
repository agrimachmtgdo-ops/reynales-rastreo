import FormularioAccion from '@/componentes/FormularioAccion';
import { registrarLlamada } from './accionesAtencion';

/**
 * B4 · «Registrar llamada»: formulario corto pensado para el celular (botones a todo el ancho).
 * Va en la conversación, en la ficha del prospecto, en «Mi turno» y en Comercial → Llamadas.
 * Perdida → tarea «Devolver llamada»; «pidió precio» → solicitud de precio con su plazo.
 */
export default function RegistrarLlamada({
  conversacion, prospecto, cliente, nombre, numero, abierto = false, titulo = 'Registrar llamada', productos = [],
}: {
  conversacion?: string | null;
  prospecto?: string | null;
  cliente?: string | null;
  nombre?: string | null;
  numero?: string | null;
  abierto?: boolean;
  titulo?: string;
  productos?: string[];
}) {
  const conocido = !!(conversacion || prospecto || cliente);
  const lista = `llamada-productos-${conversacion ?? prospecto ?? cliente ?? 'nueva'}`;
  return (
    <details className="ac-llamada" open={abierto}>
      <summary className="boton secundario">{titulo}</summary>
      <FormularioAccion accion={registrarLlamada} boton="Guardar llamada" clase="ac-form" cancelar>
        {conversacion && <input type="hidden" name="conversacion" value={conversacion} />}
        {prospecto && <input type="hidden" name="prospecto" value={prospecto} />}
        {cliente && <input type="hidden" name="cliente" value={cliente} />}
        <fieldset className="ac-opciones">
          <legend>La llamada fue</legend>
          <label><input type="radio" name="tipo" value="recibida" defaultChecked /> Atendida</label>
          <label><input type="radio" name="tipo" value="perdida" /> Perdida (hay que devolverla)</label>
        </fieldset>
        {!conocido ? (
          <>
            <label>Nombre<input name="nombre" maxLength={120} autoComplete="off" defaultValue={nombre ?? ''} /></label>
            <label>Número<input name="numero" inputMode="tel" maxLength={20} placeholder="Con el código del país: 591…" defaultValue={numero ?? ''} /></label>
          </>
        ) : (nombre || numero) ? (
          <>
            {nombre && <input type="hidden" name="nombre" value={nombre} />}
            {numero && <input type="hidden" name="numero" value={numero} />}
            <p className="wa-ayuda">{[nombre, numero ? `+${numero}` : null].filter(Boolean).join(' · ')}</p>
          </>
        ) : null}
        <label className="ac-casilla"><input type="checkbox" name="pidio_precio" value="si" /> Pidió precio (abre la solicitud con su plazo)</label>
        <label>Producto<input name="producto" maxLength={120} list={productos.length ? lista : undefined} placeholder="Opcional" /></label>
        {productos.length > 0 && <datalist id={lista}>{productos.map((p) => <option key={p} value={p} />)}</datalist>}
        <label>Nota<textarea name="nota" rows={2} maxLength={500} placeholder="Opcional: qué pidió, a qué hora devolver…" /></label>
        <label>Hora de la llamada<input type="datetime-local" name="momento" /><small className="wa-ayuda">Vacío = ahora. Hasta 7 días atrás.</small></label>
      </FormularioAccion>
    </details>
  );
}
