import { esFuncionFaltante, mensajeLectura } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerCuotas } from '@/lib/cobranzasServidor';
import { formatoFecha } from '@/lib/pedidos';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { estadoCuota, monto, SEMAFORO, TERMINOS, type Semaforo } from '@/lib/cobranzas';
import FormularioAccion from '@/componentes/FormularioAccion';
import { generarCuotas, unirSaldoInicial } from '@/app/(panel)/cobranzas/acciones';

/**
 * Cobranzas C1b · tarjeta «Pagos» de la ficha del pedido. Quien ve las cuentas del cliente ve las cuotas con su saldo;
 * el resto del personal (logística, almacén, producción) ve solo el semáforo, sin montos. Sin la migración, no muestra nada.
 */
export default async function PagosPedido({ pedido, cliente }: { pedido: string; cliente: string }) {
  const supabase = await crearClienteServidor();
  const [{ data: ve, error: eVe }, { data: sem, error: eSem }] = await Promise.all([
    supabase.rpc('ve_cobranzas', { p_cliente: cliente }),
    supabase.rpc('semaforo_pago_pedido', { p_pedido: pedido }),
  ]);
  const falla = [eVe, eSem].find((e) => e && !esFuncionFaltante(e) && e.code !== '42501');
  if (falla) return <section className="tarjeta cob-pagos-pedido"><h2>Pagos</h2><p className="mensaje-error">{mensajeLectura('el estado de los pagos', falla)} No significa que el pedido esté pagado ni que no tenga cuotas.</p></section>;
  if (eVe) return null;
  const semaforo = SEMAFORO[(sem as Semaforo | null) ?? 'sin_cuotas'] ?? SEMAFORO.sin_cuotas;
  if (!ve) {
    return (
      <section className="tarjeta cob-pagos-pedido" aria-labelledby="titulo-pagos">
        <div className="cob-paso-cabeza"><h2 id="titulo-pagos">Pagos</h2><span className={semaforo.clase}>{semaforo.texto}</span></div>
        <p className="ayuda">Solo el estado del pago; los montos los ve Cobranzas.</p>
      </section>
    );
  }
  const [{ data, error: eCuotas }, { data: delCliente }, { data: gestiona }, { data: cond }, ciclo] = await Promise.all([
    supabase.rpc('cuotas_cxc', { p_cliente: null, p_pedido: pedido }),
    supabase.rpc('cuotas_cxc', { p_cliente: cliente, p_pedido: null }),
    supabase.rpc('gestiona_cobranzas'),
    supabase.from('condiciones_pedido').select('precio_t').eq('pedido_id', pedido).maybeSingle(),
    // F3: sin su migración o sin acceso a ventas da error y no se ofrece el enlace.
    supabase.rpc('erp_ciclo_pedido', { p_id: pedido }),
  ]);
  if (eCuotas) return <section className="tarjeta cob-pagos-pedido"><h2>Pagos</h2><p className="mensaje-error">{mensajeLectura('las cuotas del pedido', eCuotas)} No significa que no tenga cuotas.</p></section>;
  const cuotas = leerCuotas(data);
  // R2 · facturas de antes del sistema de este cliente que aún no están unidas a un pedido.
  const saldosSueltos = gestiona ? leerCuotas(delCliente).filter((q) => q.origen === 'saldo_inicial' && !q.pedido_id) : [];
  const sinPrecio = !cond;
  const unir = saldosSueltos.length > 0 && (
    <div className="cob-unir-saldo">
      <strong>Saldos iniciales de este cliente sin pedido</strong>
      <small>Si la factura corresponde a este pedido, únala a su cuota para no cobrar dos veces. Si cubre solo una parte del pedido, use «Armar cuotas con la factura».</small>
      {!cuotas.length && !sinPrecio && <Link className="boton secundario boton-chico" href={`/cobranzas/pedido/${pedido}`}>Armar cuotas con la factura (parte del pedido)</Link>}
      {saldosSueltos.map((s) => (
        <FormularioAccion key={s.id} accion={unirSaldoInicial.bind(null, s.id, pedido)} boton={`Unir factura ${s.factura_numero ?? ''} a este pedido`}
          claseBoton="boton boton-chico" clase="cob-unir-fila"
          confirmar={`¿Unir la factura ${s.factura_numero ?? ''} (${monto(s.monto, s.moneda)}) a la cuota del pedido que vale lo mismo? El saldo inicial queda anulado y sus pagos pasan a la cuota.`}>
          <span>Factura {s.factura_numero} · {monto(s.monto, s.moneda)}{s.vence_el ? ` · vence ${formatoFecha(s.vence_el)}` : ''}</span>
        </FormularioAccion>
      ))}
    </div>
  );
  const hoy = hoyLaPaz();
  const total = cuotas.reduce((s, q) => s + q.monto + q.ajustes, 0);
  // K1 · la barra cuenta solo lo confirmado en banco; lo avisado se muestra aparte.
  const pagado = cuotas.reduce((s, q) => s + q.pagado_confirmado, 0);
  const porConfirmar = cuotas.reduce((s, q) => s + Math.max(q.pagado - q.pagado_confirmado, 0), 0);
  const pct = total > 0 ? Math.min(Math.round((pagado / total) * 100), 100) : 0;
  const moneda = cuotas[0]?.moneda ?? 'USD';
  return (
    <section className="tarjeta cob-pagos-pedido" aria-labelledby="titulo-pagos">
      <div className="cob-paso-cabeza">
        <h2 id="titulo-pagos">Pagos</h2>
        <span className={semaforo.clase}>{semaforo.texto}</span>
      </div>
      {!ciclo.error && ciclo.data && <p className="ayuda"><Link href={`/erp/ventas/ciclo/${pedido}`}>Ver el pedido hasta el cobro</Link>: despachos, facturas y saldo.</p>}
      {!cuotas.length ? (
        <>
          {sinPrecio
            ? <p className="mensaje-error">Este pedido no tiene precio cargado: no se pueden generar cuotas. El comercial debe cargar las condiciones comerciales.</p>
            : <p className="ayuda">Sin cuotas de cobro todavía.</p>}
          {gestiona && !sinPrecio && !saldosSueltos.length && (
            <FormularioAccion accion={generarCuotas.bind(null, pedido)} boton="Generar cuotas según los términos" claseBoton="boton boton-chico"
              confirmar="¿Generar las cuotas de este pedido según sus términos de pago?"><span /></FormularioAccion>
          )}
          {unir}
          {!gestiona && <p className="ayuda">Una factura de antes del sistema se carga como saldo inicial en <Link href={`/cobranzas?cliente=${cliente}`}>Cobranzas</Link>.</p>}
        </>
      ) : (
        <>
          <div className="cob-barra" role="img" aria-label={`Pagado ${pct} %`}><span style={{ width: `${pct}%` }} /></div>
          <p className="ayuda">Pagado y confirmado {monto(pagado, moneda, 0)} de {monto(total, moneda, 0)} ({pct} %) · por cobrar {monto(Math.max(total - pagado, 0), moneda, 0)}{porConfirmar > 0 ? ` · ${monto(porConfirmar, moneda, 0)} avisado, por confirmar en banco` : ''}</p>
          {cuotas.map((q) => {
            const e = estadoCuota(q, hoy);
            return (
              <div key={q.id} className={`cob-mini-cuota ${e.tono}`}>
                <div><strong>Cuota {q.numero}{q.toneladas ? ` · ${q.toneladas.toLocaleString('es-BO')} t` : ''}</strong><strong>{q.saldo <= 0 ? 'Pagada' : monto(q.saldo, q.moneda, 0)}</strong></div>
                <small>{[TERMINOS[q.termino], q.vence_hecho, q.factura_numero ? `Factura ${q.factura_numero}` : 'sin factura', q.vence_el ? `vence ${formatoFecha(q.vence_el)}` : null, e.texto].filter(Boolean).join(' · ')}</small>
              </div>
            );
          })}
          {unir}
          <p className="cob-acciones">
            {gestiona && <Link className="boton secundario boton-chico" href={`/cobranzas/pedido/${pedido}`}>Dividir o corregir cuotas</Link>}
            <Link className="boton secundario boton-chico" href={`/cobranzas/facturas/pedido/${pedido}`}>Facturas del pedido</Link>
            <Link href={`/cobranzas?cliente=${cliente}`}>Ver estado de cuenta del cliente</Link>
          </p>
        </>
      )}
    </section>
  );
}
