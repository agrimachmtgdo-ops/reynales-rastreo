import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { ESTADOS_COBRO, MEDIOS, TIPOS_NC, leerYoVentas, num } from '@/lib/erp';
import PestanasErp, { FaltaMigracion, Resultado, SinAcceso } from '../Pestanas';
import { Decidir } from '../Controles';
import SelectTercero from '../SelectTercero';
import { anularCobro, anularFactura, documentosFactura, proponerNotaCredito, registrarCobro } from '../acciones';

export const dynamic = 'force-dynamic';

type M = 'BOB' | 'USD';
type Cartera = {
  tercero_id: string; cliente: string; moneda: M; pendiente: number; vencido: number; a_favor: number; cheques_cartera: number;
  limite: number | null; limite_moneda: M | null; plazo_dias: number | null; facturas_abiertas: number; vence_proxima: string | null;
};
type Factura = {
  id: string; numero: string; venta_numero: number; cliente: string; fecha: string; moneda: M; tc: number; total: number; cobrado: number;
  notas_credito: number; saldo: number; vence: string | null; dias_vencida: number | null; camiones: string | null; dex: string | null;
  certificados: string | null; estado: string;
};
type Cobro = {
  id: string; numero: number; tipo: string; cliente: string; venta_numero: number | null; fecha: string; moneda: M; recibido: number;
  comision: number; importe: number; aplicado: number; disponible: number; medio: string; cuenta: string | null; referencia: string | null;
  cheque_numero: string | null; cheque_fecha: string | null; estado: string; motivo: string | null; registrado_por_nombre: string | null;
  confirmado_por: string | null; puedo_confirmar: boolean;
};
type Movimiento = { fecha: string; tipo: string; documento: string; detalle: string | null; moneda: M; cargo: number; abono: number; saldo: number };
type Cheque = { id: string; numero: number; cliente: string; cheque_numero: string | null; cheque_banco: string | null; cheque_fecha: string | null; moneda: M; importe: number; cuenta: string | null; puedo_confirmar: boolean };
type Dif = { fecha: string; cliente: string; factura: string; cobro: number; monto_usd: number; tc_factura: number; tc_cobro: number; dif_bs: number };

/** ERP › Cobros y cartera: cada cobro aplica a las facturas más antiguas del cliente y cuenta solo cuando el Gerente General lo confirma. */
export default async function PaginaCobros({ searchParams }: { searchParams: Promise<{ ok?: string; error?: string; cliente?: string }> }) {
  const { ok, error, cliente } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('erp_yo_ventas');
  if (eYo) return <FaltaMigracion titulo="Cobros y cartera" fase={2} />;
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve) return <SinAcceso titulo="Cobros y cartera" />;
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const inicioMes = `${hoy.slice(0, 8)}01`;
  const volver = cliente ? `/erp/cobros?cliente=${cliente}` : '/erp/cobros';
  const [carteraR, facturasR, cobrosR, estadoR, chequesR, difR, cuentasR, tercerosR, ventasR] = await Promise.all([
    supabase.rpc('erp_cartera'),
    supabase.rpc('erp_facturas_lista', { p_tercero: cliente ?? null, p_abiertas: !cliente }),
    supabase.rpc('erp_cobros_lista', { p_tercero: cliente ?? null }),
    cliente ? supabase.rpc('erp_estado_cuenta', { p_tercero: cliente }) : Promise.resolve({ data: [] }),
    supabase.rpc('erp_cheques_cartera'),
    supabase.rpc('erp_dif_cambio', { p_desde: inicioMes, p_hasta: hoy }),
    yo.factura ? supabase.rpc('erp_cuentas_cobro') : Promise.resolve({ data: [] }),
    yo.factura ? supabase.rpc('erp_terceros', { p_buscar: null }) : Promise.resolve({ data: [] }),
    yo.factura ? supabase.rpc('erp_ventas_lista', { p_estado: 'aprobada' }) : Promise.resolve({ data: [] }),
  ]);
  const cartera = (carteraR.data ?? []) as Cartera[];
  const facturas = (facturasR.data ?? []) as Factura[];
  const cobros = ((cobrosR.data ?? []) as Cobro[]).slice(0, cliente ? 200 : 40);
  const movimientos = (estadoR.data ?? []) as Movimiento[];
  const cheques = (chequesR.data ?? []) as Cheque[];
  const difs = (difR.data ?? []) as Dif[];
  const cuentas = (cuentasR.data ?? []) as { id: string; nombre: string; moneda: M; clase: string }[];
  const ventas = (ventasR.data ?? []) as { id: string; numero: number; cliente: string; moneda: M; referencia: string | null; documento: string }[];
  const nombreCliente = cliente ? cartera.find((c) => c.tercero_id === cliente)?.cliente ?? facturas[0]?.cliente ?? 'Cliente' : null;
  const totalDif = difs.reduce((s, d) => s + num(d.dif_bs), 0);

  return (
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">ERP · Cobros</p>
          <h1>{nombreCliente ? `Estado de cuenta · ${nombreCliente}` : 'Cobros y cartera'}</h1>
          <p className="ayuda">Un cobro se aplica a las facturas más antiguas del cliente; un anticipo queda a favor y se descuenta en cada factura
            de su venta. La comisión del banco es gasto: la factura se da por cobrada en el monto completo. El cobro cuenta cuando lo confirma el
            Gerente General (si él lo registró, lo confirma la Jefa administrativa financiera). Un cheque queda en cartera hasta que se acredita;
            si lo rechazan, la deuda vuelve. En dólares, la diferencia entre el tipo de cambio de la factura y el del cobro queda en bolivianos.</p>
        </div>
      </div>
      <PestanasErp activa="cobros" />
      <Resultado ok={ok} error={error} />

      {!cliente && (
        <section className="tarjeta teso-tabla-tarjeta">
          <h2 style={{ padding: '16px 20px 0' }}>Cartera por cliente</h2>
          {cartera.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Ningún cliente debe ni tiene saldo a favor.</p> : (
            <div className="tabla-desplazable">
              <table className="teso-tabla">
                <thead><tr><th>Cliente</th><th className="num">Por cobrar</th><th className="num">Vencido</th><th className="num">A favor</th><th className="num">Cheques en cartera</th><th>Límite de crédito</th><th>Próximo vencimiento</th></tr></thead>
                <tbody>
                  {cartera.map((c) => (
                    <tr key={`${c.tercero_id}-${c.moneda}`}>
                      <td><Link href={`/erp/cobros?cliente=${c.tercero_id}`}>{c.cliente}</Link><br /><span className="ayuda">{c.facturas_abiertas} facturas abiertas</span></td>
                      <td className="num">{monto(num(c.pendiente), c.moneda)}</td>
                      <td className="num">{num(c.vencido) > 0 ? <strong>{monto(num(c.vencido), c.moneda)}</strong> : '—'}</td>
                      <td className="num">{num(c.a_favor) > 0 ? monto(num(c.a_favor), c.moneda) : '—'}</td>
                      <td className="num">{num(c.cheques_cartera) > 0 ? monto(num(c.cheques_cartera), c.moneda) : '—'}</td>
                      <td>{c.limite !== null ? `${monto(num(c.limite), c.limite_moneda ?? 'BOB')} · ${c.plazo_dias ?? 0} días` : '—'}</td>
                      <td>{c.vence_proxima ? fechaCorta(c.vence_proxima) : '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      )}

      {cliente && (
        <section className="tarjeta teso-tabla-tarjeta">
          <p className="ayuda" style={{ padding: '16px 20px 0' }}><Link href="/erp/cobros">← Volver a la cartera</Link></p>
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Fecha</th><th>Documento</th><th>Detalle</th><th className="num">Cargo</th><th className="num">Abono</th><th className="num">Saldo</th></tr></thead>
              <tbody>
                {movimientos.map((m, i) => (
                  <tr key={i}>
                    <td>{fechaCorta(m.fecha)}</td><td>{m.documento}</td><td>{m.detalle ?? m.tipo}</td>
                    <td className="num">{num(m.cargo) ? monto(num(m.cargo), m.moneda) : ''}</td>
                    <td className="num">{num(m.abono) ? monto(num(m.abono), m.moneda) : ''}</td>
                    <td className="num">{monto(num(m.saldo), m.moneda)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      <section className="tarjeta teso-tabla-tarjeta">
        <h2 style={{ padding: '16px 20px 0' }}>{cliente ? 'Facturas del cliente' : 'Facturas por cobrar'}</h2>
        {facturas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No hay facturas pendientes.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Factura</th><th>Cliente</th><th className="num">Total</th><th className="num">Cobrado y notas</th><th className="num">Saldo</th><th>Vence</th><th>Documentos</th>{cliente && yo.factura ? <th></th> : null}</tr></thead>
              <tbody>
                {facturas.map((f) => (
                  <tr key={f.id}>
                    <td>{f.numero}<br /><span className="ayuda">{fechaCorta(f.fecha)} · V-{f.venta_numero}{f.moneda === 'USD' ? ` · TC ${num(f.tc)}` : ''}{f.camiones ? ` · ${f.camiones}` : ''}</span></td>
                    <td>{f.cliente}</td>
                    <td className="num">{monto(num(f.total), f.moneda)}</td>
                    <td className="num">{monto(num(f.cobrado), f.moneda)}{num(f.notas_credito) > 0 ? <><br /><span className="ayuda">NC {monto(num(f.notas_credito), f.moneda)}</span></> : null}</td>
                    <td className="num">{f.estado === 'anulada' ? 'Anulada' : monto(num(f.saldo), f.moneda)}</td>
                    <td>{f.vence ? fechaCorta(f.vence) : '—'}{num(f.dias_vencida) > 0 ? <><br /><strong>{f.dias_vencida} días vencida</strong></> : null}</td>
                    <td>{f.dex ? `DEX ${f.dex}` : <span className="ayuda">Sin DEX</span>}{f.certificados ? <><br /><span className="ayuda">{f.certificados}</span></> : null}</td>
                    {cliente && yo.factura ? (
                      <td>
                        {f.estado !== 'anulada' && (
                          <>
                            <details>
                              <summary className="boton boton-chico secundario">DEX y certificados</summary>
                              <form action={documentosFactura} className="erp-decidir">
                                <input type="hidden" name="id" value={f.id} /><input type="hidden" name="volver" value={volver} />
                                <input name="dex" defaultValue={f.dex ?? ''} placeholder="DEX" aria-label="DEX" maxLength={60} />
                                <input name="certificados" defaultValue={f.certificados ?? ''} placeholder="Certificados" aria-label="Certificados" maxLength={300} />
                                <button className="boton boton-chico">Guardar</button>
                              </form>
                            </details>
                            <details>
                              <summary className="boton boton-chico secundario">Nota de crédito</summary>
                              <form action={proponerNotaCredito} className="erp-decidir">
                                <input type="hidden" name="factura" value={f.id} /><input type="hidden" name="volver" value={volver} />
                                <select name="tipo" aria-label="Tipo de nota">{Object.entries(TIPOS_NC).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select>
                                <input name="monto" required inputMode="decimal" placeholder={`Monto ${f.moneda === 'USD' ? 'USD' : 'Bs'}`} aria-label="Monto" />
                                <input name="sacos" inputMode="numeric" placeholder="Sacos devueltos" aria-label="Sacos devueltos" />
                                <input name="motivo" required placeholder="Motivo" aria-label="Motivo" maxLength={300} />
                                <button className="boton boton-chico">Proponer</button>
                              </form>
                            </details>
                            {num(f.cobrado) === 0 && (
                              <form action={anularFactura} className="erp-decidir">
                                <input type="hidden" name="id" value={f.id} /><input type="hidden" name="volver" value={volver} />
                                <input name="motivo" required placeholder="Motivo" aria-label="Motivo de la anulación" maxLength={300} />
                                <button className="boton boton-chico peligro">Anular</button>
                              </form>
                            )}
                          </>
                        )}
                      </td>
                    ) : null}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        <p className="ayuda" style={{ padding: '0 20px 16px' }}>Las notas de crédito las aprueba el Gerente General en <Link href="/erp/firmas">Por aprobar</Link>.</p>
      </section>

      {cheques.length > 0 && (
        <section className="tarjeta teso-tabla-tarjeta">
          <h2 style={{ padding: '16px 20px 0' }}>Cheques en cartera</h2>
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Cobro</th><th>Cliente</th><th>Cheque</th><th>Fecha de cobro</th><th className="num">Importe</th><th></th></tr></thead>
              <tbody>
                {cheques.map((c) => (
                  <tr key={c.id}>
                    <td>C-{c.numero}</td><td>{c.cliente}</td><td>{c.cheque_numero ?? '—'}{c.cheque_banco ? ` · ${c.cheque_banco}` : ''}</td>
                    <td>{c.cheque_fecha ? fechaCorta(c.cheque_fecha) : '—'}</td>
                    <td className="num">{monto(num(c.importe), c.moneda)}</td>
                    <td>{c.puedo_confirmar ? <Decidir clase="cobro" id={c.id} volver={volver} textoAprobar="Acreditado" /> : null}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}

      <section className="tarjeta teso-tabla-tarjeta">
        <h2 style={{ padding: '16px 20px 0' }}>{cliente ? 'Cobros del cliente' : 'Últimos cobros'}</h2>
        {cobros.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Todavía no hay cobros.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>N°</th><th>Fecha</th><th>Cliente</th><th>Medio y cuenta</th><th className="num">Recibido</th><th className="num">Aplicado</th><th>Estado</th><th></th></tr></thead>
              <tbody>
                {cobros.map((c) => (
                  <tr key={c.id}>
                    <td>C-{c.numero}<br /><span className="ayuda">{c.tipo === 'anticipo' ? `Anticipo${c.venta_numero ? ` V-${c.venta_numero}` : ''}` : 'Cobro'}</span></td>
                    <td>{fechaCorta(c.fecha)}</td><td>{c.cliente}</td>
                    <td>{MEDIOS[c.medio] ?? c.medio}{c.cuenta ? ` · ${c.cuenta}` : ''}{c.referencia ? <><br /><span className="ayuda">{c.referencia}</span></> : null}
                      {c.cheque_numero ? <><br /><span className="ayuda">Cheque {c.cheque_numero}{c.cheque_fecha ? ` del ${fechaCorta(c.cheque_fecha)}` : ''}</span></> : null}</td>
                    <td className="num">{monto(num(c.recibido), c.moneda)}{num(c.comision) > 0 ? <><br /><span className="ayuda">+ comisión {monto(num(c.comision), c.moneda)}</span></> : null}</td>
                    <td className="num">{monto(num(c.aplicado), c.moneda)}{num(c.disponible) > 0 ? <><br /><span className="ayuda">a favor {monto(num(c.disponible), c.moneda)}</span></> : null}</td>
                    <td><span className="teso-chip">{ESTADOS_COBRO[c.estado] ?? c.estado}</span>
                      {c.registrado_por_nombre ? <><br /><span className="ayuda">Registró {c.registrado_por_nombre}</span></> : null}
                      {c.confirmado_por ? <><br /><span className="ayuda">Confirmó {c.confirmado_por}</span></> : null}
                      {c.motivo ? <><br /><span className="ayuda">{c.motivo}</span></> : null}</td>
                    <td>
                      {c.estado === 'registrado' && c.puedo_confirmar && <Decidir clase="cobro" id={c.id} volver={volver} textoAprobar="Confirmar" />}
                      {['registrado', 'en_cartera'].includes(c.estado) && yo.factura && (
                        <form action={anularCobro} className="erp-decidir">
                          <input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value={volver} />
                          <input name="motivo" required placeholder="Motivo" aria-label="Motivo de la anulación" maxLength={300} />
                          <button className="boton boton-chico peligro">Anular</button>
                        </form>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {yo.factura && (
        <section className="tarjeta">
          <h2>Registrar cobro o anticipo</h2>
          <form action={registrarCobro} className="formulario-pedido">
            <input type="hidden" name="volver" value={volver} />
            <div className="rejilla">
              <label>Tipo<select name="tipo"><option value="cobro">Cobro de facturas</option><option value="anticipo">Anticipo de una venta</option></select></label>
              <SelectTercero terceros={(tercerosR.data ?? []) as never[]} etiqueta="Cliente" rol="cliente" />
              <label>Venta (solo anticipos)
                <select name="venta" defaultValue="">
                  <option value="">—</option>
                  {ventas.map((v) => <option key={v.id} value={v.id}>V-{v.numero} · {v.cliente} · {v.referencia ?? v.documento}</option>)}
                </select>
              </label>
              <label>Fecha del ingreso<input type="date" name="fecha" defaultValue={hoy} required /></label>
              <label>Moneda<select name="moneda"><option value="BOB">Bolivianos</option><option value="USD">Dólares</option></select></label>
              <label>Monto que entró<input name="recibido" required inputMode="decimal" /></label>
              <label>Comisión del banco<input name="comision" inputMode="decimal" placeholder="0" /></label>
              <label>Medio<select name="medio">{Object.entries(MEDIOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
              <label>Cuenta donde entró
                <select name="cuenta" defaultValue="">
                  <option value="">— (efectivo)</option>
                  {cuentas.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                </select>
              </label>
              <label>Referencia<input name="referencia" maxLength={120} placeholder="N° de transferencia o depósito" /></label>
              <label>N° de cheque<input name="cheque_numero" maxLength={40} /></label>
              <label>Banco del cheque<input name="cheque_banco" maxLength={80} /></label>
              <label>Fecha del cheque<input type="date" name="cheque_fecha" /></label>
            </div>
            <p className="ayuda">El tipo de cambio lo pone el sistema: el oficial del día del ingreso.</p>
            <button className="boton">Registrar</button>
          </form>
        </section>
      )}

      <section className="tarjeta teso-tabla-tarjeta">
        <h2 style={{ padding: '16px 20px 0' }}>Diferencia de cambio del mes: {monto(totalDif, 'BOB')}</h2>
        {difs.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>Sin cobros en dólares este mes.</p> : (
          <div className="tabla-desplazable">
            <table className="teso-tabla">
              <thead><tr><th>Fecha</th><th>Cliente</th><th>Factura</th><th className="num">USD</th><th className="num">TC factura</th><th className="num">TC cobro</th><th className="num">Diferencia</th></tr></thead>
              <tbody>
                {difs.map((d, i) => (
                  <tr key={i}>
                    <td>{fechaCorta(d.fecha)}</td><td>{d.cliente}</td><td>{d.factura} · C-{d.cobro}</td>
                    <td className="num">{monto(num(d.monto_usd), 'USD')}</td><td className="num">{num(d.tc_factura)}</td><td className="num">{num(d.tc_cobro)}</td>
                    <td className="num">{monto(num(d.dif_bs), 'BOB')}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}
