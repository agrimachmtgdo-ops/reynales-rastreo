import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { volverSeguro } from '@/lib/carteras';
import { completasRpc } from '@/lib/paginar';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { estadoPago, MEDIOS, leerYo, nombreCuenta, num, type CuentaPropia } from '@/lib/erp';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import { sumaPorMoneda } from '../totales';
import FormularioPago, { type DocumentoPago, type PagoEnTramite, type SaldoTercero, type TerceroPago } from './FormularioPago';
import { avisosPago, enMinuscula, NIVELES, type AnticipoPendiente, type DocPago, type OpcionesCompra } from '@/lib/controlDocumental';
import { anularPago, asignarRegularizacion, marcarPagado, marcarUrgente, registrarPago } from '../acciones';

export const dynamic = 'force-dynamic';

type Pago = {
  id: string; numero: number; tipo: string; tercero_id: string; tercero: string; beneficiario: string; origen_tipo: string | null; origen_id: string | null; fecha: string;
  moneda: 'BOB' | 'USD'; monto: number; medio: string; nota: string | null; estado: string; registrado_por: string;
  aprobado_por: string | null; cuenta: string | null; referencia: string | null; motivo: string | null; puedo_aprobar: boolean; puedo_pagar: boolean;
};
type Fase3 = { id: string; urgente: boolean; urgente_motivo: string | null; propuesta_id: string | null; propuesta_numero: number | null; propuesta_estado: string | null; cuenta_salida: string | null; firmable: boolean };

const FILTROS = [['', 'Todos'], ['registrado', 'Por aprobar'], ['aprobado', 'Por pagar'], ['pagado', 'Pagados']] as const;
const ORIGEN: Record<string, string> = { soya: 'Soya', compra: 'Compra', flete: 'Fletes', estiba: 'Estiba', apertura: 'Saldo inicial' };

/** ERP › Anticipos y pagos: se registran, se aprueban en dos niveles y solo al marcarse pagados bajan la deuda. */
export default async function PaginaPagos({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; estado?: string; nuevo?: string; tercero?: string; tipo?: string; moneda?: string; volver?: string }> }) {
  const { ok, error, estado, nuevo, tercero, tipo, moneda, volver: pedido } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo="Anticipos y pagos" /></>;
  const yo = leerYo(yoCrudo);
  if (!yo.registra) return <><AvisoLectura /><SinAcceso titulo="Anticipos y pagos" /></>;
  const registra = yo.registra || yo.fletes;
  const [{ data }, ters, lotes, compras, fletes, estiba, f3, ctas, f2, dc, opc] = await Promise.all([
    completasRpc(supabase, 'erp_pagos_lista', { p_estado: nuevo === '1' ? null : estado || null }),
    registra ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
    registra ? supabase.rpc('erp_soya_lotes') : Promise.resolve({ data: [] }),
    registra ? completasRpc(supabase, 'erp_compras_lista', { p_estado: 'recibida' }) : Promise.resolve({ data: [] }),
    registra ? completasRpc(supabase, 'erp_fletes_lista') : Promise.resolve({ data: [] }),
    yo.registra ? completasRpc(supabase, 'erp_estiba_lista') : Promise.resolve({ data: [] }),
    completasRpc(supabase, 'erp_pagos_fase3', {}, { orden: [] }),
    yo.paga ? supabase.rpc('erp_cuentas_propias') : Promise.resolve({ data: [] }),
    registra ? supabase.rpc('fin_apertura_por_pagar') : Promise.resolve({ data: null, error: null }),
    nuevo === '1' ? Promise.resolve({ data: [] }) : completasRpc(supabase, 'erp_pagos_documental', {}, { orden: [] }), nuevo === '1' ? Promise.resolve({ data: null }) : supabase.rpc('erp_compra_opciones'),
  ]);
  const pagos = (data ?? []) as Pago[];
  const pagadoDe = (id: string) => pagos.filter((p) => p.origen_id === id && p.estado === 'pagado').reduce((a, p) => a + num(p.monto), 0);
  // Fase 3: urgente, propuesta y cuenta de salida. Sin su migración, la pantalla sigue como en la fase 1.
  const fase3 = !f3.error;
  const extra = new Map(((f3.data ?? []) as Fase3[]).map((x) => [x.id, x]));
  // Control documental: sin su migración, la pantalla queda como antes.
  const documental = new Map(((dc.data ?? []) as DocPago[]).map((x) => [x.id, x]));
  const usuarios = (opc.data as OpcionesCompra | null)?.usuarios ?? [];
  const cuentas = ((ctas.data ?? []) as CuentaPropia[]).filter((c) => c.activa && c.fondo_fijo === null);
  type Doc = { id: string; numero: number; estado: string; tercero_id: string; proveedor?: string; transportista?: string; cuadrilla?: string;
    producto?: string; fecha?: string; camiones?: number; viajes?: number; cargas?: number; moneda?: string; monto?: number; total?: number; pagado?: number };
  const mon = (m?: string): 'BOB' | 'USD' => (m === 'USD' ? 'USD' : 'BOB');
  const inicial = (f2.error ? null : f2.data) as { apertura: { id: string; tercero_id: string; documento: string; fecha: string; moneda: string; total: number }[]; aplicados: Record<string, number> } | null;
  const documentos: DocumentoPago[] = ([
    ...((lotes.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobado').map((d) => ({
      valor: `soya|${d.id}`, origen: 'soya' as const, id: d.id, tercero_id: d.tercero_id, titulo: `Soya L-${d.numero}`,
      detalle: `${d.producto ?? 'Soya'} · ${num(d.camiones)} camiones`, moneda: mon(d.moneda), monto: num(d.monto), pagado: num(d.pagado) })),
    ...((compras.data ?? []) as Doc[]).map((d) => ({
      valor: `compra|${d.id}`, origen: 'compra' as const, id: d.id, tercero_id: d.tercero_id, titulo: `Compra ${d.numero}`,
      detalle: d.fecha ? `Recibida · ${fechaCorta(d.fecha)}` : 'Recibida', moneda: mon(d.moneda), monto: num(d.total), pagado: num(d.pagado) })),
    // Fletes y estiba no traen lo pagado en su lista: se toma de los pagos ya marcados como pagados.
    ...((fletes.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobada').map((d) => ({
      valor: `flete|${d.id}`, origen: 'flete' as const, id: d.id, tercero_id: d.tercero_id, titulo: `Fletes F-${d.numero}`,
      detalle: `${num(d.viajes)} viajes`, moneda: 'BOB' as const, monto: num(d.total), pagado: pagadoDe(d.id) })),
    ...((estiba.data ?? []) as Doc[]).filter((d) => d.estado === 'aprobada').map((d) => ({
      valor: `estiba|${d.id}`, origen: 'estiba' as const, id: d.id, tercero_id: d.tercero_id, titulo: `Estiba E-${d.numero}`,
      detalle: `${d.cuadrilla ?? 'Cuadrilla'} · ${num(d.cargas)} cargas`, moneda: 'BOB' as const, monto: num(d.total), pagado: pagadoDe(d.id) })),
    ...(inicial?.apertura ?? []).map((d) => ({
      valor: `apertura|${d.id}`, origen: 'apertura' as const, id: d.id, tercero_id: d.tercero_id, titulo: d.documento,
      detalle: `Saldo inicial · ${fechaCorta(d.fecha)}`, moneda: mon(d.moneda), monto: num(d.total), pagado: pagadoDe(d.id) })),
    // Un anticipo aplicado a un documento ya baja lo que falta pagar.
  ] as DocumentoPago[]).map((d) => ({ ...d, pagado: d.pagado + num(inicial?.aplicados[d.id]) }));
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

  const terceros = (ters.data ?? []) as TerceroPago[];

  if (nuevo === '1' && registra) {
    // Datos del formulario v3: saldo de cada tercero, pagos en trámite, documentos con lo pagado y tipo de cambio.
    const [sal, tcr, ant] = await Promise.all([supabase.rpc('erp_saldos'), supabase.rpc('tipo_cambio_usd'), supabase.rpc('erp_anticipos_pendientes')]);
    const saldos: Record<string, SaldoTercero> = {};
    for (const x of (sal.data ?? []) as { tercero_id: string; saldo_bob: number; saldo_usd: number }[]) {
      saldos[x.tercero_id] = { BOB: num(x.saldo_bob), USD: num(x.saldo_usd) };
    }
    const enTramite: PagoEnTramite[] = pagos.filter((p) => p.tipo === 'pago' && ['registrado', 'aprobado'].includes(p.estado))
      .map((p) => ({ tercero_id: p.tercero_id, moneda: p.moneda, monto: num(p.monto), origen_id: p.origen_id }));
    const tc = num(tcr.data) > 0 ? num(tcr.data) : null;
    const volver = volverSeguro(pedido, '/erp/pagos');
    return (
      <>
      <AvisoLectura />
      <FormularioPago action={registrarPago} terceros={terceros} documentos={documentos} saldos={saldos}
        enTramite={enTramite} anticipos={(ant.data ?? []) as AnticipoPendiente[]} tc={tc} cargo={yo.cargo} hoy={hoy}
        inicial={{ tercero, tipo, moneda }} volver={volver} origen={/^\/erp(\?|$|\/proveedores)/.test(volver) ? 'Cuentas por pagar' : 'Pagos y anticipos'} />
      </>
    );
  }

  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Pagos y anticipos" ayuda="Se registran, se aprueban y bajan la deuda solo cuando se marcan como pagados.">
        {registra && <Link href="/erp/pagos?nuevo=1&tipo=anticipo" className="boton secundario erp-boton-link">Registrar anticipo</Link>}
        {registra && <Link href="/erp/pagos?nuevo=1" className="boton erp-boton-link">Registrar pago</Link>}
      </Encabezado>
      <ComoFunciona>
        <p>Un anticipo deja saldo a favor; un pago no puede pasar lo que se debe. Hasta Bs 20.000 aprueba el Jefe administrativo financiero; desde Bs 20.000, el Gerente General. Nadie aprueba lo que registró.</p>
        <p>Los pagos se firman en la <Link href="/erp/propuestas">propuesta del día de pagos</Link>. El que no puede esperar se marca como urgente, con su motivo, y lleva las mismas firmas.</p>
        <p>Desde Bs 50.000 se paga por banco. El pago lo hacen el Gerente General o el Jefe administrativo financiero: eligen la cuenta de la que sale el dinero y anotan la referencia.</p>
      </ComoFunciona>
      <Resultado ok={ok} error={error} />

      <div className="erp-filtros">
        <nav className="segmento-estado" aria-label="Filtrar por estado">
          {FILTROS.map(([k, v]) => (
            <Link key={k} href={k ? `/erp/pagos?estado=${k}` : '/erp/pagos'} aria-current={(estado ?? '') === k ? 'page' : undefined}>{v}</Link>
          ))}
        </nav>
      </div>

      <section className="erp-tarjeta erp-tarjeta-tabla">
        {pagos.length === 0 ? <p className="erp-vacio">No hay anticipos ni pagos con ese filtro.</p> : (
          <div className="erp-tabla-envoltura">
            <table className="erp-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>A quién</th><th>Concepto</th><th className="num">Monto</th><th>Estado</th><th className="num"><span className="sr-only">Acciones</span></th></tr></thead>
              <tbody>
                {pagos.map((p) => {
                  const codigo = `${p.tipo === 'anticipo' ? 'A' : 'P'}-${p.numero}`;
                  const puedeAnular = ['registrado', 'aprobado'].includes(p.estado) && (yo.registra || p.puedo_pagar);
                  const x = extra.get(p.id);
                  const doc = documental.get(p.id);
                  const firmable = !fase3 || !!x?.firmable;
                  const puedeUrgente = fase3 && p.estado === 'registrado' && yo.registra && !x?.urgente && x?.propuesta_estado !== 'presentada';
                  const puedeExceptuar = yo.cargo === 'gerente_general' && doc?.nivel === 'condicionado' && !doc.autorizada;
                  const salidas = cuentas.filter((c) => c.moneda === p.moneda && (p.medio === 'efectivo' ? c.clase === 'caja' : c.clase === 'banco'));
                  return (
                    <tr key={p.id}>
                      <td><strong>{codigo}</strong></td>
                      <td>{fechaCorta(p.fecha)}</td>
                      <td>{p.tercero}{p.beneficiario !== p.tercero ? <span className="erp-secundario">Se entrega a {p.beneficiario}</span> : null}</td>
                      <td>{p.tipo === 'anticipo' ? 'Anticipo' : 'Pago'}{p.origen_tipo ? ` de ${ORIGEN[p.origen_tipo]}` : ''} · {MEDIOS[p.medio] ?? p.medio}
                        {p.cuenta ? <span className="erp-secundario">{p.cuenta}</span> : null}
                        {x?.cuenta_salida ? <span className="erp-secundario">Salió de {x.cuenta_salida}</span> : null}
                        {p.referencia ? <span className="erp-secundario">Ref. {p.referencia}</span> : null}
                        {p.nota ? <span className="erp-secundario">{p.nota}</span> : null}</td>
                      <td className="num"><strong>{monto(num(p.monto), p.moneda)}</strong></td>
                      <td><Chip tono={tonoEstado(p.estado)}>{estadoPago(p.estado)}</Chip>
                        <span className="erp-secundario">Registró {p.registrado_por}{p.aprobado_por ? ` · aprobó ${p.aprobado_por}` : ''}</span>
                        {x?.urgente ? <span className="erp-secundario"><Chip tono="error">Urgente</Chip> {x.urgente_motivo}</span> : null}
                        {x?.propuesta_numero ? <span className="erp-secundario"><Link href={`/erp/propuestas?id=${x.propuesta_id}`}>Propuesta {x.propuesta_numero}</Link></span> : null}
                        {p.motivo ? <span className="erp-secundario">{p.motivo}</span> : null}
                        {doc && (doc.nivel !== 'normal' || doc.faltan.length > 0) ? <span className="erp-secundario" title={NIVELES[doc.nivel].explica}><Chip tono={doc.autorizada ? 'ok' : NIVELES[doc.nivel].tono}>{doc.autorizada ? 'Excepción autorizada' : doc.nivel === 'normal' ? 'Por completar' : NIVELES[doc.nivel].texto}</Chip> Falta {doc.faltan.map(enMinuscula).join('; ')}</span> : null}
                        {avisosPago(doc, p.moneda, monto).map((a) => <span key={a} className="erp-secundario"><Chip tono="espera">Revisar</Chip> {a}</span>)}</td>
                      <td>
                        <div className="erp-acciones-fila">
                          {p.estado === 'registrado' && p.puedo_aprobar && firmable && <Decidir clase="pago" id={p.id} volver="/erp/pagos" que={`el pago ${codigo}`} />}
                          {p.estado === 'registrado' && p.puedo_aprobar && !firmable && <span className="ayuda">Se firma en la propuesta</span>}
                          {p.estado === 'aprobado' && p.puedo_pagar && (
                            <form action={marcarPagado}>
                              <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" />
                              <Confirmar texto="Marcar pagado" claseBoton="boton boton-chico" titulo={`Marcar pagado ${codigo}`}
                                detalle={`${monto(num(p.monto), p.moneda)} a ${p.beneficiario}. Al confirmar baja la deuda y el saldo de la cuenta de salida.`} confirmar="Marcar pagado">
                                {fase3 ? (
                                  <label className="erp-campo">Sale de
                                    <select name="cuenta" required defaultValue="">
                                      <option value="" disabled>{salidas.length ? 'Elija la cuenta' : `No hay ${p.medio === 'efectivo' ? 'caja' : 'banco'} en ${p.moneda}`}</option>
                                      {salidas.map((c) => <option key={c.id} value={c.id}>{nombreCuenta(c)} · saldo {monto(num(c.saldo), c.moneda)}</option>)}
                                    </select></label>
                                ) : null}
                                {p.medio !== 'efectivo' ? (
                                  <label className="erp-campo">N° de transferencia o cheque
                                    <input name="referencia" required maxLength={80} /></label>
                                ) : null}
                              </Confirmar>
                            </form>
                          )}
                          {(puedeAnular || puedeExceptuar) && (
                            <Menu>
                              {puedeExceptuar && (
                                <form action={asignarRegularizacion}>
                                  <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" /><input type="hidden" name="autoriza" value="si" />
                                  <Confirmar texto="Autorizar la excepción" motivo titulo={`Excepción documental de ${codigo}`} confirmar="Autorizar"
                                    detalle={`Falta: ${doc.faltan.map(enMinuscula).join('; ')}. El pago sigue sus firmas y queda por regularizar.`}>
                                    <label className="erp-campo">Quién lo regulariza
                                      <select name="responsable" required defaultValue=""><option value="" disabled>Elija…</option>{usuarios.map((u) => <option key={u.id} value={u.id}>{u.nombre}</option>)}</select></label>
                                  </Confirmar>
                                </form>
                              )}
                              {puedeUrgente && (
                                <form action={marcarUrgente}>
                                  <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" />
                                  <Confirmar texto="Marcar urgente" motivo titulo={`Pago urgente ${codigo}`}
                                    detalle="Sale de la propuesta del día y se firma de inmediato, con las mismas firmas." confirmar="Marcar urgente" />
                                </form>
                              )}
                              {puedeAnular && <form action={anularPago}>
                                <input type="hidden" name="id" value={p.id} /><input type="hidden" name="volver" value="/erp/pagos" />
                                <Confirmar texto={p.tipo === 'anticipo' ? 'Anular anticipo' : 'Anular pago'} peligro motivo titulo={`Anular ${codigo}`}
                                  detalle="Queda anulado y no cambia la deuda. Esto no se puede deshacer." confirmar="Anular" />
                              </form>}
                            </Menu>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
              <tfoot>
                <tr>
                  <td colSpan={4}>{pagos.length} {pagos.length === 1 ? 'registro' : 'registros'} (sin anulados ni rechazados en el total)</td>
                  <td className="num">{sumaPorMoneda(pagos.filter((p) => !['anulado', 'rechazado'].includes(p.estado)), (p) => p.moneda, (p) => num(p.monto))}</td>
                  <td colSpan={2}></td>
                </tr>
              </tfoot>
            </table>
          </div>
        )}
      </section>
    </>
  );
}
