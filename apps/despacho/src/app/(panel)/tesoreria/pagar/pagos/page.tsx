import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import FormularioAccion from '@/componentes/FormularioAccion';
import { ESTADO_OPERACION, fechaCorta, monto, type Moneda } from '@/lib/tesoreria';
import { MEDIO_PAGO_CXP, leerCuotasSaldo, type MedioPago } from '@/lib/cxp';
import PestanasTesoreria from '../../Pestanas';
import PropuestaPagos, { type CuentaSalida } from './PropuestaPagos';
import { anularPagoCxp } from '../acciones';

export const dynamic = 'force-dynamic';

interface Cuenta { id: string; banco: string; moneda: Moneda; ultimos4: string | null; clase: 'banco' | 'caja' }
interface Saldo { cuenta_id: string; saldo: number | string | null; saldo_inicial: number | string | null }
interface Pago {
  pago_id: string; numero: string; fecha: string; tercero: string; destino: 'proveedor' | 'retencion'; cuenta: string; medio: MedioPago;
  moneda: Moneda; monto: number; documentos: string | null; estado: 'vigente' | 'anulado'; libro_numero: string | null; libro_estado: string | null;
  registrado_por: string | null; puedo_anular: boolean;
}

/** ERP · E5b · Propuesta de pagos y pago agrupado (diseño «CxP - E5 propuesta de pagos y pago agrupado»). */
export default async function PaginaPagosCxp() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.gestionaTesoreria) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tesorería</h1><p>Tesorería la ven administración, gerencia y tesorería.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = hoyLaPaz();
  const [cuo, ctas, sal, pag, pend] = await Promise.all([
    supabase.rpc('cxp_cuotas_saldo', { p_fecha: hoy, p_tercero: null }),
    supabase.from('cuentas_bancarias').select('id, banco, moneda, ultimos4, clase').eq('activa', true).order('clase').order('banco'),
    supabase.rpc('tesoreria_saldos'),
    supabase.rpc('cxp_pagos_lista', { p_desde: null }),
    supabase.from('tesoreria_operaciones').select('id', { count: 'exact', head: true }).in('estado', ['por_aprobar', 'por_revisar']),
  ]);
  if (pag.error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Propuesta de pagos</h1><div className="mensaje-error">{mensajeLectura('esta información', pag.error)}</div></section></>;
  }
  const todas = leerCuotasSaldo(cuo.data).filter((c) => c.saldo > 0);
  const enDisputa = todas.filter((c) => c.en_disputa).length;
  const saldos = new Map(((sal.data ?? []) as Saldo[]).map((s) => [s.cuenta_id, s]));
  const cuentas: CuentaSalida[] = ((ctas.data ?? []) as Cuenta[]).map((c) => {
    const s = saldos.get(c.id);
    return {
      id: c.id, moneda: c.moneda, clase: c.clase,
      nombre: `${c.clase === 'caja' ? 'Caja · ' : ''}${c.banco} · ${c.moneda === 'USD' ? 'USD' : 'Bs'}${c.ultimos4 ? ` ••••${c.ultimos4}` : ''}`,
      // Sin saldo inicial vigente no hay saldo: se muestra «Falta», nunca cero.
      saldo: s && s.saldo_inicial !== null && s.saldo !== null ? Number(s.saldo) : null,
    };
  });
  const pagos = ((pag.data ?? []) as Pago[]).map((p) => ({ ...p, monto: Number(p.monto) }));

  return (
    <>
    <AvisoLectura />
    <div className="pagina-pedidos pagina-tesoreria">
      <div className="cabecera-pagina teso-cabecera">
        <div>
          <p className="teso-antetitulo">Gestión · Tesorería · Por pagar</p>
          <h1>Propuesta de pagos</h1>
          <p className="ayuda">Elija las cuotas aprobadas que se pagan hoy y de qué cuenta o caja sale el dinero. Cada tercero queda como un pago y un movimiento del libro.</p>
        </div>
        <div className="botones"><Link className="boton secundario" href="/tesoreria/pagar">Volver a Por pagar</Link></div>
      </div>
      <PestanasTesoreria activa="pagar" conteos={{ revisar: pend.count ?? 0 }} />

      <PropuestaPagos cuotas={todas} cuentas={cuentas} hoy={hoy} enDisputa={enDisputa} />

      <section className="tarjeta teso-tabla-tarjeta" aria-labelledby="titulo-pagos">
        <div className="teso-tabla-cabeza">
          <h2 id="titulo-pagos">Pagos de los últimos 60 días · {pagos.length}</h2>
          <span className="ayuda">Anular devuelve la deuda y corrige el libro solo (reversa si ya estaba confirmado).</span>
        </div>
        <div className="tabla-desplazable">
          <table className="teso-tabla">
            <thead><tr><th>Pago</th><th>Fecha</th><th>A quién</th><th>Documentos</th><th>Sale de</th><th className="num">Monto</th><th>Libro</th><th><span className="sr-only">Acciones</span></th></tr></thead>
            <tbody>
              {pagos.map((p) => (
                <tr key={p.pago_id} id={p.numero} className={p.estado === 'anulado' ? 'teso-fila-anulada' : undefined}>
                  <td data-etiqueta="Pago"><strong>{p.numero}</strong>{p.estado === 'anulado' && <><br /><span className="teso-chip">Anulado</span></>}</td>
                  <td data-etiqueta="Fecha">{fechaCorta(p.fecha)}</td>
                  <td data-etiqueta="A quién">{p.destino === 'retencion' ? `SIN (retención de ${p.tercero})` : p.tercero}</td>
                  <td data-etiqueta="Documentos">{p.documentos ?? '—'}</td>
                  <td data-etiqueta="Sale de">{p.cuenta}<br /><span className="ayuda">{MEDIO_PAGO_CXP[p.medio] ?? p.medio}</span></td>
                  <td data-etiqueta="Monto" className="num">{monto(p.monto, p.moneda)}</td>
                  <td data-etiqueta="Libro">{p.libro_numero
                    ? <>{p.libro_numero}<br /><span className="ayuda">{(ESTADO_OPERACION as Record<string, string>)[p.libro_estado ?? ''] ?? p.libro_estado}</span></>
                    : <span className="ayuda">Hasta el corte: no entra al libro</span>}</td>
                  <td data-etiqueta="Acciones">
                    {p.puedo_anular && (
                      <FormularioAccion accion={anularPagoCxp.bind(null, p.pago_id)} boton="Anular" claseBoton="boton secundario" clase="teso-form-linea"
                        confirmar={{ titulo: `¿Anular ${p.numero}?`, texto: 'La deuda vuelve a quedar pendiente y el libro se corrige solo.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo (al menos 10 letras)', minimo: 10 } }}>
                        <span />
                      </FormularioAccion>
                    )}
                  </td>
                </tr>
              ))}
              {!pagos.length && <tr><td colSpan={8} className="ayuda">Todavía no hay pagos registrados.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>
    </div>
    </>
  );
}
