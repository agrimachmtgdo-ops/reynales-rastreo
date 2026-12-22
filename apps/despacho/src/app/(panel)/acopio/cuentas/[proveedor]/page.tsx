import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { decideAcopio, registraPagosAcopio, veCuentasAcopio, veLiquidacionAcopio } from '@/lib/perfiles';
import { formatoHora } from '@/lib/tipos';
import { numeroTexto } from '@/lib/acopioCalidad';
import { fechaCorta, MONEDAS, type Moneda } from '@/lib/acopioLiquidacion';
import {
  centavosTexto, diasParaVencer, estadoDeCuenta, fechaLaPaz, numeroComprobante, saldosPorMoneda, textoMedio, textoTipoCambio, TIPOS_PAGO,
} from '@/lib/acopioPagos';
import { faltaMigracion, leerCuentaProductor, tipoCambioPago } from '@/lib/acopioPagosServidor';
import { datosCuentaPago } from '@/lib/cuentasPagoServidor';
import { AnularConMotivo, AplicarPago, FijarTipoCambio, FormularioPago } from '@/componentes/AccionesPagosAcopio';
import { anularAplicacion, anularPago, aplicarPago, fijarTipoCambio, registrarPago } from '../../accionesPagos';
import { CabeceraAcopio, contextoAcopio, SinAcopio, SinCuentas } from '../../comun';

export const dynamic = 'force-dynamic';

const AVISOS: Record<string, string> = {
  pago: 'Pago registrado y aplicado a sus liquidaciones.',
  anticipo: 'Anticipo registrado: queda a favor de la empresa hasta aplicarlo a una liquidación.',
  aplicado: 'Aplicado a las liquidaciones.',
  anulado: 'Comprobante anulado (y sus aplicaciones): las liquidaciones vuelven a tener ese saldo.',
  desaplicado: 'Aplicación anulada: el monto vuelve a estar disponible en el comprobante.',
  tipo_cambio: 'Tipo de cambio guardado: el comprobante ya se puede aplicar a liquidaciones en la otra moneda.',
};
const textoLiq = (n: number) => `L-${String(n).padStart(5, '0')}`;

/**
 * Fase 1 · D · Cuenta de un productor: liquidaciones aprobadas con su saldo y vencimiento, pagos y anticipos, a qué se
 * aplicó cada uno y el estado de cuenta con el saldo por moneda (en pantalla y en PDF).
 */
export default async function PaginaCuentaProductor({ params, searchParams }: {
  params: Promise<{ proveedor: string }>; searchParams: Promise<{ ok?: string; pago?: string }>;
}) {
  const [{ proveedor }, sp] = await Promise.all([params, searchParams]);
  const { supabase, permisos, activo } = await contextoAcopio();
  const ve = veCuentasAcopio(permisos);
  if (!activo) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  if (!ve) {
    return (
      <>
      <AvisoLectura />
      <section className="rp-pagina">
        <CabeceraAcopio titulo="Cuenta del productor" seccion="cuentas" permisos={permisos} bajada="" />
        <div className="mensaje-error" role="alert">Las cuentas de productores las ven tesorería, producción, gerencia y el administrador.</div>
      </section>
      </>
    );
  }
  const hoy = fechaLaPaz(new Date().toISOString());
  const registra = registraPagosAcopio(permisos);
  const anula = decideAcopio(permisos);
  const [{ datos, error }, { data: usuario }, tcHoy, pagoCuenta] = await Promise.all([
    leerCuentaProductor(supabase, proveedor), supabase.auth.getUser(), registra || anula ? tipoCambioPago(supabase, hoy) : Promise.resolve(null),
    registra ? datosCuentaPago(supabase, hoy) : Promise.resolve({ cuentasPago: [], inicioLibro: null }),
  ]);
  if (faltaMigracion(error)) {
    return <><AvisoLectura /><section className="rp-pagina"><CabeceraAcopio titulo="Cuenta del productor" seccion="cuentas" permisos={permisos} bajada="" /><SinCuentas /></section></>;
  }
  if (error) {
    return (
      <>
      <AvisoLectura />
      <section className="rp-pagina">
        <CabeceraAcopio titulo="Cuenta del productor" seccion="cuentas" permisos={permisos} bajada="" />
        <div className="mensaje-error" role="alert">No se pudo leer la cuenta del productor. Vuelva a intentarlo.</div>
      </section>
      </>
    );
  }
  if (!datos) notFound();
  const { productor, cuentas, pagos, aplicaciones } = datos;
  const yo = usuario.user?.id ?? null;
  const saldos = saldosPorMoneda(cuentas, pagos, aplicaciones);
  const movimientos = estadoDeCuenta(cuentas, pagos, aplicaciones);
  const monedas = (['USD', 'BOB'] as Moneda[]).filter((m) => movimientos.some((x) => x.cambio[m] !== undefined));
  const cuentaDe = new Map(cuentas.map((c) => [c.id, c]));
  const pagoDe = new Map(pagos.map((p) => [p.id, p]));
  const veLiq = veLiquidacionAcopio(permisos);
  const nuevo = sp.pago ? pagoDe.get(sp.pago) : undefined;
  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      <CabeceraAcopio titulo={productor.nombre} seccion="cuentas" permisos={permisos}
        bajada={`${productor.codigo}${productor.documento ? ` · CI o NIT ${productor.documento}` : ''}${[productor.zona, productor.municipio].some(Boolean) ? ` · ${[productor.zona, productor.municipio].filter(Boolean).join(', ')}` : ''}`}
        acciones={<a className="boton secundario" href={`/acopio/cuentas/${productor.id}/pdf`} target="_blank" rel="noreferrer">Estado de cuenta (PDF)</a>} />
      {sp.ok && AVISOS[sp.ok] && (
        <div className="mensaje-ok" role="status">{AVISOS[sp.ok]}
          {nuevo && <> <a href={`/acopio/pagos/${nuevo.id}/pdf`} target="_blank" rel="noreferrer">Comprobante {numeroComprobante(nuevo.numero)} (PDF)</a></>}</div>
      )}
      <div className="rp-cifras">
        {saldos.length === 0 && <div><small>Saldo</small><strong>Sin movimientos</strong><span>Todavía no tiene liquidaciones aprobadas ni pagos.</span></div>}
        {saldos.map((s) => (
          <div key={s.moneda}><small>Saldo en {MONEDAS[s.moneda].simbolo}</small><strong>{centavosTexto(s.saldo, s.moneda)}</strong>
            <span>Por pagar {centavosTexto(s.porPagar, s.moneda)} · a favor {centavosTexto(s.aFavor, s.moneda)}</span></div>
        ))}
      </div>
      <small className="rp-ayuda">Saldo positivo: la empresa debe al productor. Negativo: anticipos o pagos de más a favor de la empresa.</small>

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Liquidaciones aprobadas</strong>
          <small>Una cuenta por pagar por cada liquidación aprobada, en su moneda. Una liquidación con avisos sin resolver (cambió un microlote después de aprobarla) no se paga hasta que gerencia los resuelva.</small></div>
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Liquidación</th><th>Fecha</th><th className="numero">Monto</th><th className="numero">Saldo</th><th>Vence</th><th>Estado</th></tr></thead>
            <tbody>
              {cuentas.length === 0 && <tr><td colSpan={6}>No tiene liquidaciones aprobadas.</td></tr>}
              {cuentas.map((c) => {
                const dias = c.estado === 'vigente' && c.saldo_cts > 0 ? diasParaVencer(c.vence_el, hoy) : null;
                return (
                  <tr key={c.id}>
                    <td>{veLiq ? <Link href={`/acopio/liquidaciones/${c.liquidacion_id}`}>{textoLiq(c.numero)}</Link> : textoLiq(c.numero)}</td>
                    <td>{fechaCorta(c.fecha)}</td>
                    <td className="numero">{centavosTexto(c.monto_cts, c.moneda)}</td>
                    <td className="numero">{centavosTexto(c.saldo_cts, c.moneda)}</td>
                    <td>{c.vence_el ? fechaCorta(c.vence_el) : 'Sin plazo'}
                      {dias != null && dias < 0 && <span className="rp-pildora rojo"> Vencida hace {-dias} día(s)</span>}</td>
                    <td>{c.estado === 'anulada' ? <span className="rp-pildora rojo">Liquidación anulada</span>
                      : c.saldo_cts === 0 ? (c.avisos
                        ? <><span className="rp-pildora rojo">Pagada con aviso</span><br /><small className="rojo">Avisos sin resolver: {c.avisos}</small></>
                        : <span className="rp-pildora">Pagada</span>)
                        : c.avisos ? <span className="rojo">Avisos sin resolver: {c.avisos}</span> : <span className="rp-pildora oro">Por pagar</span>}</td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      </div>

      {cuentas.some((c) => c.estado === 'vigente' && c.saldo_cts === 0 && c.avisos) && (
        <div className="mensaje-aviso" role="status">Hay liquidaciones ya pagadas con avisos sin resolver (un microlote cambió después de aprobarlas): gerencia las revisa aunque ya no tengan saldo.</div>
      )}
      {registra && <FormularioPago accion={registrarPago} proveedorId={productor.id} cuentas={cuentas} hoy={hoy} tipoCambioHoy={tcHoy} decide={anula}
        cuentasPago={pagoCuenta.cuentasPago} inicioLibro={pagoCuenta.inicioLibro} />}

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Pagos y anticipos</strong>
          <small>Los registran tesorería o el administrador; los anulan gerencia o el administrador, con motivo (quien registró un pago no lo anula). Nada se borra.</small></div>
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Comprobante</th><th>Fecha</th><th>Medio</th><th className="numero">Monto</th><th className="numero">Sin aplicar</th><th>Registró</th><th>Estado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
            <tbody>
              {pagos.length === 0 && <tr><td colSpan={8}>No tiene pagos ni anticipos registrados.</td></tr>}
              {pagos.map((p) => (
                <tr key={p.id}>
                  <td><a href={`/acopio/pagos/${p.id}/pdf`} target="_blank" rel="noreferrer">{numeroComprobante(p.numero)}</a><br /><small>{TIPOS_PAGO[p.tipo]}</small></td>
                  <td>{fechaCorta(p.fecha)}{p.fecha_atrasada && <><br /><small className="rojo">Fecha atrasada (la puso quien decide)</small></>}</td>
                  <td>{textoMedio(p.medio)}{p.referencia ? ` · ${p.referencia}` : ''}
                    {p.tipo_cambio != null
                      ? <><br /><small className={p.tc_fuera_banda ? 'rojo' : 'rp-ayuda'}>TC {textoTipoCambio(p)}{p.tipoCambioPuestoPor ? ` (${p.tipoCambioPuestoPor})` : ''}</small></>
                      : <><br /><small className="rp-ayuda">Sin tipo de cambio</small></>}</td>
                  <td className="numero">{centavosTexto(p.monto_cts, p.moneda)}</td>
                  <td className="numero">{centavosTexto(p.disponible_cts, p.moneda)}</td>
                  <td>{p.registradoPor}<br /><small>{formatoHora(p.registrado_en)}</small></td>
                  <td>{p.anulado_en
                    ? <><span className="rp-pildora rojo">Anulado</span><br /><small>{p.anuladoPor} · {formatoHora(p.anulado_en)}: {p.anulado_motivo}</small>
                      {p.anulado_sin_separacion && <><br /><strong className="rojo">Sin separación de funciones</strong></>}</>
                    : p.disponible_cts > 0 ? <span className="rp-pildora oro">Con saldo sin aplicar</span> : <span className="rp-pildora">Aplicado</span>}</td>
                  <td>
                    <div className="rp-columna">
                      {registra && !p.anulado_en && p.disponible_cts > 0 && (
                        <AplicarPago accion={aplicarPago} proveedorId={productor.id} cuentas={cuentas}
                          pago={{ id: p.id, numero: p.numero, moneda: p.moneda, disponible_cts: p.disponible_cts, tipo_cambio: p.tipo_cambio }} />
                      )}
                      {anula && !p.anulado_en && p.tipo_cambio == null && p.disponible_cts > 0 && (
                        <FijarTipoCambio accion={fijarTipoCambio} proveedorId={productor.id} id={p.id} numero={p.numero}
                          oficial={p.fecha === hoy && tcHoy ? { valor: tcHoy.valor, fecha: tcHoy.fecha } : null} />
                      )}
                      {anula && !p.anulado_en && (permisos.esAdmin || p.registrado_por !== yo) && (
                        <AnularConMotivo accion={anularPago} proveedorId={productor.id} id={p.id} boton="Anular"
                          ayuda={`Se anulan el comprobante y sus aplicaciones: las liquidaciones vuelven a tener ese saldo.${permisos.esAdmin && p.registrado_por === yo ? ' Usted lo registró: queda marcado «sin separación de funciones».' : ''}`} />
                      )}
                      {anula && !p.anulado_en && !permisos.esAdmin && p.registrado_por === yo && <small className="rp-ayuda">Usted lo registró: lo anula otra persona de gerencia o el administrador.</small>}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>

      {aplicaciones.length > 0 && (
        <div className="rp-tarjeta rp-seccion">
          <div className="rp-seccion-titulo"><strong>Aplicaciones</strong>
            <small>A qué liquidación fue cada pago o anticipo. En la otra moneda, lo abonado es lo convertido con el tipo de cambio del pago.</small></div>
          <div className="tabla-desplazable">
            <table className="tabla-importar">
              <thead><tr><th>Comprobante</th><th>Liquidación</th><th className="numero">Del pago</th><th className="numero">Abonado</th><th>Aplicó</th><th>Estado</th><th><span className="solo-lector">Acciones</span></th></tr></thead>
              <tbody>
                {aplicaciones.map((a) => {
                  const p = pagoDe.get(a.pago_id);
                  const c = cuentaDe.get(a.cuenta_id);
                  if (!p || !c) return null;
                  return (
                    <tr key={a.id}>
                      <td>{numeroComprobante(p.numero)}</td>
                      <td>{textoLiq(c.numero)}</td>
                      <td className="numero">{centavosTexto(a.monto_pago_cts, p.moneda)}</td>
                      <td className="numero">{centavosTexto(a.monto_cts, c.moneda)}{a.tipo_cambio != null && <><br /><small>TC {numeroTexto(a.tipo_cambio)}</small></>}</td>
                      <td>{a.aplicadoPor}<br /><small>{formatoHora(a.aplicado_en)}{a.al_registrar ? ' · al registrar' : ''}</small></td>
                      <td>{a.anulada_en
                        ? <><span className="rp-pildora rojo">Anulada</span><br /><small>{a.anuladaPor} · {formatoHora(a.anulada_en)}: {a.anulada_motivo}</small>
                          {a.anulada_sin_separacion && <><br /><strong className="rojo">Sin separación de funciones</strong></>}</>
                        : <span className="rp-pildora">Vigente</span>}</td>
                      <td>{anula && !a.anulada_en && !p.anulado_en && (permisos.esAdmin || a.aplicado_por !== yo) && (
                        <AnularConMotivo accion={anularAplicacion} proveedorId={productor.id} id={String(a.id)} boton="Anular aplicación"
                          ayuda="El pago queda con ese monto sin aplicar y la liquidación vuelve a tener ese saldo." />
                      )}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      <div className="rp-tarjeta rp-seccion">
        <div className="rp-seccion-titulo"><strong>Estado de cuenta</strong>
          <small>Movimientos en orden con el saldo acumulado en cada moneda. Las aplicaciones en la misma moneda no cambian el saldo: muestran a qué liquidación fue el pago.</small></div>
        <div className="tabla-desplazable">
          <table className="tabla-importar">
            <thead><tr><th>Fecha</th><th>Movimiento</th>
              {monedas.map((m) => <th key={m} className="numero">{MONEDAS[m].simbolo}</th>)}
              {monedas.map((m) => <th key={`s${m}`} className="numero">Saldo {MONEDAS[m].simbolo}</th>)}</tr></thead>
            <tbody>
              {movimientos.length === 0 && <tr><td colSpan={2 + monedas.length * 2}>Sin movimientos.</td></tr>}
              {movimientos.map((x, i) => (
                <tr key={i}>
                  <td>{fechaCorta(x.fecha)}</td>
                  <td>{x.concepto}{x.detalle ? <><br /><small className="rp-ayuda">{x.detalle}</small></> : null}</td>
                  {monedas.map((m) => <td key={m} className="numero">{x.cambio[m] ? centavosTexto(x.cambio[m]!, m) : ''}</td>)}
                  {monedas.map((m) => <td key={`s${m}`} className="numero">{x.saldo[m] !== undefined ? centavosTexto(x.saldo[m]!, m) : ''}</td>)}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </section>
    </>
  );
}
