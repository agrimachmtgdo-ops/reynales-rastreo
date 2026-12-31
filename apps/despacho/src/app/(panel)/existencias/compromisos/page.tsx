import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { PRESENTACIONES } from '@/lib/lotes';
import { cantidad, contiene, enUnidades, kgTexto, lotesPara, nombreUnidad, type Compromiso, type Existencia } from '@/lib/existencias';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado } from '../../erp/Pestanas';
import { Chip } from '../../erp/Controles';
import Confirmar from '../../erp/Confirmar';
import { reservar } from '../acciones';

export const dynamic = 'force-dynamic';
const TITULO = 'Compromisos por fecha';

/** Planificación › Compromisos: lo vendido por cargar, lo reservado y lo que falta producir o liberar. */
export default async function PaginaCompromisos({ searchParams }: { searchParams: Promise<{ q?: string; ok?: string; error?: string }> }) {
  const sinAcceso = await avisoSinAcceso('/existencias/compromisos');
  if (sinAcceso) return sinAcceso;
  const enConteo = await avisoConteoAbierto(TITULO);
  if (enConteo) return enConteo;
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data, error }, exi, { data: productos }, { data: unidades }] = await Promise.all([
    supabase.rpc('exi_compromisos'), supabase.rpc('exi_existencias'), supabase.from('productos').select('id, producto_base_id'),
    supabase.from('unidades_negocio').select('id, nombre').eq('activa', true).order('orden'),
  ]);
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const todos = (data ?? []) as Compromiso[];
  const filas = todos.filter((c) => contiene(q.q, c.venta, c.cliente, c.producto));
  const existencias = (exi.data ?? []) as Existencia[];
  const base = new Map(((productos ?? []) as { id: string; producto_base_id: string | null }[]).map((p) => [p.id, p.producto_base_id]));
  const suma = (k: 'por_reservar_kg' | 'reservado_kg' | 'faltante_kg') => filas.reduce((t, c) => t + Number(c[k]), 0);
  const hoy = hoyLaPaz();
  const volver = q.q ? `/existencias/compromisos?q=${encodeURIComponent(q.q)}` : '/existencias/compromisos';
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Pedidos y notas de venta por cargar, y lo que falta para cumplirlos.">
        <Link className="boton secundario erp-boton-link" href="/existencias/reservas">Reservas</Link>
        <Link className="boton secundario erp-boton-link" href="/programa">Programa de envíos</Link>
      </Encabezado>
      <ComoFunciona>
        <p>La fecha es la próxima carga planificada o, si no hay, el plazo de entrega. Lo disponible se reparte en ese orden: el faltante es lo que hay que producir o liberar.</p>
        <p>Al reservar sin elegir lote se toma primero el que vence antes. Si no alcanza, reserva lo que hay e informa el faltante.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      <section className="erp-cifras" aria-label="Resumen">
        <div className="erp-cifra"><span>Reservado</span><strong>{kgTexto(suma('reservado_kg'))}</strong></div>
        <div className="erp-cifra"><span>Por reservar</span><strong>{kgTexto(suma('por_reservar_kg'))}</strong></div>
        <div className={`erp-cifra${suma('faltante_kg') > 0 ? ' alerta' : ''}`}><span>Falta producir o liberar</span><strong>{kgTexto(suma('faltante_kg'))}</strong></div>
      </section>
      <form className="erp-filtros-cartera" action="/existencias/compromisos" role="search">
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Pedido, cliente o producto" aria-label="Pedido, cliente o producto" />
        <button className="boton secundario boton-chico">Buscar</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">{todos.length ? 'No hay ventas con esa búsqueda.' : 'No hay ventas por cargar.'}</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Venta</th><th>Producto</th><th className="num">Vendido</th><th className="num">Cargado</th><th className="num">Reservado</th><th className="num">Por reservar</th><th className="num">Falta</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>{filas.map((c) => {
              const lotes = lotesPara(c, existencias, base);
              const sugerida = Math.min(Number(c.por_reservar_kg), Number(c.disponible_kg));
              return (
                <tr key={c.linea_id ?? c.id}>
                  <td>{fechaBo(c.fecha)}{c.fecha < hoy ? <span className="erp-secundario"><Chip tono="error">Atrasado</Chip></span> : null}</td>
                  <td><Link href={c.tipo === 'pedido' ? `/pedidos/${c.id}` : '/erp/ventas-locales/carga'}>{c.venta}</Link>{c.prioridad !== 'normal' ? <> <Chip tono="espera">{c.prioridad === 'urgente' ? 'Urgente' : 'Alta'}</Chip></> : null}<span className="erp-secundario">{c.cliente ?? 'Cliente ocasional'}</span></td>
                  <td>{c.producto}<span className="erp-secundario">{c.presentacion ? PRESENTACIONES.find((p) => p.id === c.presentacion)?.nombre : 'Presentación sin definir'}</span>{c.producto_id ? null : <span className="erp-secundario">Sin producto del catálogo</span>}</td>
                  <td className="num">{cantidad(c.presentacion, c.tope_kg)}</td><td className="num">{Number(c.cargado_kg) ? cantidad(c.presentacion, c.cargado_kg) : '—'}</td>
                  <td className="num">{Number(c.reservado_kg) ? cantidad(c.presentacion, c.reservado_kg) : '—'}</td><td className="num"><strong>{Number(c.por_reservar_kg) ? cantidad(c.presentacion, c.por_reservar_kg) : '—'}</strong></td>
                  <td className="num">{Number(c.faltante_kg) > 0 ? <strong className="erp-texto-peligro">{cantidad(c.presentacion, c.faltante_kg)}</strong> : '—'}{Number(c.faltante_kg) > 0 && Number(c.retenido_kg) > 0 ? <span className="erp-secundario">Hay {cantidad(c.presentacion, c.retenido_kg)} por liberar</span> : null}</td>
                  <td>{!c.puede || !c.producto_id || Number(c.por_reservar_kg) <= 0 || Number(c.disponible_kg) <= 0 ? null : (
                    <form action={reservar}><input type="hidden" name={c.tipo === 'pedido' ? 'pedido' : 'linea'} value={c.linea_id ?? c.id} /><input type="hidden" name="volver" value={volver} /><input type="hidden" name="uid" value={randomUUID()} />
                      <Confirmar texto="Reservar" titulo={`Reservar para ${c.venta}`} confirmar="Reservar" detalle={`${c.producto}. Disponible: ${cantidad(c.presentacion, c.disponible_kg)}.`}>
                        {c.presentacion ? null : <label className="erp-campo">Presentación<select name="presentacion" required defaultValue=""><option value="" disabled>Elija…</option>{PRESENTACIONES.filter((p) => lotes.some((l) => l.presentacion === p.id)).map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>}
                        <label className="erp-campo">Cantidad {c.presentacion ? `(${nombreUnidad(c.presentacion)})` : '(sacos o big bags; kg si es granel)'}<input name="cantidad" inputMode="decimal" required defaultValue={c.presentacion ? enUnidades(c.presentacion, sugerida) : ''} /></label>
                        <label className="erp-campo">Lote<select name="lote" defaultValue=""><option value="">El que vence antes</option>{lotes.map((l) => <option key={l.lote_id} value={l.lote_id}>{l.codigo} · {cantidad(l.presentacion, l.disponible_kg)}{l.vence ? ` · vence ${fechaBo(l.vence)}` : ''}</option>)}</select></label>
                        {c.tipo === 'pedido' && (unidades ?? []).length > 0 ? <label className="erp-campo">Planta<select name="unidad" defaultValue=""><option value="">Sin definir</option>{(unidades ?? []).map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label> : null}
                      </Confirmar></form>)}</td>
                </tr>
              );
            })}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
