import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarControl } from './acciones';

export const dynamic = 'force-dynamic';

interface Control {
  clave: string; nombre: string; descripcion: string; fase: number; hallazgos: string | null; activo: boolean;
  ultimo: { activo: boolean; motivo: string; en: string; por: string | null } | null;
}

const fecha = (s: string) => new Date(s).toLocaleString('es-BO', { timeZone: 'America/La_Paz', dateStyle: 'short', timeStyle: 'short' });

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
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <h1>Controles de producción</h1>
        <p className="rp-bajada">Cada control obliga a registrar algo que hoy se deduce. Nacen apagados: enciéndalos cuando la planta esté lista para cumplirlos. Cada cambio queda con nombre, fecha y motivo.</p>
      </div>
      {error ? <div className="mensaje-error">{error.code === 'PGRST202' ? 'Falta aplicar en Supabase la migración de la fase 1 de producción (20280210000100_produccion_f1_medicion.sql).' : error.message}</div> : null}
      {controles.map((c) => (
        <article key={c.clave} className="tarjeta">
          <h2>{c.nombre} <span className={`etiqueta ${c.activo ? 'vigencia-vigente' : 'vigencia-vencida'}`}>{c.activo ? 'Encendido' : 'Apagado'}</span></h2>
          <p>{c.descripcion}</p>
          <p className="sf-gris">Fase {c.fase}{c.hallazgos ? ` · hallazgo ${c.hallazgos} de la revisión` : ''}
            {c.ultimo ? ` · ${c.ultimo.activo ? 'encendido' : 'apagado'} el ${fecha(c.ultimo.en)} por ${c.ultimo.por ?? '—'}: «${c.ultimo.motivo}»` : ''}</p>
          {esAdmin && (
            <FormularioAccion accion={fijarControl.bind(null, c.clave, !c.activo)} boton={c.activo ? 'Apagar' : 'Encender'} clase="formulario-linea">
              <label>Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder={c.activo ? 'Ej. La báscula de tolva está en reparación' : 'Ej. La báscula de tolva ya pesa cada día'} /></label>
            </FormularioAccion>
          )}
        </article>
      ))}
      {!esAdmin && <p className="sf-gris">Solo el administrador enciende o apaga los controles.</p>}
    </section>
  );
}
