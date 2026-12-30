import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaHoraBo } from '@/lib/fechas';
import { CASOS, contiene, kgTexto, type Vinculo } from '@/lib/existencias';
import { ComoFunciona, Encabezado, FaltaMigracion } from '../../erp/Pestanas';
import { Chip } from '../../erp/Controles';

export const dynamic = 'force-dynamic';
const TITULO = 'Vínculos por revisar';

/** Calidad y Almacenes › Vínculos: kilos que la trazabilidad no puede unir. Se señalan; nada se corrige solo. */
export default async function PaginaVinculos({ searchParams }: { searchParams: Promise<{ q?: string; caso?: string }> }) {
  const sinAcceso = await avisoSinAcceso('/existencias/vinculos');
  if (sinAcceso) return sinAcceso;
  const enConteo = await avisoConteoAbierto(TITULO);
  if (enConteo) return enConteo;
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('exi_vinculos');
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const todos = (data ?? []) as Vinculo[];
  const filas = todos.filter((v) => (!q.caso || v.caso === q.caso) && contiene(q.q, v.referencia, v.detalle));
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Últimos 90 días: cargas sin lote, reservas sin respaldo y saldos por revisar.">
        <Link className="boton secundario erp-boton-link" href="/produccion/trazabilidad">Trazabilidad</Link>
      </Encabezado>
      <ComoFunciona><p>Cada fila muestra el dato original. Se corrige en la misión o en el lote; al corregirlo, sale de esta lista.</p></ComoFunciona>
      <form className="erp-filtros-cartera" action="/existencias/vinculos" role="search">
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Misión, placa o lote" aria-label="Misión, placa o lote" />
        <label>Ver<select name="caso" defaultValue={q.caso ?? ''}><option value="">Todos</option>{Object.entries(CASOS).map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">{todos.length ? 'Nada con ese filtro.' : 'Todas las cargas tienen su lote y los saldos coinciden.'}</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Caso</th><th>Misión o lote</th><th>Detalle</th><th className="num">Cantidad</th></tr></thead>
            <tbody>{filas.map((v, i) => (
              <tr key={i}><td>{fechaHoraBo(v.fecha)}</td><td><Chip tono="espera">{CASOS[v.caso] ?? v.caso}</Chip></td>
                <td>{v.mision_id ? <Link href={`/misiones/${v.mision_id}`}>{v.referencia}</Link> : v.lote_id ? <Link href={`/lotes/${v.lote_id}`}>{v.referencia}</Link> : v.referencia}</td>
                <td>{v.detalle}</td><td className="num">{v.kg == null ? 'Sin peso' : kgTexto(v.kg)}</td></tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
