'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useMemo, useState } from 'react';
import { useRouter } from 'next/navigation';
import { subirConAvance } from '@/lib/subir';
import { fechaCorta, leerMonto, monto as dinero, type Moneda } from '@/lib/tesoreria';
import {
  MEDIO_PAGO_CXP, PRIORIDAD, pagosPorTercero, problemasPago, propuestaOrdenada, type CuotaSaldo, type Elegida, type MedioPago,
} from '@/lib/cxp';
import { pagarCuotasCxp } from '../acciones';

export interface CuentaSalida { id: string; nombre: string; moneda: Moneda; clase: 'banco' | 'caja'; saldo: number | null }
type Estado = { tipo: 'ok' | 'error' | 'avance'; texto: string } | null;
const aTexto = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

async function subirComprobante(archivo: File, fecha: string, avisar: (t: string) => void): Promise<string> {
  const { prepararArchivo } = await import('@/lib/comprimir');
  avisar('Preparando el comprobante…');
  const listo = await prepararArchivo(archivo);
  const ruta = `cxp/${fecha.slice(0, 4)}/${crypto.randomUUID()}.${listo.extension}`;
  await subirConAvance(ruta, listo.blob, listo.tipo, (p) => avisar(`Subiendo el comprobante… ${p} %`), 'tesoreria');
  return ruta;
}

/**
 * E5b · Propuesta de pagos y pago agrupado (diseño «CxP - E5 propuesta de pagos y pago agrupado»).
 * Se eligen cuotas aprobadas (sin disputa) y una cuenta; cada tercero queda como un pago y un movimiento del libro, por revisar.
 */
export default function PropuestaPagos({ cuotas, cuentas, hoy, enDisputa }: { cuotas: CuotaSaldo[]; cuentas: CuentaSalida[]; hoy: string; enDisputa: number }) {
  const router = useRouter();
  const [clave, setClave] = useState(() => crypto.randomUUID());
  const [hasta, setHasta] = useState('');
  const [elegidas, setElegidas] = useState<Record<string, string>>({});
  const [cuenta, setCuenta] = useState('');
  const [medio, setMedio] = useState<MedioPago>('transferencia');
  const [fecha, setFecha] = useState(hoy);
  const [referencia, setReferencia] = useState('');
  const [nota, setNota] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<Estado>(null);
  const [ocupado, setOcupado] = useState(false);

  const lista = useMemo(() => propuestaOrdenada(cuotas, hasta || null), [cuotas, hasta]);
  const cta = cuentas.find((c) => c.id === cuenta) ?? null;
  const sel: Elegida[] = cuotas.filter((c) => elegidas[c.cuota_id] !== undefined)
    .map((c) => ({ cuota: c, monto: leerMonto(elegidas[c.cuota_id]) ?? 0 }));
  const total = Math.round(sel.reduce((s, e) => s + e.monto, 0) * 100) / 100;
  const moneda: Moneda | null = sel[0]?.cuota.moneda ?? cta?.moneda ?? null;
  const grupos = pagosPorTercero(sel);
  const problemas = problemasPago(sel, cta, medio);
  const queda = cta && cta.saldo !== null ? Math.round((cta.saldo - total) * 100) / 100 : null;
  const cuentasMoneda = moneda ? cuentas.filter((c) => c.moneda === moneda) : cuentas;

  const alternar = (c: CuotaSaldo) => setElegidas((e) => {
    const n = { ...e };
    if (n[c.cuota_id] !== undefined) delete n[c.cuota_id]; else n[c.cuota_id] = aTexto(c.saldo);
    return n;
  });

  async function pagar() {
    setEstado(null);
    if (problemas.length) return setEstado({ tipo: 'error', texto: problemas[0]! });
    if (!referencia.trim() && !archivo) return setEstado({ tipo: 'error', texto: 'Anote la referencia (n.º de transacción o cheque) o adjunte el comprobante.' });
    setOcupado(true);
    try {
      const ruta = archivo ? await subirComprobante(archivo, fecha, (t) => setEstado({ tipo: 'avance', texto: t })) : null;
      setEstado({ tipo: 'avance', texto: 'Registrando el pago…' });
      const r = await pagarCuotasCxp({
        clave, cuenta_id: cta!.id, medio, fecha, referencia: referencia.trim() || null, nota: nota.trim() || null, comprobante_ruta: ruta,
        cuotas: sel.map((e) => ({ cuota_id: e.cuota.cuota_id, monto: e.monto })),
      });
      if (!r.ok) return setEstado({ tipo: 'error', texto: r.mensaje });
      setEstado({ tipo: 'ok', texto: r.mensaje });
      setClave(crypto.randomUUID());
      setElegidas({}); setReferencia(''); setNota(''); setArchivo(null);
      router.refresh();
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo registrar el pago.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="cxp-registrar">
      <section className="tarjeta teso-tabla-tarjeta cxp-principal" aria-labelledby="titulo-propuesta">
        <div className="teso-tabla-cabeza">
          <div>
            <h2 id="titulo-propuesta">Cuotas aprobadas por pagar · {lista.length}</h2>
            <p className="ayuda">Primero lo vencido y lo de prioridad alta. {enDisputa > 0 ? `${enDisputa} cuota${enDisputa === 1 ? '' : 's'} en disputa no se muestra${enDisputa === 1 ? '' : 'n'}: no se pagan hasta cerrar la disputa.` : ''}</p>
          </div>
          <label className="cxp-hasta">Vence hasta<input type="date" value={hasta} onChange={(e) => setHasta(e.target.value)} /></label>
        </div>
        <div className="tabla-desplazable">
          <table className="teso-tabla cxp-propuesta">
            <thead><tr><th><span className="sr-only">Elegir</span></th><th>Vence</th><th>A quién</th><th>Documento</th><th>Prioridad</th><th className="num">Queda</th><th className="num">Pagar</th></tr></thead>
            <tbody>
              {lista.map((c) => {
                const marcada = elegidas[c.cuota_id] !== undefined;
                const otraMoneda = moneda !== null && c.moneda !== moneda && !marcada;
                return (
                  <tr key={c.cuota_id} className={marcada ? 'cxp-elegida' : undefined}>
                    <td><input type="checkbox" aria-label={`Pagar ${c.documento} de ${c.tercero}`} checked={marcada} disabled={otraMoneda} onChange={() => alternar(c)} /></td>
                    <td><span className={c.vence_el < hoy ? 'cxp-vencido' : undefined}>{fechaCorta(c.vence_el)}</span></td>
                    <td>{c.tercero}{c.requiere_bancarizar && <> <span className="teso-chip teso-chip-oro">Por banco</span></>}</td>
                    <td>{c.documento}<br /><span className="ayuda">{c.concepto}</span></td>
                    <td>{PRIORIDAD[c.prioridad]}</td>
                    <td className="num">{dinero(c.saldo, c.moneda)}</td>
                    <td className="num">{marcada
                      ? <input inputMode="decimal" aria-label={`Monto a pagar de ${c.documento}`} value={elegidas[c.cuota_id]} onChange={(e) => setElegidas((x) => ({ ...x, [c.cuota_id]: e.target.value }))} />
                      : <span className="ayuda">—</span>}</td>
                  </tr>
                );
              })}
              {!lista.length && <tr><td colSpan={7} className="ayuda">No hay cuotas aprobadas por pagar{hasta ? ' hasta esa fecha' : ''}.</td></tr>}
            </tbody>
          </table>
        </div>
      </section>

      <aside className="cxp-lateral" aria-label="Pagar lo elegido">
        <section className="tarjeta teso-panel">
          <h2>Pagar lo elegido</h2>
          <div className="teso-form">
            <label>Sale de
              <select value={cuenta} onChange={(e) => { setCuenta(e.target.value); const c = cuentas.find((x) => x.id === e.target.value); if (c) setMedio(c.clase === 'caja' ? 'efectivo' : 'transferencia'); }}>
                <option value="">Elija la cuenta o caja…</option>
                {cuentasMoneda.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
              </select></label>
            <label>Cómo
              <select value={medio} onChange={(e) => setMedio(e.target.value as MedioPago)}>
                {(Object.keys(MEDIO_PAGO_CXP) as MedioPago[]).map((m) => <option key={m} value={m}>{MEDIO_PAGO_CXP[m]}</option>)}
              </select></label>
            <label>Fecha del pago<input type="date" value={fecha} max={hoy} onChange={(e) => setFecha(e.target.value)} /></label>
            <label>Referencia (n.º de transacción o cheque)<input value={referencia} maxLength={120} onChange={(e) => setReferencia(e.target.value)} /></label>
            <label>Comprobante (foto o PDF)<input className="teso-archivo" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></label>
            <label>Nota<input value={nota} maxLength={500} onChange={(e) => setNota(e.target.value)} placeholder="Opcional" /></label>
          </div>
          <dl className="cxp-cuenta-saldo">
            <div><dt>Saldo hoy</dt><dd>{cta ? (cta.saldo === null ? 'Falta el saldo inicial' : dinero(cta.saldo, cta.moneda)) : '—'}</dd></div>
            <div><dt>Se paga</dt><dd>{moneda ? dinero(total, moneda) : '—'}</dd></div>
            <div className={queda !== null && queda < 0 ? 'cxp-negativo' : undefined}><dt>Queda después</dt><dd>{queda !== null && cta ? dinero(queda, cta.moneda) : '—'}</dd></div>
          </dl>
          {grupos.length > 0 && (
            <div>
              <p className="ayuda">Quedará {grupos.length === 1 ? 'un movimiento' : `${grupos.length} movimientos`} en el libro, uno por tercero, «Por revisar»:</p>
              <ul className="cxp-grupos">
                {grupos.map((g) => <li key={g.clave}><span>{g.destino === 'retencion' ? 'SIN (retención)' : g.tercero}<br /><small>{g.documentos.join(', ')}</small></span><strong>{moneda ? dinero(g.monto, moneda) : g.monto}</strong></li>)}
              </ul>
            </div>
          )}
          {queda !== null && queda < 0 && <p className="ayuda">La cuenta no alcanza según el libro. {cta?.clase === 'caja' ? 'Una caja no puede quedar en negativo al confirmar.' : 'Revise el saldo en el banco antes de pagar.'}</p>}
          {sel.length > 0 && problemas.length > 0 && <ul className="mensaje-error cxp-problemas">{problemas.map((p) => <li key={p}>{p}</li>)}</ul>}
          {estado && <p className={estado.tipo === 'error' ? 'mensaje-error' : estado.tipo === 'ok' ? 'mensaje-ok' : 'ayuda'} role={estado.tipo === 'error' ? 'alert' : 'status'}>{estado.texto}</p>}
          <button type="button" className="boton" disabled={ocupado || !sel.length} onClick={pagar}>{ocupado ? 'Registrando…' : `Pagar lo elegido${sel.length ? ` (${sel.length})` : ''}`}</button>
          <p className="ayuda">Registrar el pago no lo confirma: otra persona lo revisa en Tesorería → Por revisar cuando lo ve en el banco o en la caja.</p>
        </section>
      </aside>
    </div>
  );
}
