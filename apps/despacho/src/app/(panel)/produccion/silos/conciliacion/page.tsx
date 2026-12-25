import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoSaldoProvisional from '@/componentes/AvisoSaldoProvisional';
import AvisoSiloSobreCapacidad from '@/componentes/AvisoSiloSobreCapacidad';
import ConciliacionHis from '@/componentes/ConciliacionHis';
import type { ConciliacionHisExt } from '@/lib/conciliacionHis';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { corteCampo } from '@/lib/inventarioCorte';
import { kgN, pctN } from '@/lib/lineaContinua';
import type { SiloComprobado } from '@/lib/origenProduccion';
import TablaComprobada from './TablaComprobada';
import '../../mezcla/mezcla.css';

export const dynamic = 'force-dynamic';
interface Fila { silo_id: string; silo: string; producto: string | null; virtual: boolean; inicial_kg: number; recepciones_kg: number; ingresos_internos_kg: number; consumo_registrado_kg: number; consumo_estimado_kg: number; despachos_kg: number; ajustes_kg: number; teorico_kg: number;
  conteo: { fecha: string; teorico_kg: number; fisico_kg: number; diferencia_kg: number; diferencia_pct: number | null; estado: string; motivo: string | null; responsable: string | null; aprobado_por: string | null } | null }

/** Conciliación física por silo: movimientos del período frente al último conteo. Una diferencia nunca pasa sola a merma. */
export default async function PaginaConciliacion({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.operaPlanta && !permisos.veBalance) redirect('/produccion');
  const ok = (d?: string) => (d && /^\d{4}-\d{2}-\d{2}$/.test(d) ? d : null);
  const hasta = ok(sp.hasta) ?? new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 10);
  const desde = ok(sp.desde) ?? `${hasta.slice(0, 8)}01`;
  const [{ data, error }, { data: comp }, { data: his }] = await Promise.all([
    supabase.rpc('silos_conciliacion', { p_desde: desde, p_hasta: hasta }), supabase.rpc('produccion_calculada_comprobada'), supabase.rpc('his_ext_conciliacion'),
  ]);
  const filas = ((data ?? []) as Fila[]).filter((x) => Number(x.inicial_kg) || Number(x.teorico_kg) || Number(x.recepciones_kg) || Number(x.ingresos_internos_kg) || x.conteo);
  const s = (n: number) => (Number(n) === 0 ? '—' : `${Number(n) > 0 ? '+' : '−'}${Math.abs(Number(n)).toLocaleString('es-BO', { maximumFractionDigits: 1 })}`);
  const k = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 });
  return (<><AvisoLectura /><AvisoSaldoProvisional /><AvisoSiloSobreCapacidad />
    <section className="rp-pagina mz"><div className="rp-cabecera"><p className="rp-migas"><Link href="/produccion/silos">Silos</Link> › <span>Conciliación</span></p><h1>Conciliación física por silo</h1>
      <p className="rp-bajada">Saldo teórico del período frente al último conteo físico, en kilogramos. Una diferencia no se convierte en merma: queda por investigar hasta que Producción la aprueba con motivo.</p></div>
      <form className="mz-form"><label>Desde<input type="date" name="desde" defaultValue={desde} /></label><label>Hasta<input type="date" name="hasta" defaultValue={hasta} /></label><button className="boton secundario">Ver</button><Link className="boton" href="/produccion/silos">Registrar conteo</Link></form>
      {his && ((his as ConciliacionHisExt).turnos.length > 0 || (his as ConciliacionHisExt).regularizados.length > 0) && (
        <section className="mz-tarjeta" id="his-ext"><h2>HIS-EXT por declarar</h2><ConciliacionHis c={his as ConciliacionHisExt} /></section>)}
      <section className="mz-tarjeta"><h2>Inventario por lote en Excel</h2>
        <p className="mz-gris">Elija la fecha y la hora del corte. Muestra el saldo de cada lote a esa hora, su Calidad, los consumos automáticos y manuales, y lo que falta regularizar. No usa los conteos semanales.</p>
        <form className="mz-form" action="/produccion/silos/conciliacion/exportar"><label>Corte<input type="datetime-local" name="corte" defaultValue={corteCampo(new Date())} max={corteCampo(new Date())} required /></label><button className="boton">Descargar Excel</button></form></section>
      {error ? <div className="mensaje-error">{error.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : error.message}</div> : (
        <section className="mz-tarjeta"><div className="mz-tabla"><table><thead><tr><th>Silo</th><th className="num">Inicial</th><th className="num">Recepciones</th><th className="num">Ingresos de planta</th><th className="num">Consumo registrado</th><th className="num">Consumo estimado</th><th className="num">Despachos</th><th className="num">Ajustes</th><th className="num">Teórico</th><th className="num">Conteo físico</th><th className="num">Diferencia</th><th>Motivo y responsable</th></tr></thead>
          <tbody>{filas.map((x) => <tr key={x.silo_id}><td><strong>{x.silo}</strong>{x.virtual && <span className="mz-sello"> Virtual</span>}<small>{x.producto ?? 'Vacío'}</small></td><td className="num">{k(x.inicial_kg)}</td><td className="num">{s(x.recepciones_kg)}</td><td className="num">{s(x.ingresos_internos_kg)}</td><td className="num">{s(x.consumo_registrado_kg)}</td><td className="num">{s(x.consumo_estimado_kg)}</td><td className="num">{s(x.despachos_kg)}</td><td className="num">{s(x.ajustes_kg)}</td><td className="num"><strong>{k(x.teorico_kg)}</strong></td>
            {x.conteo ? <><td className="num">{k(x.conteo.fisico_kg)}<small>{fechaHoraBo(x.conteo.fecha)}</small></td><td className="num">{s(x.conteo.diferencia_kg)}<small>{pctN(x.conteo.diferencia_pct, 2)}</small></td><td>{x.conteo.motivo ?? 'Sin motivo'}<small>{[x.conteo.responsable, x.conteo.estado === 'por_aprobar' ? 'por aprobar' : x.conteo.aprobado_por ? `aprobó ${x.conteo.aprobado_por}` : null].filter(Boolean).join(' · ')}</small></td></>
              : <><td className="num">Sin conteo</td><td className="num">—</td><td className="mz-gris">Pendiente de conteo físico</td></>}</tr>)}</tbody></table></div>
          <p className="mz-gris">El teórico es el saldo al final del período; la diferencia usa el saldo que había en el momento del conteo. Total teórico: {kgN(filas.reduce((a, x) => a + Number(x.teorico_kg), 0), 0)}.</p></section>)}
      <TablaComprobada filas={Array.isArray(comp) ? (comp as SiloComprobado[]) : []} />
    </section></>);
}
