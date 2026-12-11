'use client';
import { useMemo, useState } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { subirConAvance } from '@/lib/subir';
import { leerNumero } from '@/lib/numeros';
import { cifra, convertir, MEDIOS_ABONO, monto as dinero, nombreCuota, sugerirAplicacion, type CuotaCxc, type Moneda } from '@/lib/cobranzas';
import { formatoFecha } from '@/lib/pedidos';
import { registrarAbono, type RespuestaAbono } from '../acciones';

export interface CuentaOpcion { id: string; banco: string; moneda: Moneda; ultimos4: string }
export interface ClienteOpcion { id: string; nombre: string }

/**
 * Registrar abono (diseño «Cobranzas - C1 registrar abono»): comprobante y datos del depósito, aplicación a
 * las cuotas abiertas (sugerida: la vencida o la más próxima a vencer) y lo que sobra queda a cuenta del cliente.
 */
export default function FormularioAbono({
  clientes, cuentas, cuotas, clienteInicial, puedeConfirmar, hoy, tcHoy,
}: {
  clientes: ClienteOpcion[]; cuentas: CuentaOpcion[]; cuotas: CuotaCxc[]; clienteInicial: string | null;
  puedeConfirmar: boolean; hoy: string; tcHoy: number | null;
}) {
  const router = useRouter();
  const [cliente, setCliente] = useState(clienteInicial ?? '');
  const [fecha, setFecha] = useState(hoy);
  const [moneda, setMoneda] = useState<Moneda>('USD');
  const [montoTexto, setMontoTexto] = useState('');
  // Se elige sola solo si hay una única cuenta activa en esa moneda.
  const unicaCuenta = (m: Moneda) => { const l = cuentas.filter((c) => c.moneda === m); return l.length === 1 ? l[0]!.id : ''; };
  const [cuenta, setCuenta] = useState(() => unicaCuenta('USD'));
  const [medio, setMedio] = useState('transferencia');
  const [operacion, setOperacion] = useState('');
  const [bancoOrigen, setBancoOrigen] = useState('');
  const [ordenante, setOrdenante] = useState('');
  const [glosa, setGlosa] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [manual, setManual] = useState<Record<string, string> | null>(null);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [parecidos, setParecidos] = useState<Extract<RespuestaAbono, { ok: false }>['parecidos']>(undefined);
  const [ocupado, setOcupado] = useState(false);
  const [conConfirmar, setConConfirmar] = useState(false);
  const [rutaSubida, setRutaSubida] = useState<{ archivo: File; ruta: string } | null>(null);

  const monto = leerNumero(montoTexto);
  const montoOk = monto != null && !Number.isNaN(monto) && monto > 0 ? monto : 0;
  // El T/C del día solo sirve de vista previa: el servidor usa el del BCB de la fecha valor.
  const tc = tcHoy ?? 0;
  const abiertas = useMemo(() => cuotas.filter((q) => q.cliente_id === cliente && q.saldo > 0)
    .sort((a, b) => (a.vence_el ?? '9999').localeCompare(b.vence_el ?? '9999') || a.numero - b.numero), [cuotas, cliente]);
  const sugerido = useMemo(() => Object.fromEntries(sugerirAplicacion(montoOk, moneda, tc || 1, abiertas).map((a) => [a.cuota_id, a.monto])), [montoOk, moneda, tc, abiertas]);
  const aplicado: Record<string, number> = manual
    ? Object.fromEntries(Object.entries(manual).map(([k, v]) => [k, Math.max(leerNumero(v) ?? 0, 0) || 0]))
    : sugerido;
  const aplicadoEnAbono = abiertas.reduce((s, q) => s + convertir(aplicado[q.id] ?? 0, q.moneda, moneda, tc || 1), 0);
  const aCuenta = Math.round((montoOk - aplicadoEnAbono) * 100) / 100;
  const saldoAntes = abiertas.filter((q) => q.moneda === moneda).reduce((s, q) => s + q.saldo, 0);
  const saldoDespues = saldoAntes - abiertas.filter((q) => q.moneda === moneda).reduce((s, q) => s + (aplicado[q.id] ?? 0), 0);
  const conBanco = medio !== 'efectivo' && medio !== 'cheque';
  const cuentasMoneda = cuentas.filter((c) => c.moneda === moneda);
  const fmt = (f: string | null) => (f ? formatoFecha(f) : '');

  function marcar(id: string, on: boolean) {
    const base = manual ?? Object.fromEntries(abiertas.map((q) => [q.id, sugerido[q.id] ? cifra(sugerido[q.id]!) : '']));
    const q = abiertas.find((x) => x.id === id)!;
    setManual({ ...base, [id]: on ? cifra(Math.min(q.saldo, convertir(Math.max(aCuenta, 0), moneda, q.moneda, tc || 1)) || q.saldo) : '' });
  }

  async function guardar(confirmar: boolean, aceptarParecido = false) {
    setEstado(null);
    setConConfirmar(confirmar);
    if (!cliente) return setEstado({ tipo: 'error', texto: 'Elija el cliente.' });
    if (!montoOk) return setEstado({ tipo: 'error', texto: 'Escriba el monto del depósito.' });
    if (conBanco && !cuenta) return setEstado({ tipo: 'error', texto: 'Elija la cuenta de la empresa que recibió el depósito.' });
    if (cuenta && !cuentasMoneda.some((c) => c.id === cuenta)) return setEstado({ tipo: 'error', texto: 'La cuenta elegida no es de la moneda del depósito.' });
    if (aCuenta < -0.01) return setEstado({ tipo: 'error', texto: 'Lo aplicado a cuotas supera el monto del abono.' });
    if (abiertas.some((q) => q.moneda !== moneda && (aplicado[q.id] ?? 0) > 0) && !tc) {
      return setEstado({ tipo: 'error', texto: 'Falta el tipo de cambio del día para convertir el abono.' });
    }
    setOcupado(true);
    try {
      let ruta: string | null = null;
      if (archivo) {
        if (rutaSubida && rutaSubida.archivo === archivo && rutaSubida.ruta.startsWith(`${cliente}/`)) ruta = rutaSubida.ruta;
        else {
          const { prepararArchivo } = await import('@/lib/comprimir');
          setEstado({ tipo: 'avance', texto: 'Preparando el comprobante…' });
          const listo = await prepararArchivo(archivo);
          ruta = `${cliente}/${fecha}-${crypto.randomUUID()}.${listo.extension}`;
          await subirConAvance(ruta, listo.blob, listo.tipo, (p) => setEstado({ tipo: 'avance', texto: `Subiendo el comprobante… ${p} %` }), 'cobranzas');
          setRutaSubida({ archivo, ruta });
        }
      }
      setEstado({ tipo: 'avance', texto: 'Guardando el abono…' });
      const r = await registrarAbono({
        cliente_id: cliente, cuenta_id: conBanco ? cuenta : (cuenta || null), fecha_valor: fecha, moneda, monto: montoOk, medio,
        numero_operacion: operacion.trim() || null, banco_origen: bancoOrigen.trim() || null, ordenante: ordenante.trim() || null,
        glosa: glosa.trim() || null, comprobante_ruta: ruta, confirmar, aceptarParecido,
        aplicaciones: abiertas.map((q) => ({ cuota_id: q.id, monto: Math.round((aplicado[q.id] ?? 0) * 100) / 100 })).filter((a) => a.monto > 0),
      });
      if (!r.ok) {
        setParecidos(r.parecidos);
        setEstado({ tipo: 'error', texto: r.mensaje });
        return;
      }
      setEstado({ tipo: 'ok', texto: r.mensaje });
      router.push(`/cobranzas?cliente=${cliente}&guardado=1`);
      router.refresh();
    } catch (err) {
      setEstado({ tipo: 'error', texto: err instanceof Error ? err.message : 'No se pudo guardar el abono.' });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <div className="cob-rejilla">
      <div className="cob-principal">
        <section className="tarjeta cob-paso">
          <h2><span className="cob-numero-paso">1</span>Comprobante y datos del depósito</h2>
          <div className="cob-deposito">
            <label className="cob-archivo">
              <span className="etiqueta-campo">Comprobante (PDF o foto)</span>
              <input type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} />
              <small>{archivo ? `${archivo.name} · ${Math.round(archivo.size / 1024)} KB` : 'Opcional, pero recomendado. Desde C2 llegará solo desde WhatsApp.'}</small>
            </label>
            <div className="rejilla rejilla-3">
              <label>Cliente <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                <select value={cliente} onChange={(e) => { setCliente(e.target.value); setManual(null); }} required>
                  <option value="">Elija…</option>
                  {clientes.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                </select>
              </label>
              <label>Fecha valor <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                <input type="date" value={fecha} max={hoy} onChange={(e) => setFecha(e.target.value)} required />
              </label>
              <label>Medio
                <select value={medio} onChange={(e) => setMedio(e.target.value)}>
                  {MEDIOS_ABONO.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </select>
              </label>
              <label>Moneda
                <select value={moneda} onChange={(e) => { const m = e.target.value as Moneda; setMoneda(m); setCuenta(unicaCuenta(m)); setManual(null); }}>
                  <option value="USD">USD</option><option value="BOB">Bs</option>
                </select>
              </label>
              <label>Monto <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span>
                <input aria-required="true" className="cob-monto" inputMode="decimal" value={montoTexto} onChange={(e) => { setMontoTexto(e.target.value); setManual(null); }} placeholder="Ej. 32.220,00" autoComplete="off" />
              </label>
              <label>Cuenta de la empresa que recibió {conBanco && <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>}
                <select value={cuenta} onChange={(e) => setCuenta(e.target.value)} aria-required={conBanco || undefined}>
                  <option value="">{cuentasMoneda.length ? 'Elija…' : `Sin cuentas en ${moneda === 'USD' ? 'USD' : 'Bs'}`}</option>
                  {cuentasMoneda.map((c) => <option key={c.id} value={c.id}>{c.banco} · {c.moneda === 'USD' ? 'USD' : 'Bs'} · …{c.ultimos4}</option>)}
                </select>
              </label>
              <label>N.º de operación
                <input value={operacion} onChange={(e) => setOperacion(e.target.value)} maxLength={40} autoComplete="off" placeholder="Del comprobante" />
              </label>
              <label>Banco del cliente
                <input value={bancoOrigen} onChange={(e) => setBancoOrigen(e.target.value)} maxLength={80} placeholder="Opcional" />
              </label>
              <label>Ordenante
                <input value={ordenante} onChange={(e) => setOrdenante(e.target.value)} maxLength={120} placeholder="Quién depositó (opcional)" />
              </label>
            </div>
            <label>Glosa o nota
              <input value={glosa} onChange={(e) => setGlosa(e.target.value)} maxLength={300} placeholder="Ej. pago factura 70" />
            </label>
            {!cuentas.length && <p className="mensaje-error">No hay cuentas bancarias activas. Cárguelas en <Link href="/catalogos/cuentas-bancarias">Catálogos → Cuentas bancarias</Link>.</p>}
          </div>
        </section>

        <section className="tarjeta cob-paso">
          <div className="cob-paso-cabeza">
            <h2><span className="cob-numero-paso">2</span>Aplicar a cuotas abiertas</h2>
            <small>Sugerido: la cuota vencida o la más próxima a vencer</small>
          </div>
          {!cliente ? <p className="ayuda">Elija el cliente para ver sus cuotas abiertas.</p>
            : !abiertas.length ? <p className="ayuda">Este cliente no tiene cuotas abiertas: el abono queda a cuenta y se aplica después.</p>
              : (
                <ul className="cob-cuotas-aplicar">
                  {abiertas.map((q) => {
                    const v = manual ? manual[q.id] ?? '' : sugerido[q.id] ? cifra(sugerido[q.id]!) : '';
                    const on = (aplicado[q.id] ?? 0) > 0;
                    return (
                      <li key={q.id} className={on ? 'activa' : undefined}>
                        <input type="checkbox" checked={on} onChange={(e) => marcar(q.id, e.target.checked)} aria-label={`Aplicar a ${nombreCuota(q)}`} />
                        <div>
                          <strong>{nombreCuota(q)}</strong>
                          <small>{q.toneladas ? `${q.toneladas.toLocaleString('es-BO')} t · ` : ''}{q.vence_el ? `vence ${fmt(q.vence_el)}` : 'sin vencimiento aún'} · saldo {dinero(q.saldo, q.moneda)}</small>
                        </div>
                        <label className="cob-aplicar-monto">Aplicar ({q.moneda === 'USD' ? 'USD' : 'Bs'})
                          <input inputMode="decimal" value={v} onChange={(e) => setManual({ ...(manual ?? Object.fromEntries(abiertas.map((x) => [x.id, sugerido[x.id] ? cifra(sugerido[x.id]!) : '']))), [q.id]: e.target.value })} />
                        </label>
                      </li>
                    );
                  })}
                </ul>
              )}
          <p className="ayuda">Lo que no se aplica queda <strong>a cuenta del cliente</strong> y se aplica después desde la lista de abonos.</p>
        </section>
      </div>

      <aside className="cob-lateral">
        <div className="cob-resumen-verde">
          <span>Abono</span>
          <strong>{dinero(montoOk, moneda)}</strong>
          <div><span>Aplicado a cuotas</span><b>{cifra(aplicadoEnAbono)}</b></div>
          <div><span>A cuenta del cliente</span><b>{cifra(Math.max(aCuenta, 0))}</b></div>
          {cliente && <div><span>Saldo del cliente después</span><b>{dinero(Math.max(saldoDespues, 0), moneda, 0)}</b></div>}
          {moneda === 'BOB' && tc > 0 && <small>Referencia: T/C de hoy {tc.toLocaleString('es-BO')}. Se guarda con el T/C BCB de la fecha valor.</small>}
        </div>
        <div className="tarjeta cob-controles">
          <h3>Controles</h3>
          <p className={operacion.trim() ? 'ok' : 'neutro'}>{operacion.trim() ? '✓ Se revisa que el n.º de operación no esté registrado' : '· Sin n.º de operación: anótelo si figura en el comprobante'}</p>
          <p className={archivo ? 'ok' : 'neutro'}>{archivo ? '✓ Se revisa que el archivo no sea un comprobante repetido' : '· Sin comprobante adjunto'}</p>
          <p className={!conBanco || cuenta ? 'ok' : 'neutro'}>{!conBanco || cuenta ? '✓ La cuenta destino es de la empresa' : '· Elija la cuenta que recibió'}</p>
          <p className="aviso">! Mientras no se confirme en banco, el saldo baja como «declarado» hasta que Tesorería lo revise.</p>
        </div>
        {estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>}
        {parecidos && parecidos.length > 0 && (
          <div className="cob-parecidos" role="alert">
            <ul>{parecidos.map((p, i) => <li key={i}>{fmt(p.fecha_valor)} · {p.moneda === 'BOB' ? 'Bs' : 'USD'} {cifra(Number(p.monto))} · {p.numero_operacion ? `op. ${p.numero_operacion}` : 'sin n.º de operación'} · {p.estado}</li>)}</ul>
            <button type="button" className="boton secundario" disabled={ocupado} onClick={() => guardar(conConfirmar, true)}>Es otro depósito: guardar igual</button>
          </div>
        )}
        <div className="cob-botones">
          <button type="button" className="boton" disabled={ocupado} onClick={() => guardar(false)}>{ocupado ? 'Guardando…' : 'Guardar como declarado'}</button>
          {puedeConfirmar && <button type="button" className="boton secundario cob-boton-confirmar" disabled={ocupado} onClick={() => guardar(true)}>Guardar y confirmar en banco</button>}
          <small>Confirmar en banco: solo tesorería, gerencia y administrador. El comercial guarda como declarado.</small>
        </div>
      </aside>
    </div>
  );
}
