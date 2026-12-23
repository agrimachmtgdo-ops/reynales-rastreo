import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';

export const dynamic = 'force-dynamic';

interface Punto { etapa_id: string | null; etapa: string; kg: number; pct_consumo: number | null; motivos: { motivo: string; destino: string | null; kg: number }[] | null }
interface HarinaMedida {
  envasado_kg: number; envasado_pesado_kg: number; envasado_nominal_kg: number; transferido_kg: number; variacion_silos_kg: number;
  mediciones_completas: boolean; produccion_medida_kg: number | null; estimado_kg: number; diferencia_kg: number | null; diferencia_pct: number | null;
  silos: { codigo: string; inicio_kg: number | null; fin_kg: number | null; variacion_kg: number | null }[];
}
interface Rechazos { consumo_kg: number; puntos: Punto[] }

const esFecha = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v);
const kg = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const restar = (f: string, d: number) => new Date(Date.parse(`${f}T12:00:00Z`) - d * 86_400_000).toISOString().slice(0, 10);

/** Fase 1 (hallazgo 6): mermas por punto de la línea donde salieron, con su % de la soya consumida. */
export default async function PaginaRechazos({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const hoy = hoyBolivia();
  const hasta = esFecha(sp.hasta) && sp.hasta <= hoy ? sp.hasta : hoy;
  const desde = esFecha(sp.desde) && sp.desde <= hasta ? sp.desde : restar(hasta, 6);
  const [{ data: permisos }, { data: lineasData }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('lineas_planta').select('id, nombre, registro_produccion').eq('activo', true).order('orden'),
  ]);
  if (!permisos.operaPlanta) redirect('/produccion/turnos');
  const lineas = (lineasData ?? []) as { id: string; nombre: string; registro_produccion: string | null }[];
  const linea = lineas.find((l) => l.id === sp.linea) ?? lineas[0];
  const { data, error } = linea ? await supabase.rpc('rechazos_por_punto', { p_linea: linea.id, p_desde: desde, p_hasta: hasta }) : { data: null, error: null };
  const r = data as Rechazos | null;
  // Fase 1 (hallazgo 2): en las líneas estimadas por horas, la producción medida (envasado + variación de silos).
  const { data: hmData } = linea?.registro_produccion === 'estimado'
    ? await supabase.rpc('harina_medida', { p_linea: linea.id, p_desde: desde, p_hasta: hasta }) : { data: null };
  const hm = hmData as HarinaMedida | null;
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <div className="rp-cabecera">
        <h1>Rechazos por punto de la línea</h1>
        <p className="rp-bajada">Dónde sale la merma: cada punto con sus kg y el % de la soya consumida. El punto se indica en el cierre del día (o en el motivo, por defecto).</p>
      </div>
      <form method="get" className="cd-elegir">
        <label>Línea<select name="linea" defaultValue={linea?.id}>{lineas.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}</select></label>
        <label>Desde<input type="date" name="desde" defaultValue={desde} max={hoy} /></label>
        <label>Hasta<input type="date" name="hasta" defaultValue={hasta} max={hoy} /></label>
        <button className="boton secundario" type="submit">Ver</button>
      </form>
      {error ? <div className="mensaje-error">{error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div> : null}
      {r && (r.puntos.length === 0 ? <p className="vacio-catalogo">Sin mermas en el período.</p> : (
        <table className="tabla">
          <thead><tr><th>Punto</th><th>Kg</th><th>% de la soya</th><th>Motivos</th></tr></thead>
          <tbody>
            {r.puntos.map((p) => (
              <tr key={p.etapa_id ?? 'sin'}>
                <td>{p.etapa}</td><td>{kg(p.kg)}</td><td>{p.pct_consumo == null ? '—' : `${Number(p.pct_consumo).toLocaleString('es-BO')} %`}</td>
                <td>{(p.motivos ?? []).map((m) => `${m.motivo} ${kg(m.kg)}`).join(' · ')}</td>
              </tr>
            ))}
          </tbody>
          <tfoot><tr><td>Soya consumida</td><td colSpan={3}>{kg(r.consumo_kg)}</td></tr></tfoot>
        </table>
      ))}
      {hm && (
        <article className="tarjeta">
          <h2>Producción medida contra estimada</h2>
          <p>Envasado {kg(hm.envasado_kg)} ({kg(hm.envasado_pesado_kg)} pesado, {kg(hm.envasado_nominal_kg)} con peso nominal) + transferido {kg(hm.transferido_kg)} + variación de silos {kg(hm.variacion_silos_kg)}
            {hm.produccion_medida_kg != null ? <> = <strong>{kg(hm.produccion_medida_kg)}</strong> medidos.</> : '.'}</p>
          <p>Estimado por horas de extrusora (referencia): {kg(hm.estimado_kg)}{hm.diferencia_kg != null ? ` · diferencia ${kg(hm.diferencia_kg)}${hm.diferencia_pct != null ? ` (${Number(hm.diferencia_pct).toLocaleString('es-BO')} %)` : ''}` : ''}.</p>
          {!hm.mediciones_completas && <p className="mensaje-aviso">Falta un conteo de silo antes o dentro del período: mida los silos de la línea (Control → Conteo de silos) para tener la producción medida.</p>}
          <p className="sf-gris">{hm.silos.map((x) => `${x.codigo}: ${x.inicio_kg == null ? '—' : kg(x.inicio_kg)} → ${x.fin_kg == null ? '—' : kg(x.fin_kg)}`).join(' · ')}</p>
        </article>
      )}
    </section>
    </>
  );
}
