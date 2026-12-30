import { randomUUID } from 'node:crypto';
import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoConteoAbierto, avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaHoraBo } from '@/lib/fechas';
import { cantidad, contiene, enUnidades, nombreUnidad, type Politica, type Reserva, type RevisionProteccion as Revision } from '@/lib/existencias';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado } from '../../erp/Pestanas';
import { Chip } from '../../erp/Controles';
import Confirmar from '../../erp/Confirmar';
import { guardarControl, liberarReserva, reabrirReserva } from '../acciones';
import { consultarPermisos } from '@/lib/permisosServidor';
import RevisionProteccion from './RevisionProteccion';

export const dynamic = 'force-dynamic';
const TITULO = 'Reservas';
const VISTAS = [['activa', 'Activas'], ['consumida', 'Cargadas'], ['liberada', 'Liberadas'], ['todas', 'Todas']];
const ESTADO = { activa: ['espera', 'Activa'], consumida: ['ok', 'Cargada'], liberada: ['neutral', 'Liberada'] } as const;

/** Calidad y Almacenes › Reservas: qué lote está apartado para qué venta. */
export default async function PaginaReservas({ searchParams }: { searchParams: Promise<{ q?: string; ver?: string; ok?: string; error?: string }> }) {
  const sinAcceso = await avisoSinAcceso('/existencias/reservas');
  if (sinAcceso) return sinAcceso;
  const enConteo = await avisoConteoAbierto(TITULO);
  if (enConteo) return enConteo;
  const q = await searchParams;
  const ver = VISTAS.some(([v]) => v === q.ver) ? q.ver! : 'activa';
  const supabase = await crearClienteServidor();
  const [{ data, error }, pol, revision, aparta, { data: permisos }] = await Promise.all([supabase.rpc('exi_reservas_lista', { p_estado: ver === 'todas' ? null : ver }), supabase.rpc('exi_politica_ver'),
    // Una base sin 20280821000100 no las tiene: no se muestra la revisión ni se ofrece reabrir.
    supabase.rpc('exi_proteccion_revisar'), supabase.rpc('exi_puede_reservar', { p_cliente: null }), consultarPermisos(supabase)]);
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const filas = ((data ?? []) as Reserva[]).filter((r) => contiene(q.q, r.venta, r.cliente, r.lote, r.producto));
  const politica = pol.data as Politica | null;
  const revisado = revision.error ? null : (revision.data as Revision | null);
  const reabre = !revision.error && (aparta.data === true || permisos.perfiles.includes('comercial')); // Comercial, solo en sus clientes: lo decide la base.
  const protege = politica?.proteger_reservas === true;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Producto liberado y apartado para una venta.">
        <Link className="boton secundario erp-boton-link" href="/existencias/compromisos">Compromisos por fecha</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Una reserva termina cuando se carga completa o cuando se libera. Cancelar o cerrar la venta libera solo lo que no se cargó.</p>
        <p>Si se quita una carga de una venta cerrada, sus kilos vuelven a disponible y la reserva no revive. Para volver a apartarlos, gerencia reabre el pedido y después se reabre la reserva, con motivo.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      <div className="erp-aviso exi-proteccion" role="status">
        <span>{protege ? 'No se puede cargar lo reservado para otra venta.' : 'Se puede cargar lo reservado para otra venta: el sistema solo deja un aviso.'}</span>
        {politica?.puede ? (
          <form action={guardarControl}><input type="hidden" name="control" value="reservas" /><input type="hidden" name="valor" value={protege ? 'no' : 'si'} /><input type="hidden" name="volver" value="/existencias/reservas" />
            <Confirmar texto={protege ? 'Quitar la protección' : 'Proteger las reservas'} titulo={protege ? 'Quitar la protección de reservas' : 'Proteger las reservas'} confirmar={protege ? 'Quitar' : 'Proteger'}
              detalle={protege ? 'Almacén podrá cargar lo reservado para otra venta y quedará un aviso.' : 'Almacén no podrá cargar un lote reservado para otra venta hasta liberar esa reserva.'} /></form>) : null}
      </div>
      {revisado ? <RevisionProteccion r={revisado} /> : null}
      <form className="erp-filtros-cartera" action="/existencias/reservas" role="search">
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Venta, cliente, lote o producto" aria-label="Venta, cliente, lote o producto" />
        <label>Ver<select name="ver" defaultValue={ver}>{VISTAS.map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">{ver === 'activa' && !q.q ? 'No hay reservas activas. Se crean en Compromisos por fecha.' : 'No hay reservas con ese filtro.'}</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>N°</th><th>Venta</th><th>Lote</th><th className="num">Reservado</th><th className="num">Cargado</th><th className="num">Por cargar</th><th>Estado</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>{filas.map((r) => {
              const [tono, texto] = ESTADO[r.estado];
              return (
                <tr key={r.id}>
                  <td>R-{r.numero}<span className="erp-secundario">{fechaHoraBo(r.registrado_en)}</span></td>
                  <td>{r.pedido_id ? <Link href={`/pedidos/${r.pedido_id}`}>{r.venta}</Link> : r.venta}<span className="erp-secundario">{[r.cliente, r.envio ? `Envío ${r.envio}` : null, r.planta].filter(Boolean).join(' · ')}</span></td>
                  <td><Link href={`/lotes/${r.lote_id}`}>{r.lote}</Link><span className="erp-secundario">{r.producto}</span></td>
                  <td className="num">{cantidad(r.presentacion, r.kg)}</td><td className="num">{Number(r.consumido_kg) ? cantidad(r.presentacion, r.consumido_kg) : '—'}</td>
                  <td className="num"><strong>{Number(r.pendiente_kg) ? cantidad(r.presentacion, r.pendiente_kg) : '—'}</strong></td>
                  <td><Chip tono={tono}>{texto}</Chip>{r.sin_respaldo ? <> <Chip tono="error">Lote sin saldo suficiente</Chip></> : null}
                    {Number(r.liberado_kg) ? <span className="erp-secundario">{cantidad(r.presentacion, r.liberado_kg)} liberados{r.motivo ? `: ${r.motivo}` : ''}</span> : null}{r.registro ? <span className="erp-secundario">Reservó {r.registro}</span> : null}</td>
                  <td>{r.puede ? (
                    <form action={liberarReserva}><input type="hidden" name="id" value={r.id} /><input type="hidden" name="volver" value="/existencias/reservas" />
                      <Confirmar texto="Liberar" motivo titulo={`Liberar la reserva R-${r.numero}`} confirmar="Liberar" detalle="Vuelve a disponible para otras ventas.">
                        <label className="erp-campo">Cantidad ({nombreUnidad(r.presentacion)})<input name="cantidad" inputMode="decimal" required defaultValue={enUnidades(r.presentacion, r.pendiente_kg)} /></label></Confirmar></form>) : null}
                    {reabre && r.pedido_id && !r.venta_cerrada && enUnidades(r.presentacion, r.liberado_kg) > 0 ? (
                      <form action={reabrirReserva}><input type="hidden" name="id" value={r.id} /><input type="hidden" name="uid" value={randomUUID()} /><input type="hidden" name="volver" value="/existencias/reservas" />
                        <Confirmar texto="Reabrir" motivo titulo={`Reabrir la reserva R-${r.numero}`} confirmar="Reabrir" detalle="Vuelve a apartar lo liberado, hasta donde alcancen el lote y el pedido. Explique el motivo en al menos 10 letras.">
                          <label className="erp-campo">Cantidad ({nombreUnidad(r.presentacion)})<input name="cantidad" inputMode="decimal" required defaultValue={enUnidades(r.presentacion, r.liberado_kg)} /></label></Confirmar></form>) : null}</td>
                </tr>
              );
            })}</tbody>
          </table></div>
        )}
      </section>
    </>
  );
}
