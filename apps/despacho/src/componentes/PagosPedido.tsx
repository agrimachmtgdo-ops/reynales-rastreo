import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerCuotas } from '@/lib/cobranzasServidor';
import { formatoFecha } from '@/lib/pedidos';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { estadoCuota, monto, SEMAFORO, TERMINOS, type Semaforo } from '@/lib/cobranzas';

/**
 * Cobranzas C1b · tarjeta «Pagos» de la ficha del pedido. Quien ve las cuentas del cliente ve las cuotas con su saldo;
 * el resto del personal (logística, almacén, producción) ve solo el semáforo, sin montos. Sin la migración, no muestra nada.
 */
export default async function PagosPedido({ pedido, cliente }: { pedido: string; cliente: string }) {
  const supabase = await crearClienteServidor();
  const [{ data: ve, error: eVe }, { data: sem }] = await Promise.all([
    supabase.rpc('ve_cobranzas', { p_cliente: cliente }),
    supabase.rpc('semaforo_pago_pedido', { p_pedido: pedido }),
  ]);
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
  const { data } = await supabase.rpc('cuotas_cxc', { p_cliente: null, p_pedido: pedido });
  const cuotas = leerCuotas(data);
  const hoy = hoyLaPaz();
  const total = cuotas.reduce((s, q) => s + q.monto + q.ajustes, 0);
  const pagado = cuotas.reduce((s, q) => s + q.pagado, 0);
  const pct = total > 0 ? Math.min(Math.round((pagado / total) * 100), 100) : 0;
  const moneda = cuotas[0]?.moneda ?? 'USD';
  return (
    <section className="tarjeta cob-pagos-pedido" aria-labelledby="titulo-pagos">
      <div className="cob-paso-cabeza">
        <h2 id="titulo-pagos">Pagos</h2>
        <span className={semaforo.clase}>{semaforo.texto}</span>
      </div>
      {!cuotas.length ? (
        <p className="ayuda">Sin cuotas de cobro. Se crean al confirmar el pedido con sus condiciones comerciales; una factura de antes del sistema se carga como saldo inicial en <Link href={`/cobranzas?cliente=${cliente}`}>Cobranzas</Link>.</p>
      ) : (
        <>
          <div className="cob-barra" role="img" aria-label={`Pagado ${pct} %`}><span style={{ width: `${pct}%` }} /></div>
          <p className="ayuda">Pagado {monto(pagado, moneda, 0)} de {monto(total, moneda, 0)} ({pct} %) · por cobrar {monto(Math.max(total - pagado, 0), moneda, 0)}</p>
          {cuotas.map((q) => {
            const e = estadoCuota(q, hoy);
            return (
              <div key={q.id} className={`cob-mini-cuota ${e.tono}`}>
                <div><strong>Cuota {q.numero}{q.toneladas ? ` · ${q.toneladas.toLocaleString('es-BO')} t` : ''}</strong><strong>{q.saldo <= 0 ? 'Pagada' : monto(q.saldo, q.moneda, 0)}</strong></div>
                <small>{[TERMINOS[q.termino], q.vence_hecho, q.factura_numero ? `Factura ${q.factura_numero}` : 'sin factura', q.vence_el ? `vence ${formatoFecha(q.vence_el)}` : null, e.texto].filter(Boolean).join(' · ')}</small>
              </div>
            );
          })}
          <p><Link href={`/cobranzas?cliente=${cliente}`}>Ver estado de cuenta del cliente</Link></p>
        </>
      )}
    </section>
  );
}
