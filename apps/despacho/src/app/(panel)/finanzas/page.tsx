import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor, hayLecturasFallidas } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaCorta, monto } from '@/lib/tesoreria';
import {
  TRAMOS, leerAntiguedad, leerSaldos, tablaAntiguedad, totalesPorMoneda, vencidoBs, type FilaAntiguedad, type Moneda,
} from '@/lib/finanzas';
import { leerSinFacturar, sinFacturarPorMoneda } from '@/lib/compras';
import { leerPorFacturar, totalesVentas } from '@/lib/ventas-libro';
import { ESTADO_PROPUESTA, VIA_PAGO, leerPagosSemana, semanaDe, type EstadoPropuesta } from '@/lib/pagos';
import { hoyLaPaz } from '@/lib/cotizaciones';
import PestanasFinanzas from './Pestanas';

export const dynamic = 'force-dynamic';

interface SaldoCaja { cuenta_id: string; moneda: Moneda; saldo: number | null }
interface Cuenta { id: string; banco: string; moneda: Moneda; clase: 'banco' | 'caja'; ultimos4: string | null; activa: boolean }

function TablaAntiguedad({ titulo, filas, vacio }: { titulo: string; filas: FilaAntiguedad[]; vacio: string }) {
  const tabla = tablaAntiguedad(filas);
  return (
    <section className="tarjeta teso-tabla-tarjeta" aria-label={titulo}>
      <div className="teso-tabla-cabeza"><h2>{titulo}</h2><span className="ayuda">Saldo abierto por días de atraso</span></div>
      {tabla.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>{vacio}</p> : (
        <div className="tabla-desplazable">
          <table className="teso-tabla">
            <thead><tr><th>Moneda</th>{TRAMOS.map((t) => <th key={t.clave} className="num">{t.texto}</th>)}<th className="num">Total</th></tr></thead>
            <tbody>
              {tabla.map((f) => {
                const m: Moneda = f.moneda === 'USD' ? 'USD' : 'BOB';
                return (
                  <tr key={f.moneda}>
                    <td>{f.moneda === 'BS_TOTAL' ? 'Todo en Bs (USD al cambio de hoy)' : f.moneda === 'USD' ? 'Dólares' : 'Bolivianos'}</td>
                    {TRAMOS.map((t) => <td key={t.clave} className={`num${t.clave !== 'por_vencer' && f.tramos[t.clave] > 0 ? ' cxp-vencido' : ''}`}>{f.tramos[t.clave] ? monto(f.tramos[t.clave], m) : '—'}</td>)}
                    <td className="num"><strong>{monto(f.total, m)}</strong></td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

/** Finanzas › Posición (F1): cuánto nos deben, cuánto debemos, qué está vencido y cuánto hay en caja y bancos. */
export default async function PaginaPosicion() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Finanzas</h1><p>Los montos de Finanzas los ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const { domingo } = semanaDe(hoyLaPaz());
  const [sal, cob, pag, caj, ctas, err, rsf, vpf, sem, prp] = await Promise.all([
    supabase.rpc('fin_terceros_saldos', { p_rol: null, p_moneda: null }),
    supabase.rpc('fin_antiguedad', { p_lado: 'cobrar' }),
    supabase.rpc('fin_antiguedad', { p_lado: 'pagar' }),
    supabase.rpc('tesoreria_saldos'),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, clase, ultimos4, activa').order('clase').order('banco'),
    supabase.from('fin_sinc_errores').select('id', { count: 'exact', head: true }),
    supabase.rpc('fin_recibido_sin_facturar'),
    supabase.rpc('fin_ventas_por_facturar'),
    supabase.rpc('fin_pagos_semana', { p_hasta: domingo }),
    supabase.rpc('fin_propuestas', { p_estado: null }),
  ]);
  if (sal.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Finanzas</h1><div className="mensaje-error">{mensajeLectura('esta información', sal.error)}</div></section></>;
  }
  const saldos = leerSaldos(sal.data);
  const totales = totalesPorMoneda(saldos);
  const cobrar = leerAntiguedad(cob.data);
  const pagar = leerAntiguedad(pag.data);
  const cuentas = (ctas.data ?? []) as Cuenta[];
  const cajas = ((caj.data ?? []) as SaldoCaja[]).map((c) => ({ ...c, saldo: c.saldo === null ? null : Number(c.saldo) }));
  const dinero = (['BOB', 'USD'] as Moneda[]).map((m) => ({
    moneda: m,
    total: cajas.filter((c) => c.moneda === m && c.saldo !== null).reduce((a, c) => a + (c.saldo ?? 0), 0),
    cuentas: cuentas.filter((c) => c.activa && c.moneda === m).length,
  })).filter((d) => d.cuentas > 0);
  const mayoresCobrar = [...saldos].filter((s) => s.nos_deben > 0).sort((a, b) => b.vencido_cobrar - a.vencido_cobrar || b.nos_deben - a.nos_deben).slice(0, 5);
  const mayoresPagar = [...saldos].filter((s) => s.les_debemos > 0).sort((a, b) => b.vencido_pagar - a.vencido_pagar || b.les_debemos - a.les_debemos).slice(0, 5);
  const errores = err.count ?? 0;
  // F2: lo recibido con orden de compra que el proveedor todavía no facturó (deuda que viene).
  const sinFactura = rsf.error ? [] : sinFacturarPorMoneda(leerSinFacturar(rsf.data));
  // F3: lo despachado que todavía no se facturó (aún no es deuda del cliente).
  const ventasSinFactura = vpf.error ? [] : totalesVentas(leerPorFacturar(vpf.data)).filter((t) => t.despachado > 0);
  // F4 (Posición v2): lo que vence hasta el domingo, por dónde se paga, frente a lo que hay en caja y bancos.
  const semana = sem.error ? null : leerPagosSemana(sem.data);
  const propuestasAbiertas = prp.error ? [] : ((prp.data ?? []) as { id: string; numero: string; estado: EstadoPropuesta; total_bs: number; firmas: number; firmas_requeridas: number }[])
    .filter((p) => p.estado === 'por_firmar' || p.estado === 'firmada');

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Finanzas · Posición</p>
          <h1>Quién nos debe, a quién debemos y cuánto hay</h1>
          <p className="ayuda">Todo sale de un solo libro de deudas: ventas facturadas, maní, estiba, compras, servicios, anticipos y retenciones. Lo vendido sin factura todavía no es deuda del cliente.</p>
        </div>
      </div>
      <PestanasFinanzas activa="posicion" />
      {errores > 0 && permisos.configuraTesoreria && (
        <div className="mensaje-error">Hay {errores} registro{errores === 1 ? '' : 's'} que no se pasaron al libro. Avise a sistemas para revisarlos (tabla fin_sinc_errores).</div>
      )}

      <section className="cxp-tarjetas" aria-label="Resumen">
        {totales.map((t) => (
          <div key={`c-${t.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Nos deben ({t.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong>{monto(t.nosDeben, t.moneda)}</strong><span className={t.vencidoCobrar > 0 ? 'cxp-vencido' : 'ayuda'}>Vencido {monto(t.vencidoCobrar, t.moneda)}</span></div>
        ))}
        {totales.map((t) => (
          <div key={`p-${t.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Debemos ({t.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong>{monto(t.lesDebemos, t.moneda)}</strong><span className={t.vencidoPagar > 0 ? 'cxp-vencido' : 'ayuda'}>Vencido {monto(t.vencidoPagar, t.moneda)}</span></div>
        ))}
        {dinero.map((d) => (
          <div key={`d-${d.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Caja y bancos ({d.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong>{monto(d.total, d.moneda)}</strong><span className="ayuda">{d.cuentas} cuenta{d.cuentas === 1 ? '' : 's'} · saldo del libro de tesorería</span></div>
        ))}
        {ventasSinFactura.map((t) => (
          <div key={`v-${t.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Despachado sin facturar ({t.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong className="cxp-cifra-oro">{monto(t.despachado, t.moneda)}</strong><span className="ayuda"><Link href="/finanzas/ventas">Ventas</Link> · aún no es deuda del cliente</span></div>
        ))}
        {sinFactura.map((d) => (
          <div key={`r-${d.moneda}`} className="tarjeta cxp-cifra"><span className="ayuda">Recibido sin factura ({d.moneda === 'USD' ? 'USD' : 'Bs'})</span><strong className="cxp-cifra-oro">{monto(d.monto, d.moneda)}</strong><span className="ayuda"><Link href="/finanzas/compras">Compras</Link> · deuda que viene</span></div>
        ))}
        {totales.length === 0 && <div className="tarjeta cxp-cifra"><span className="ayuda">Deudas abiertas</span><strong>{hayLecturasFallidas() ? 'Sin comprobar' : 'Ninguna'}</strong><span className="ayuda">{hayLecturasFallidas() ? 'No se pudieron leer todas las deudas' : 'El libro está al día'}</span></div>}
      </section>
      {(vencidoBs(cobrar) > 0 || vencidoBs(pagar) > 0) && (
        <p className="ayuda">Vencido en total, en Bs: nos deben {monto(vencidoBs(cobrar), 'BOB')} y debemos {monto(vencidoBs(pagar), 'BOB')}.</p>
      )}

      {semana && (
        <section className="tarjeta teso-tabla-tarjeta" aria-label="Pagos de esta semana">
          <div className="teso-tabla-cabeza">
            <h2>Pagos de esta semana · vence hasta el {fechaCorta(domingo)}</h2>
            <Link className="boton secundario" href="/finanzas/pagos">Propuesta de pagos</Link>
          </div>
          {semana.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>No vence nada por pagar esta semana.</p> : (
            <div className="tabla-desplazable">
              <table className="teso-tabla">
                <thead><tr><th>Por dónde se paga</th><th className="num">Vence esta semana</th><th className="num">Ya vencido</th><th className="num">Hay en caja y bancos</th></tr></thead>
                <tbody>
                  {semana.map((f) => (
                    <tr key={`${f.via}-${f.moneda}`}>
                      <td>{VIA_PAGO[f.via]}</td>
                      <td className="num">{monto(f.monto, f.moneda)}</td>
                      <td className={f.vencido > 0 ? 'num cxp-vencido' : 'num'}>{monto(f.vencido, f.moneda)}</td>
                      <td className="num ayuda">{(() => { const d = dinero.find((x) => x.moneda === f.moneda); return d ? monto(d.total, f.moneda) : '—'; })()}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          {propuestasAbiertas.length > 0 && (
            <p className="ayuda" style={{ padding: '8px 20px 16px' }}>
              {propuestasAbiertas.map((p, i) => <span key={p.id}>{i ? ' · ' : ''}<Link href={`/finanzas/pagos/${p.id}`}>{p.numero}</Link> {ESTADO_PROPUESTA[p.estado].toLowerCase()} ({monto(Number(p.total_bs), 'BOB')}{p.estado === 'por_firmar' ? `, firmas ${p.firmas} de ${p.firmas_requeridas}` : ''})</span>)}
            </p>
          )}
        </section>
      )}

      <TablaAntiguedad titulo="Por cobrar" filas={cobrar} vacio="Nadie nos debe." />
      <TablaAntiguedad titulo="Por pagar" filas={pagar} vacio="No debemos nada." />

      <div className="cxp-tarjetas">
        {[{ titulo: 'Más atrasados en pagarnos', filas: mayoresCobrar, valor: (s: (typeof saldos)[number]) => s.nos_deben, venc: (s: (typeof saldos)[number]) => s.vencido_cobrar },
          { titulo: 'A quién debemos más', filas: mayoresPagar, valor: (s: (typeof saldos)[number]) => s.les_debemos, venc: (s: (typeof saldos)[number]) => s.vencido_pagar }].map((b) => (
          <section key={b.titulo} className="tarjeta teso-tabla-tarjeta" style={{ flex: 1, minWidth: 300 }}>
            <div className="teso-tabla-cabeza"><h2>{b.titulo}</h2><Link href="/finanzas/terceros">Ver todos</Link></div>
            {b.filas.length === 0 ? <p className="ayuda" style={{ padding: '16px 20px' }}>{hayLecturasFallidas() ? 'No se pudo comprobar.' : 'Nada pendiente.'}</p> : (
              <table className="teso-tabla">
                <tbody>
                  {b.filas.map((s) => (
                    <tr key={`${s.tercero_id}-${s.moneda}`}>
                      <td><Link href={`/finanzas/terceros/${s.tercero_id}`}>{s.nombre}</Link></td>
                      <td className="num">{monto(b.valor(s), s.moneda)}{b.venc(s) > 0 && <div className="cxp-vencido">vencido {monto(b.venc(s), s.moneda)}</div>}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>
        ))}
      </div>
    </div>
    </>
  );
}
