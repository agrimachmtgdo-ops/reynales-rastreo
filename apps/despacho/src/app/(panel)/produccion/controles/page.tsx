import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaHoraBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarControl, fijarValorControl } from './acciones';

export const dynamic = 'force-dynamic';

interface Control {
  clave: string; nombre: string; descripcion: string; fase: number; hallazgos: string | null; activo: boolean;
  /** Fase 2: umbral del control (horas, %, minutos); null si es solo un interruptor. */
  valor?: number | null; unidad?: string | null;
  ultimo: { activo: boolean | null; valor?: number | null; motivo: string; en: string; por: string | null } | null;
}

const fecha = (s: string) => fechaHoraBo(s);

/**
 * Revisión de producción: controles que pueden frenar la planta. Nacen apagados; el administrador los enciende
 * uno por uno, con motivo, cuando la planta está lista (por ejemplo, la báscula de tolva pesando).
 */
export default async function PaginaControles() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data, error }] = await Promise.all([consultarPermisos(supabase), supabase.rpc('controles_produccion_lista')]);
  if (!permisos.operaPlanta) redirect('/produccion/turnos');
  const controles = (data ?? []) as Control[];
  const esAdmin = permisos.esAdmin;
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <h1>Controles de producción</h1>
        <p className="rp-bajada">Cada control obliga a registrar algo que hoy se deduce. Nacen apagados: enciéndalos cuando la planta esté lista para cumplirlos. Cada cambio queda con nombre, fecha y motivo.</p>
      </div>
      {error ? <div className="mensaje-error">{error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div> : null}
      {controles.map((c) => (
        <article key={c.clave} className="tarjeta">
          <h2>{c.nombre} <span className={`etiqueta ${c.activo ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{c.activo ? 'Encendido' : 'Apagado'}</span></h2>
          <p>{c.descripcion}</p>
          {c.unidad ? <p><strong>Umbral: {c.valor == null ? '—' : c.valor.toLocaleString('es-BO')} {c.unidad}</strong> {c.activo ? '' : '(apagado: la alerta solo avisa)'}</p> : null}
          <p className="sf-gris">Fase {c.fase}{c.hallazgos ? ` · hallazgo ${c.hallazgos} de la revisión` : ''}
            {c.ultimo ? ` · ${c.ultimo.activo == null ? `umbral ${c.ultimo.valor?.toLocaleString('es-BO') ?? '—'}` : c.ultimo.activo ? 'encendido' : 'apagado'} el ${fecha(c.ultimo.en)} por ${c.ultimo.por ?? '—'}: «${c.ultimo.motivo}»` : ''}</p>
          {esAdmin && (
            <FormularioAccion accion={fijarControl.bind(null, c.clave, !c.activo)} boton={c.activo ? 'Apagar' : 'Encender'} clase="formulario-linea">
              <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder={c.activo ? 'Ej. La báscula de tolva está en reparación' : 'Ej. La báscula de tolva ya pesa cada día'} /></label>
            </FormularioAccion>
          )}
          {esAdmin && c.unidad && (
            <FormularioAccion accion={fijarValorControl.bind(null, c.clave)} boton="Cambiar umbral" clase="formulario-linea">
              <label>Umbral ({c.unidad})<input name="valor" required inputMode="decimal" defaultValue={c.valor ?? ''} /></label>
              <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. Los turnos de la extrusora son de 12 h" /></label>
            </FormularioAccion>
          )}
        </article>
      ))}
      {!esAdmin && <p className="sf-gris">Solo el administrador enciende o apaga los controles.</p>}
    </section>
    </>
  );
}
