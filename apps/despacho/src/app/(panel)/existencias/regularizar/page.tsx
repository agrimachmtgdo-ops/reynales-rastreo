import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { PRESENTACIONES } from '@/lib/lotes';
import { BANDEJA, bandeja, cantidad, contiene, type CasoBandeja, type Compromiso, type Reserva } from '@/lib/existencias';
import { ComoFunciona, Encabezado, FaltaMigracion } from '../../erp/Pestanas';
import { Chip } from '../../erp/Controles';

export const dynamic = 'force-dynamic';
const TITULO = 'Reservas por regularizar';
const URGE: CasoBandeja[] = ['insuficiente', 'por_producir', 'vencida', 'cerrada'];

/** Calidad y Almacenes › Por regularizar: qué falta para que cada venta vigente quede reservada. */
export default async function PaginaRegularizar({ searchParams }: { searchParams: Promise<{ q?: string; caso?: string }> }) {
  const sinAcceso = await avisoSinAcceso('/existencias/regularizar');
  if (sinAcceso) return sinAcceso;
  const enConteo = await avisoConteoAbierto(TITULO);
  if (enConteo) return enConteo;
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const [com, res] = await Promise.all([supabase.rpc('exi_compromisos'), supabase.rpc('exi_reservas_lista', { p_estado: 'activa' })]);
  const error = com.error ?? res.error;
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const todas = bandeja((com.data ?? []) as Compromiso[], (res.data ?? []) as Reserva[], hoyLaPaz()).filter((f) => contiene(q.q, f.venta, f.cliente, f.producto));
  const caso = q.caso && q.caso in BANDEJA ? (q.caso as CasoBandeja) : null;
  const filas = todas.filter((f) => !caso || f.caso === caso);
  const enlace = (c: string | null) => `/existencias/regularizar${c || q.q ? `?${new URLSearchParams({ ...(c ? { caso: c } : {}), ...(q.q ? { q: q.q } : {}) })}` : ''}`;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Ventas vigentes sin reserva completa y reservas que ya no corresponden.">
        <Link className="boton secundario erp-boton-link" href="/existencias/compromisos">Reservar</Link>
        <Link className="boton secundario erp-boton-link" href="/existencias/reservas">Liberar reservas</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Una venta puede estar en más de un caso: por eso las cantidades de los casos no se suman.</p>
        <p>Falta liberar: está en planta y espera a Calidad. Falta producir: no está en planta. Lo disponible y lo retenido se reparten por fecha de carga.</p>
      </ComoFunciona>
      <nav className="exi-casos" aria-label="Casos">
        <Link href={enlace(null)} aria-current={caso ? undefined : 'page'}>Todos <strong>{todas.length}</strong></Link>
        {(Object.keys(BANDEJA) as CasoBandeja[]).map((c) => <Link key={c} href={enlace(c)} aria-current={caso === c ? 'page' : undefined}>{BANDEJA[c]} <strong>{todas.filter((f) => f.caso === c).length}</strong></Link>)}
      </nav>
      <form className="erp-filtros-cartera" action="/existencias/regularizar" role="search">
        {caso ? <input type="hidden" name="caso" value={caso} /> : null}
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Venta, cliente o producto" aria-label="Venta, cliente o producto" />
        <button className="boton secundario boton-chico">Buscar</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">{caso || q.q ? 'Nada con ese filtro.' : 'Todas las ventas vigentes tienen su reserva completa.'}</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Caso</th><th>Fecha</th><th>Venta</th><th>Producto</th><th className="num">Cantidad</th><th>Detalle</th></tr></thead>
            <tbody>{filas.map((f) => (
              <tr key={f.clave}>
                <td><Chip tono={URGE.includes(f.caso) ? 'error' : 'espera'}>{BANDEJA[f.caso]}</Chip></td>
                <td>{f.fecha ? fechaBo(f.fecha) : '—'}</td>
                <td>{f.ruta ? <Link href={f.ruta}>{f.venta}</Link> : f.venta}<span className="erp-secundario">{f.cliente ?? ''}</span></td>
                <td>{f.producto}<span className="erp-secundario">{f.presentacion ? PRESENTACIONES.find((p) => p.id === f.presentacion)?.nombre : 'Presentación sin definir'}</span></td>
                <td className="num"><strong>{cantidad(f.presentacion, f.kg)}</strong></td><td>{f.detalle}</td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
