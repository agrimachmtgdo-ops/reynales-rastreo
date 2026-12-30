import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta } from '@/lib/tesoreria';
import { hoyLaPaz, nombreCuenta, num, type CuentaPropia } from '@/lib/erp';
import { bs, leerYoVl, MEDIOS_COBRO, MODALIDADES, sacosNota } from '@/lib/ventaLocal';
import { ComoFunciona, Encabezado, Resultado, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import Confirmar from '../../Confirmar';
import Condicional from '../../Condicional';
import BotonEnviar from '../../Envio';
import { cerrarCaja, cobrarNota } from '../acciones';
import '../ventaLocal.css';

export const dynamic = 'force-dynamic';

const RUTA = '/erp/ventas-locales/caja';

type Planta = { unidad_id: string; planta: string; caja_id: string | null; caja: string | null; activa: boolean };
type Nota = { id: string; codigo: string; fecha: string; cliente: string; documento: string | null; modalidad: string; sacos: number; total: number; vendedor: string | null; estado: string };
type Caja = {
  fecha: string; por_cobrar: number; por_cobrar_notas: number; cobrado: number; efectivo: number; qr: number; transferencia: number;
  credito: number; credito_notas: number; caja_id: string | null;
  cierre: { efectivo_sistema: number; contado: number; diferencia: number; motivo: string | null; estado: string; registrado_en?: string } | null;
};
type Cobrada = { id: string; codigo: string; cliente: string; total: number; cobro: { medio: string; cuenta: string | null; referencia: string | null } | null; cobrado_en: string | null };

/** Venta local › Caja del día (VL3, diseño Subframe 02): la contadora cobra las notas al contado y cierra la caja con el arqueo. */
export default async function PaginaCajaVentaLocal({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; planta?: string; fecha?: string }> }) {
  const { ok, error, planta: elegida, fecha: fechaPedida } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('vl_yo');
  if (eYo) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <h1>Caja del día</h1>
        <div className="mensaje-error">{mensajeLectura('las ventas locales', eYo)}</div>
      </section>
      </>
    );
  }
  const yo = leerYoVl(yoCrudo);
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo="Caja de ventas locales" /></>;
  const hoy = hoyLaPaz();
  const fecha = fechaPedida && /^\d{4}-\d{2}-\d{2}$/.test(fechaPedida) && fechaPedida <= hoy ? fechaPedida : hoy;
  const esHoy = fecha === hoy;
  const { data: pData } = await supabase.rpc('vl_plantas_lista');
  const plantas = ((pData ?? []) as Planta[]).filter((p) => p.activa);
  const planta = plantas.find((p) => p.unidad_id === elegida) ?? plantas[0];
  if (!planta) {
    return (
      <>
      <AvisoLectura />
        <Encabezado titulo="Caja de ventas locales" />
        <section className="erp-tarjeta"><p className="erp-vacio">Ninguna planta está habilitada para venta local. Configúrela en <Link href="/erp/ventas-locales/precios">Precios y plantas</Link>.</p></section>
      </>
    );
  }
  const volver = `${RUTA}?planta=${planta.unidad_id}${esHoy ? '' : `&fecha=${fecha}`}`;

  // Notas cobradas ese día: la base guarda la hora del cobro; se buscan las de la planta y se leen con su detalle.
  const inicio = new Date(`${fecha}T00:00:00-04:00`).toISOString();
  const fin = new Date(new Date(inicio).getTime() + 86400000).toISOString();
  const [cajaR, porCobrarR, cobradasR, cuentasR] = await Promise.all([
    supabase.rpc('vl_caja_dia', { p_unidad: planta.unidad_id, p_fecha: fecha }),
    completas((d, h) => supabase.rpc('vl_notas_lista', { p_unidad: planta.unidad_id, p_desde: null, p_hasta: null, p_estado: 'por_cobrar' })
      .order('fecha', { ascending: false }).order('codigo', { ascending: false }).range(d, h)),
    supabase.from('vl_notas').select('id').eq('unidad_id', planta.unidad_id).gte('cobrado_en', inicio).lt('cobrado_en', fin).order('cobrado_en'),
    yo.cobra ? supabase.rpc('erp_cuentas_propias') : Promise.resolve({ data: [] }),
  ]);
  const caja = cajaR.data as Caja | null;
  const porCobrar = (porCobrarR.data ?? []) as Nota[];
  const cobradas = (await Promise.all(((cobradasR.data ?? []) as { id: string }[]).slice(0, 60)
    .map(async ({ id }) => (await supabase.rpc('vl_nota_detalle', { p_id: id })).data as Cobrada | null)))
    .filter((x): x is Cobrada => x !== null);
  const bancos = ((cuentasR.data ?? []) as CuentaPropia[]).filter((c) => c.clase === 'banco' && c.moneda === 'BOB' && c.activa);
  const cierre = caja?.cierre ?? null;
  const efectivo = num(caja?.efectivo);

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Caja de ventas locales" ayuda={`${planta.planta} · ${fechaCorta(fecha)}${planta.caja ? ` · caja: ${planta.caja}` : ' · sin caja de ventas'}`}>
        <Link className="boton secundario" href={`/erp/ventas-locales?planta=${planta.unidad_id}`}>Notas</Link>
        <form method="get" className="vl-fecha">
          <input type="hidden" name="planta" value={planta.unidad_id} />
          <input type="date" name="fecha" defaultValue={fecha} max={hoy} aria-label="Día" />
          <button type="submit" className="boton secundario">Ver</button>
        </form>
      </Encabezado>
      <ComoFunciona>
        <p>La contadora cobra la nota al contado antes de cargar: en efectivo entra a la caja de ventas de la planta; por QR o transferencia, a la cuenta de banco en Bs con el número de operación. El cobro queda confirmado al registrarlo, sin otra firma.</p>
        <p>Al terminar el día cuenta el efectivo de la caja y cierra: si no cuadra con lo cobrado en efectivo, escribe el motivo. Un día cerrado no se reabre.</p>
        <p>Las notas a crédito no pasan por caja: se cobran en Cobros del ERP cuando el cliente paga.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      {plantas.length > 1 && (
        <div className="erp-filtros">
          <div className="segmento-estado">
            {plantas.map((p) => (
              <Link key={p.unidad_id} href={`${RUTA}?planta=${p.unidad_id}${esHoy ? '' : `&fecha=${fecha}`}`} aria-current={p.unidad_id === planta.unidad_id ? 'page' : undefined}>{p.planta}</Link>
            ))}
          </div>
        </div>
      )}

      <div className="vl-cifras">
        <div className="erp-tarjeta"><span>Por cobrar</span><strong>{bs(num(caja?.por_cobrar))}</strong><small>{num(caja?.por_cobrar_notas)} {num(caja?.por_cobrar_notas) === 1 ? 'nota' : 'notas'}</small></div>
        <div className="erp-tarjeta"><span>Cobrado {esHoy ? 'hoy' : 'ese día'}</span><strong>{bs(num(caja?.cobrado))}</strong><small>{cobradas.length} {cobradas.length === 1 ? 'nota' : 'notas'}</small></div>
        <div className="erp-tarjeta"><span>Efectivo en caja</span><strong>{bs(efectivo)}</strong><small>QR {bs(num(caja?.qr))} · transf. {bs(num(caja?.transferencia))}</small></div>
        <div className="erp-tarjeta"><span>Crédito del día</span><strong>{bs(num(caja?.credito))}</strong><small>{num(caja?.credito_notas)} {num(caja?.credito_notas) === 1 ? 'nota' : 'notas'} · no pasan por caja</small></div>
      </div>

      {!planta.caja_id && <p className="erp-nota-firma">✎ {planta.planta} no tiene caja de ventas: no se puede cobrar en efectivo. Créela en Cuentas y movimientos y asígnela en <Link href={`/erp/ventas-locales/precios?planta=${planta.unidad_id}`}>Precios y plantas</Link>.</p>}

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Por cobrar</h2><span className="ayuda">Cobre antes de cargar: hasta entonces almacén no la ve lista</span></div>
        {porCobrar.length === 0 ? <p className="erp-vacio">No hay notas al contado por cobrar.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Nota</th><th>Cliente</th><th>Entrega</th><th className="num">Sacos</th><th className="num">Total</th><th></th></tr></thead>
              <tbody>
                {porCobrar.map((n) => (
                  <tr key={n.id}>
                    <td><Link href={`/erp/ventas-locales?id=${n.id}`}><strong>{n.codigo}</strong></Link><span className="erp-secundario">{fechaCorta(n.fecha)}{n.vendedor ? ` · ${n.vendedor}` : ''}</span></td>
                    <td>{n.cliente}<span className="erp-secundario">{n.documento ?? 'Sin NIT o CI'}</span></td>
                    <td>{MODALIDADES[n.modalidad] ?? n.modalidad}</td>
                    <td className="num">{sacosNota(num(n.sacos))}</td>
                    <td className="num"><strong>{bs(num(n.total))}</strong></td>
                    <td>
                      {yo.cobra ? (
                        <form action={cobrarNota}>
                          <input type="hidden" name="id" value={n.id} /><input type="hidden" name="codigo" value={n.codigo} />
                          <input type="hidden" name="volver" value={volver} />
                          <Confirmar texto="Cobrar" claseBoton="boton boton-chico" titulo={`Cobrar ${n.codigo} · ${bs(num(n.total))}`} confirmar="Registrar cobro"
                            detalle={`${n.cliente}. El cobro queda confirmado y la nota pasa a almacén para cargar.`}>
                            <label className="erp-campo">Medio
                              <select name="medio" defaultValue={planta.caja_id ? 'efectivo' : 'qr'}>
                                {planta.caja_id && <option value="efectivo">Efectivo</option>}
                                <option value="qr">QR</option>
                                <option value="transferencia">Transferencia</option>
                              </select>
                            </label>
                            <Condicional campo="medio" valores={['qr', 'transferencia']}>
                              <label className="erp-campo">Cuenta donde entró
                                <select name="cuenta" required defaultValue="">
                                  <option value="">Elija…</option>
                                  {bancos.map((c) => <option key={c.id} value={c.id}>{nombreCuenta(c)}</option>)}
                                </select>
                              </label>
                              <label className="erp-campo">N° de operación<input name="referencia" required maxLength={60} /></label>
                            </Condicional>
                          </Confirmar>
                        </form>
                      ) : <span className="ayuda">Cobra la contadora</span>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Cobrado {esHoy ? 'hoy' : `el ${fechaCorta(fecha)}`}</h2></div>
        {cobradas.length === 0 ? <p className="erp-vacio">Todavía no hay cobros.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>Nota</th><th>Cliente</th><th>Medio</th><th>Hora</th><th className="num">Monto</th></tr></thead>
              <tbody>
                {cobradas.map((c) => (
                  <tr key={c.id}>
                    <td><Link href={`/erp/ventas-locales?id=${c.id}`}><strong>{c.codigo}</strong></Link></td>
                    <td>{c.cliente}</td>
                    <td>{c.cobro ? MEDIOS_COBRO[c.cobro.medio] ?? c.cobro.medio : '—'}{c.cobro?.referencia && c.cobro.medio !== 'efectivo' ? <span className="erp-secundario">{c.cobro.cuenta ?? ''} · op. {c.cobro.referencia}</span> : null}</td>
                    <td>{c.cobrado_en ? new Date(c.cobrado_en).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit' }) : '—'}</td>
                    <td className="num"><strong>{bs(num(c.total))}</strong></td>
                  </tr>
                ))}
              </tbody>
              <tfoot><tr><td colSpan={4}>Total cobrado</td><td className="num"><strong>{bs(num(caja?.cobrado))}</strong></td></tr></tfoot>
            </table>
          </div>
        )}
      </section>

      <section className="erp-tarjeta">
        <div className="erp-tarjeta-cabeza">
          <h2>Arqueo y cierre</h2>
          {cierre ? <Chip tono={cierre.estado === 'cuadra' ? 'ok' : 'error'}>{cierre.estado === 'cuadra' ? 'Cerrada · cuadra' : 'Cerrada · con diferencia'}</Chip> : <Chip tono="espera">Abierta</Chip>}
        </div>
        {cierre ? (
          <dl className="vl-datos">
            <div><dt>Efectivo según sistema</dt><dd>{bs(num(cierre.efectivo_sistema))}</dd></div>
            <div><dt>Efectivo contado</dt><dd>{bs(num(cierre.contado))}</dd></div>
            <div><dt>Diferencia</dt><dd>{bs(num(cierre.diferencia))}</dd></div>
            {cierre.motivo && <div><dt>Motivo</dt><dd>{cierre.motivo}</dd></div>}
          </dl>
        ) : yo.cobra ? (
          <form action={cerrarCaja} className="erp-rejilla">
            <input type="hidden" name="unidad" value={planta.unidad_id} /><input type="hidden" name="fecha" value={fecha} />
            <input type="hidden" name="volver" value={volver} />
            <div className="erp-campo"><span>Efectivo según sistema</span><strong>{bs(efectivo)}</strong></div>
            <label className="erp-campo">Efectivo contado, Bs<input name="contado" required inputMode="decimal" /></label>
            <label className="erp-campo ancho">Motivo de la diferencia <span className="erp-obligatorio">si no cuadra</span><input name="motivo" maxLength={300} /></label>
            <div className="erp-campo"><span>&nbsp;</span><BotonEnviar texto="Cerrar caja del día" /></div>
          </form>
        ) : <p className="ayuda">La caja la cierra la contadora.</p>}
      </section>
    </>
  );
}
