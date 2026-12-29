import Link from 'next/link';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { cambio, ESTADOS_COBRO, MEDIOS, num } from '@/lib/erp';
import { Chip, Decidir, Menu, tonoEstado } from '../Controles';
import Confirmar from '../Confirmar';
import CifraViva from '../CifraViva';
import Condicional from '../Condicional';
import { sumaPorMoneda } from '../totales';
import { BotonesResumen, Fila, NotaFirma, PaginaFormulario, Seccion, Segmentado } from '../Formulario';
import SelectTercero from '../SelectTercero';
import { anularCobro, registrarCobro } from '../acciones';

/**
 * Piezas de los cobros (F1): el formulario y las listas son los mismos en Tesorería › Cobros y en la ficha del cliente.
 * El formulario se abre en un solo lugar, Tesorería › Cobros, y vuelve a la pantalla desde la que se lo pidió.
 */
type M = 'BOB' | 'USD';
export type Cobro = {
  id: string; numero: number; tipo: string; tercero_id: string; cliente: string; venta_numero: number | null; fecha: string; moneda: M; recibido: number;
  comision: number; importe: number; aplicado: number; disponible: number; medio: string; cuenta: string | null; referencia: string | null;
  cheque_numero: string | null; cheque_fecha: string | null; estado: string; motivo: string | null; registrado_por_nombre: string | null;
  confirmado_por: string | null; puedo_confirmar: boolean;
};
export type Cheque = { id: string; numero: number; cliente: string; cheque_numero: string | null; cheque_banco: string | null; cheque_fecha: string | null; moneda: M; importe: number; cuenta: string | null; puedo_confirmar: boolean };
export type Dif = { fecha: string; cliente: string; factura: string; cobro: number; monto_usd: number; tc_factura: number; tc_cobro: number; dif_bs: number };
export type VentaAnticipo = { id: string; numero: number; cliente: string; moneda: M; referencia: string | null; documento: string };

export function FormularioCobro({ volver, origen, cliente, saldo, hoy, terceros, ventas, cuentas }: {
  volver: string; origen: string; cliente?: string; saldo?: string; hoy: string; terceros: unknown[]; ventas: VentaAnticipo[];
  cuentas: { id: string; nombre: string; moneda: M; clase: string }[];
}) {
  return (
      <PaginaFormulario volver={volver} origen={origen} titulo="Registrar cobro" action={registrarCobro}
        ayuda="Un cobro se aplica a las facturas más antiguas del cliente; un anticipo queda a favor y se descuenta en cada factura de su venta."
        resumen={<>
          <h2>Monto que entró</h2>
          <CifraViva modo="campo" campo="recibido" campoMoneda="moneda" moneda="BOB" grande />
          <Fila k="Comisión del banco" v={<CifraViva modo="campo" campo="comision" campoMoneda="moneda" moneda="BOB" />} />
          <Fila k="Neto en cuenta" v={<CifraViva modo="campo" campo="recibido" menos="comision" campoMoneda="moneda" moneda="BOB" />} />
          <Fila k="Tipo de cambio" v="Oficial del día del ingreso" />
          <p className="ayuda">La comisión es gasto: la factura se da por cobrada en el monto completo.</p>
          {saldo ? <Fila k="Debe hoy" v={saldo} /> : null}
          <NotaFirma>El Gerente General confirma el cobro. Si él lo registra, lo confirma la Jefa administrativa financiera.</NotaFirma>
          <BotonesResumen texto="Registrar cobro" volver={volver} />
        </>}>
        <input type="hidden" name="volver" value={volver} />
        <Seccion n={1} titulo="Cliente">
          <Segmentado nombre="tipo" etiqueta="Tipo" opciones={[['cobro', 'Cobro de facturas'], ['anticipo', 'Anticipo de una venta']]} />
          <div className="erp-rejilla">
            <SelectTercero terceros={terceros as never[]} etiqueta="Cliente" rol="cliente" valor={cliente} />
            <Condicional campo="tipo" valores={['anticipo']}>
              <label className="erp-campo">Venta del anticipo
                <select name="venta" defaultValue="" required>
                  <option value="">Elija…</option>
                  {ventas.map((v) => <option key={v.id} value={v.id}>V-{v.numero} · {v.cliente} · {v.referencia ?? v.documento}</option>)}
                </select>
              </label>
            </Condicional>
          </div>
        </Seccion>
        <Seccion n={2} titulo="Monto">
          <div className="erp-rejilla">
            <label className="erp-campo">Fecha del ingreso<input type="date" name="fecha" defaultValue={hoy} required /></label>
            <Segmentado nombre="moneda" etiqueta="Moneda" opciones={[['BOB', 'Bolivianos'], ['USD', 'Dólares']]} />
            <label className="erp-campo">Monto que entró<input name="recibido" required inputMode="decimal" /></label>
            <label className="erp-campo">Comisión del banco <span className="erp-obligatorio">opcional</span><input name="comision" inputMode="decimal" placeholder="0" /></label>
          </div>
        </Seccion>
        <Seccion n={3} titulo="Medio y cuenta">
          <div className="erp-rejilla">
            <label className="erp-campo">Medio<select name="medio">{Object.entries(MEDIOS).map(([k, t]) => <option key={k} value={k}>{t}</option>)}</select></label>
            <label className="erp-campo">Cuenta donde entró
              <select name="cuenta" defaultValue="">
                <option value="">— (efectivo)</option>
                {cuentas.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
              </select>
            </label>
            <label className="erp-campo ancho">Referencia <span className="erp-obligatorio">opcional</span><input name="referencia" maxLength={80} placeholder="N° de transferencia o depósito" /></label>
          </div>
          <Condicional campo="medio" valores={['cheque']}>
            <div className="erp-rejilla tres">
              <label className="erp-campo">N° de cheque<input name="cheque_numero" required maxLength={30} /></label>
              <label className="erp-campo">Banco del cheque<input name="cheque_banco" required minLength={2} maxLength={60} /></label>
              <label className="erp-campo">Fecha de cobro<input type="date" name="cheque_fecha" required /></label>
            </div>
            <p className="ayuda">El cheque queda en cartera hasta que se acredita; si lo rechazan, la deuda vuelve.</p>
          </Condicional>
        </Seccion>
      </PaginaFormulario>
  );
}

export function TablaCobros({ cobros, volver, anula, titulo }: { cobros: Cobro[]; volver: string; anula: boolean; titulo: string }) {
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla" id="cobros">
      <div className="erp-tarjeta-cabeza"><h2>{titulo}</h2></div>
      {cobros.length === 0 ? <p className="erp-vacio">Todavía no hay cobros.</p> : (
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <thead><tr><th>N°</th><th>Fecha</th><th>Cliente</th><th>Medio y cuenta</th><th className="num">Recibido</th><th className="num">Aplicado</th><th>Estado</th><th></th></tr></thead>
            <tbody>
              {cobros.map((c) => {
                const puedeAnular = ['registrado', 'en_cartera'].includes(c.estado) && anula;
                return (
                  <tr key={c.id}>
                    <td><strong>C-{c.numero}</strong><span className="erp-secundario">{c.tipo === 'anticipo' ? `Anticipo${c.venta_numero ? ` V-${c.venta_numero}` : ''}` : 'Cobro'}</span></td>
                    <td>{fechaCorta(c.fecha)}</td><td>{c.cliente}</td>
                    <td>{MEDIOS[c.medio] ?? c.medio}{c.cuenta ? ` · ${c.cuenta}` : ''}{c.referencia ? <span className="erp-secundario">{c.referencia}</span> : null}
                      {c.cheque_numero ? <span className="erp-secundario">Cheque {c.cheque_numero}{c.cheque_fecha ? ` del ${fechaCorta(c.cheque_fecha)}` : ''}</span> : null}</td>
                    <td className="num">{monto(num(c.recibido), c.moneda)}{num(c.comision) > 0 ? <span className="erp-secundario">+ comisión {monto(num(c.comision), c.moneda)}</span> : null}</td>
                    <td className="num">{monto(num(c.aplicado), c.moneda)}{num(c.disponible) > 0 ? <span className="erp-secundario">a favor {monto(num(c.disponible), c.moneda)}</span> : null}</td>
                    <td><Chip tono={tonoEstado(c.estado)}>{ESTADOS_COBRO[c.estado] ?? c.estado}</Chip>
                      {c.registrado_por_nombre ? <span className="erp-secundario">Registró {c.registrado_por_nombre}</span> : null}
                      {c.confirmado_por ? <span className="erp-secundario">Confirmó {c.confirmado_por}</span> : null}
                      {c.motivo ? <span className="erp-secundario">{c.motivo}</span> : null}</td>
                    <td>
                      <div className="erp-acciones-fila">
                        {c.estado === 'registrado' && c.puedo_confirmar && <Decidir clase="cobro" id={c.id} volver={volver} textoAprobar="Confirmar" que={`el cobro C-${c.numero}`} />}
                        {anula && ['confirmado', 'rechazado'].includes(c.estado) && <Link className="boton boton-chico secundario erp-boton-link" style={{ whiteSpace: 'nowrap' }} href={`/erp/documento?tipo=cobro&id=${c.id}`}>Ver ficha</Link>}
                        {puedeAnular && (
                          <Menu>
                            <form action={anularCobro}>
                              <input type="hidden" name="id" value={c.id} /><input type="hidden" name="volver" value={volver} />
                              <Confirmar texto="Anular cobro" titulo={`Anular el cobro C-${c.numero}`} detalle="El cobro deja de aplicarse a las facturas del cliente." confirmar="Anular" peligro motivo />
                            </form>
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
                <td colSpan={4}>{cobros.length} {cobros.length === 1 ? 'cobro' : 'cobros'} (sin anulados ni rechazados)</td>
                <td className="num">{sumaPorMoneda(cobros.filter((c) => !['anulado', 'rechazado'].includes(c.estado)), (c) => c.moneda, (c) => num(c.recibido))}</td>
                <td className="num">{sumaPorMoneda(cobros.filter((c) => !['anulado', 'rechazado'].includes(c.estado)), (c) => c.moneda, (c) => num(c.aplicado))}</td>
                <td colSpan={2}></td>
              </tr>
            </tfoot>
          </table>
        </div>
      )}
    </section>
  );
}

export function TablaCheques({ cheques, volver }: { cheques: Cheque[]; volver: string }) {
  if (cheques.length === 0) return null;
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>Cheques en cartera</h2></div>
      <div className="erp-tabla-envoltura">
        <table className="erp-tabla">
          <thead><tr><th>Cobro</th><th>Cliente</th><th>Cheque</th><th>Fecha de cobro</th><th className="num">Importe</th><th></th></tr></thead>
          <tbody>
            {cheques.map((c) => (
              <tr key={c.id}>
                <td>C-{c.numero}</td><td>{c.cliente}</td><td>{c.cheque_numero ?? '—'}{c.cheque_banco ? <span className="erp-secundario">{c.cheque_banco}</span> : null}</td>
                <td>{c.cheque_fecha ? fechaCorta(c.cheque_fecha) : '—'}</td>
                <td className="num">{monto(num(c.importe), c.moneda)}</td>
                <td><div className="erp-acciones-fila">{c.puedo_confirmar ? <Decidir clase="cobro" id={c.id} volver={volver} textoAprobar="Acreditado" que={`el cheque del cobro C-${c.numero}`} /> : null}</div></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  
  );
}

/** Diferencia entre el tipo de cambio de la factura y el del cobro, en el mes. */
export function TablaDifCambio({ difs }: { difs: Dif[] }) {
  const totalDif = difs.reduce((s, d) => s + num(d.dif_bs), 0);
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>Diferencia de cambio del mes</h2><strong>{monto(totalDif, 'BOB')}</strong></div>
      {difs.length === 0 ? <p className="erp-vacio">Sin cobros en dólares este mes.</p> : (
        <div className="erp-tabla-envoltura">
          <table className="erp-tabla">
            <thead><tr><th>Fecha</th><th>Cliente</th><th>Factura</th><th className="num">USD</th><th className="num">TC factura</th><th className="num">TC cobro</th><th className="num">Diferencia</th></tr></thead>
            <tbody>
              {difs.map((d, i) => (
                <tr key={i}>
                  <td>{fechaCorta(d.fecha)}</td><td>{d.cliente}</td><td>{d.factura} · C-{d.cobro}</td>
                  <td className="num">{monto(num(d.monto_usd), 'USD')}</td><td className="num">{cambio(d.tc_factura)}</td><td className="num">{cambio(d.tc_cobro)}</td>
                  <td className="num">{monto(num(d.dif_bs), 'BOB')}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}
