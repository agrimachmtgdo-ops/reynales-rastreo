'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useMemo, useState } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { subirConAvance } from '@/lib/subir';
import {
  avisoTipoCambio, controlSalida, leerMonto, monto as dinero, montoRecibido, type Limites, type Moneda,
} from '@/lib/tesoreria';
import { registrarMovimiento, registrarTransferencia, type RespuestaLibro } from '../accionesLibro';

export interface CuentaOpcion { id: string; banco: string; moneda: Moneda; ultimos4: string | null; clase: 'banco' | 'caja' }
export interface ConceptoOpcion { id: string; codigo: string; nombre: string; tipo: 'ingreso' | 'egreso' | 'neutro'; pide_centro: boolean }
export interface CentroOpcion { id: string; codigo: string; nombre: string }
export interface TerceroOpcion { id: string; nombre: string }

type Estado = { tipo: 'ok' | 'error' | 'avance'; texto: string } | null;
const CORTA: Record<Moneda, string> = { USD: 'USD', BOB: 'Bs' };
const nombreCuenta = (c: CuentaOpcion) => `${c.banco} · ${CORTA[c.moneda]}${c.ultimos4 ? ` ••••${c.ultimos4}` : ''}`;

/** Sube el comprobante a «tesoreria/mov/AAAA/<uuid>.<ext>» y devuelve la ruta. */
async function subirComprobante(archivo: File, fecha: string, avisar: (t: string) => void): Promise<string> {
  const { prepararArchivo } = await import('@/lib/comprimir');
  avisar('Preparando el comprobante…');
  const listo = await prepararArchivo(archivo);
  const ruta = `mov/${fecha.slice(0, 4)}/${crypto.randomUUID()}.${listo.extension}`;
  await subirConAvance(ruta, listo.blob, listo.tipo, (p) => avisar(`Subiendo el comprobante… ${p} %`), 'tesoreria');
  return ruta;
}

function Mensaje({ estado }: { estado: Estado }) {
  if (!estado) return null;
  return <p className={estado.tipo === 'error' ? 'mensaje-error' : estado.tipo === 'ok' ? 'mensaje-ok' : 'ayuda'} role={estado.tipo === 'error' ? 'alert' : 'status'}>{estado.texto}</p>;
}

/**
 * E2a · Registrar en el libro (diseño «Tesorería - E2 registrar movimiento y transferencia»).
 * Izquierda: cobro o pago manual. Derecha: transferencia entre cuentas propias (misma moneda o cambio de moneda).
 */
export default function RegistrarLibro({ cuentas, conceptos, centros, terceros, hoy, minFecha, tcHoy, limites, enfoque }: {
  cuentas: CuentaOpcion[]; conceptos: ConceptoOpcion[]; centros: CentroOpcion[]; terceros: TerceroOpcion[];
  hoy: string; minFecha: string | null; tcHoy: number | null; limites: Limites; enfoque: 'movimiento' | 'transferencia';
}) {
  return (
    <div className="teso-registrar">
      <Movimiento cuentas={cuentas} conceptos={conceptos} centros={centros} terceros={terceros} hoy={hoy} minFecha={minFecha} tcHoy={tcHoy} limites={limites} />
      <Transferencia cuentas={cuentas} hoy={hoy} minFecha={minFecha} tcHoy={tcHoy} limites={limites} enfoque={enfoque === 'transferencia'} />
    </div>
  );
}

function Movimiento({ cuentas, conceptos, centros, terceros, hoy, minFecha, tcHoy, limites }: {
  cuentas: CuentaOpcion[]; conceptos: ConceptoOpcion[]; centros: CentroOpcion[]; terceros: TerceroOpcion[];
  hoy: string; minFecha: string | null; tcHoy: number | null; limites: Limites;
}) {
  const router = useRouter();
  const [clave, setClave] = useState(() => crypto.randomUUID());
  const [direccion, setDireccion] = useState<'entra' | 'sale'>('sale');
  const [cuenta, setCuenta] = useState('');
  const [fecha, setFecha] = useState(hoy);
  const [montoTxt, setMontoTxt] = useState('');
  const [tercero, setTercero] = useState('');
  const [concepto, setConcepto] = useState('');
  const [centro, setCentro] = useState('');
  const [referencia, setReferencia] = useState('');
  const [nota, setNota] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<Estado>(null);
  const [ocupado, setOcupado] = useState(false);

  const c = cuentas.find((x) => x.id === cuenta) ?? null;
  const montoOk = leerMonto(montoTxt);
  const lista = conceptos.filter((x) => x.tipo === (direccion === 'entra' ? 'ingreso' : 'egreso'));
  const con = lista.find((x) => x.id === concepto) ?? null;
  const equivalente = montoOk && c ? (c.moneda === 'USD' ? (tcHoy ? montoOk * tcHoy : null) : montoOk) : null;
  const control = direccion === 'sale' && equivalente !== null ? controlSalida(equivalente, limites) : null;

  async function guardar() {
    setEstado(null);
    if (!c) return setEstado({ tipo: 'error', texto: 'Elija la cuenta o caja.' });
    if (!montoOk || montoOk <= 0) return setEstado({ tipo: 'error', texto: 'Escriba un monto mayor a cero.' });
    if (!con) return setEstado({ tipo: 'error', texto: 'Elija el concepto.' });
    if (con.pide_centro && !centro) return setEstado({ tipo: 'error', texto: 'Elija el centro de costo.' });
    if (!referencia.trim() && !archivo) return setEstado({ tipo: 'error', texto: 'Anote la referencia o adjunte el comprobante.' });
    setOcupado(true);
    try {
      const ruta = archivo ? await subirComprobante(archivo, fecha, (t) => setEstado({ tipo: 'avance', texto: t })) : null;
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r: RespuestaLibro = await registrarMovimiento({
        clave, direccion, cuenta_id: c.id, fecha, monto: montoOk, tercero_id: tercero || null, concepto_id: con.id,
        centro_id: con.pide_centro ? centro || null : null, referencia: referencia.trim() || null, nota: nota.trim() || null, comprobante_ruta: ruta,
      });
      if (!r.ok) return setEstado({ tipo: 'error', texto: r.mensaje });
      setEstado({ tipo: 'ok', texto: r.mensaje });
      setClave(crypto.randomUUID());
      setMontoTxt(''); setReferencia(''); setNota(''); setArchivo(null); setTercero('');
      router.refresh();
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo guardar.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <section className="tarjeta teso-panel" aria-labelledby="titulo-movimiento">
      <h2 id="titulo-movimiento">Cobro o pago manual</h2>
      <div className="segmento-estado teso-alternar" role="group" aria-label="Dirección">
        <button type="button" className={direccion === 'entra' ? 'activo' : undefined} aria-pressed={direccion === 'entra'} onClick={() => { setDireccion('entra'); setConcepto(''); }}>Entra dinero</button>
        <button type="button" className={direccion === 'sale' ? 'activo' : undefined} aria-pressed={direccion === 'sale'} onClick={() => { setDireccion('sale'); setConcepto(''); }}>Sale dinero</button>
      </div>
      <div className="teso-form teso-form-2">
        <label>Cuenta o caja
          <select value={cuenta} onChange={(e) => setCuenta(e.target.value)} required>
            <option value="">Elija…</option>
            {cuentas.map((x) => <option key={x.id} value={x.id}>{nombreCuenta(x)}</option>)}
          </select></label>
        <label>Fecha en el banco o caja<input type="date" value={fecha} min={minFecha ?? undefined} max={hoy} onChange={(e) => setFecha(e.target.value)} required /></label>
        <label>Monto{c ? ` (${CORTA[c.moneda]})` : ''}<input inputMode="decimal" value={montoTxt} onChange={(e) => setMontoTxt(e.target.value)} placeholder="Ej. 1.250,00" required /></label>
        <label>{direccion === 'entra' ? 'De quién (tercero)' : 'A quién (tercero)'}
          <select value={tercero} onChange={(e) => setTercero(e.target.value)}>
            <option value="">Sin tercero</option>
            {terceros.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
          </select></label>
        <label>Concepto
          <select value={concepto} onChange={(e) => setConcepto(e.target.value)} required>
            <option value="">Elija…</option>
            {lista.map((x) => <option key={x.id} value={x.id}>{x.codigo} · {x.nombre}</option>)}
          </select></label>
        {(!con || con.pide_centro) && (
          <label>Centro de costo
            <select value={centro} onChange={(e) => setCentro(e.target.value)}>
              <option value="">Elija…</option>
              {centros.map((x) => <option key={x.id} value={x.id}>{x.codigo} · {x.nombre}</option>)}
            </select></label>
        )}
        <label>Referencia (n.º de transacción, recibo o factura)<input value={referencia} maxLength={120} onChange={(e) => setReferencia(e.target.value)} /></label>
        <label>Comprobante (foto o PDF)<input className="teso-archivo" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></label>
        <label className="teso-ancho">Nota<input value={nota} maxLength={500} onChange={(e) => setNota(e.target.value)} placeholder="Opcional: lo que ayude a reconocerlo" /></label>
      </div>
      {control && control.aprobaciones > 0 && (
        <div className="teso-aviso" role="note"><p>
          {c?.clase === 'caja' && equivalente !== null && equivalente >= limites.una_aprobacion
            ? `Una caja paga hasta Bs ${limites.una_aprobacion.toLocaleString('es-BO')} por gasto. Este pago se guarda «Por aprobar». `
            : 'Este pago se guarda «Por aprobar». '}
          {control.texto}
        </p></div>
      )}
      {c?.moneda === 'USD' && direccion === 'sale' && !tcHoy && <p className="ayuda">Sin tipo de cambio del día: el control se calcula en la base con el último cargado.</p>}
      <Mensaje estado={estado} />
      <div className="teso-pie">
        <span className="ayuda">{control && control.aprobaciones > 0 ? 'No suma al saldo hasta que lo aprueben.' : 'Queda «Por revisar» hasta que otra persona lo compare con el comprobante. Recién ahí suma al saldo.'}</span>
        <button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : 'Guardar movimiento'}</button>
      </div>
    </section>
  );
}

function Transferencia({ cuentas, hoy, minFecha, tcHoy, limites, enfoque }: {
  cuentas: CuentaOpcion[]; hoy: string; minFecha: string | null; tcHoy: number | null; limites: Limites; enfoque: boolean;
}) {
  const router = useRouter();
  const [clave, setClave] = useState(() => crypto.randomUUID());
  const [origen, setOrigen] = useState('');
  const [destino, setDestino] = useState('');
  const [fecha, setFecha] = useState(hoy);
  const [montoTxt, setMontoTxt] = useState('');
  const [tcTxt, setTcTxt] = useState(tcHoy ? String(tcHoy).replace('.', ',') : '');
  const [confirmarTc, setConfirmarTc] = useState(false);
  const [comisionTxt, setComisionTxt] = useState('');
  const [comisionEn, setComisionEn] = useState<'origen' | 'destino'>('origen');
  const [mismoDia, setMismoDia] = useState(true);
  const [esperada, setEsperada] = useState('');
  const [referencia, setReferencia] = useState('');
  const [nota, setNota] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<Estado>(null);
  const [ocupado, setOcupado] = useState(false);

  const a = cuentas.find((x) => x.id === origen) ?? null;
  const b = cuentas.find((x) => x.id === destino) ?? null;
  const cambio = !!(a && b && a.moneda !== b.moneda);
  const montoOk = leerMonto(montoTxt);
  const tc = cambio ? leerMonto(tcTxt) : null;
  const recibe = a && b ? montoRecibido(montoOk, a.moneda, b.moneda, tc) : null;
  const aviso = cambio ? avisoTipoCambio(tc, tcHoy) : null;
  const equivalente = useMemo(() => (montoOk && a ? (a.moneda === 'USD' ? (tcHoy ? montoOk * tcHoy : null) : montoOk) : null), [montoOk, a, tcHoy]);
  const control = equivalente !== null ? controlSalida(equivalente, limites) : null;
  const comCuenta = comisionEn === 'origen' ? a : b;

  async function guardar() {
    setEstado(null);
    if (!a || !b) return setEstado({ tipo: 'error', texto: 'Elija la cuenta de salida y la de entrada.' });
    if (a.id === b.id) return setEstado({ tipo: 'error', texto: 'Elija dos cuentas distintas.' });
    if (!montoOk || montoOk <= 0) return setEstado({ tipo: 'error', texto: 'Escriba el monto que sale.' });
    if (cambio && !tc) return setEstado({ tipo: 'error', texto: 'Escriba el tipo de cambio pactado (Bs por dólar).' });
    if (aviso && tc !== null && tc < 1) return setEstado({ tipo: 'error', texto: aviso });
    if (aviso && !confirmarTc) return setEstado({ tipo: 'error', texto: aviso });
    if (!mismoDia && !esperada) return setEstado({ tipo: 'error', texto: 'Escriba la fecha esperada de llegada.' });
    setOcupado(true);
    try {
      const ruta = archivo ? await subirComprobante(archivo, fecha, (t) => setEstado({ tipo: 'avance', texto: t })) : null;
      setEstado({ tipo: 'avance', texto: 'Guardando…' });
      const r = await registrarTransferencia({
        clave, cuenta_origen: a.id, cuenta_destino: b.id, fecha, monto: montoOk, tc: cambio ? tc : null, confirmar_tc: confirmarTc,
        comision: leerMonto(comisionTxt), comision_en: comisionEn, fecha_esperada: mismoDia ? null : esperada,
        referencia: referencia.trim() || null, nota: nota.trim() || null, comprobante_ruta: ruta,
      });
      if (!r.ok) return setEstado({ tipo: 'error', texto: r.mensaje });
      setEstado({ tipo: 'ok', texto: r.mensaje });
      setClave(crypto.randomUUID());
      setMontoTxt(''); setComisionTxt(''); setReferencia(''); setNota(''); setArchivo(null); setConfirmarTc(false);
      router.refresh();
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, 'No se pudo guardar.') });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <section id="transferencia" className={`tarjeta teso-panel${enfoque ? ' teso-panel-enfoque' : ''}`} aria-labelledby="titulo-transferencia">
      <h2 id="titulo-transferencia">Transferencia entre cuentas propias</h2>
      <p className="ayuda">{cambio ? 'Cambio de moneda: sale en una moneda y entra en la otra al tipo de cambio pactado.' : 'Misma moneda: el mismo monto sale de una cuenta y entra en la otra.'}</p>
      <div className="teso-form teso-form-2">
        <label>Sale de
          <select value={origen} onChange={(e) => setOrigen(e.target.value)} required>
            <option value="">Elija…</option>
            {cuentas.map((x) => <option key={x.id} value={x.id}>{nombreCuenta(x)}</option>)}
          </select>
          {a && montoOk ? <span className="ayuda-campo">Envía {dinero(montoOk, a.moneda)}</span> : null}</label>
        <label>Entra a
          <select value={destino} onChange={(e) => setDestino(e.target.value)} required>
            <option value="">Elija…</option>
            {cuentas.filter((x) => x.id !== origen).map((x) => <option key={x.id} value={x.id}>{nombreCuenta(x)}</option>)}
          </select>
          {b && recibe ? <span className="ayuda-campo">Recibe {dinero(recibe, b.moneda)}</span> : null}</label>
        <label>Fecha de salida<input type="date" value={fecha} min={minFecha ?? undefined} max={hoy} onChange={(e) => setFecha(e.target.value)} required /></label>
        <label>Monto enviado{a ? ` (${CORTA[a.moneda]})` : ''}<input inputMode="decimal" value={montoTxt} onChange={(e) => setMontoTxt(e.target.value)} placeholder="Ej. 20.000,00" required /></label>
        {cambio && (
          <>
            <label>T/C pactado (Bs por dólar)<input inputMode="decimal" value={tcTxt} onChange={(e) => { setTcTxt(e.target.value); setConfirmarTc(false); }} />
              <span className="ayuda-campo">{tcHoy ? `Referencia del día: ${tcHoy.toLocaleString('es-BO')}` : 'Sin tipo de cambio de referencia cargado'}</span></label>
            <label>Monto recibido{b ? ` (${CORTA[b.moneda]})` : ''}<input readOnly value={recibe !== null ? recibe.toLocaleString('es-BO', { minimumFractionDigits: 2 }) : ''} /></label>
          </>
        )}
        <label>Comisión del banco (aparte){comCuenta ? ` (${CORTA[comCuenta.moneda]})` : ''}<input inputMode="decimal" value={comisionTxt} onChange={(e) => setComisionTxt(e.target.value)} placeholder="0,00" />
          <span className="ayuda-campo">Concepto «Comisiones bancarias», centro ADM-001.</span></label>
        <label>La cobró
          <select value={comisionEn} onChange={(e) => setComisionEn(e.target.value as 'origen' | 'destino')}>
            <option value="origen">La cuenta que envía</option><option value="destino">La cuenta que recibe</option>
          </select></label>
        <div className="teso-campo">
          <span className="etiqueta-campo">¿Llegó el mismo día?</span>
          <div className="segmento-estado teso-alternar" role="group" aria-label="¿Llegó el mismo día?">
            <button type="button" className={mismoDia ? 'activo' : undefined} aria-pressed={mismoDia} onClick={() => setMismoDia(true)}>Sí</button>
            <button type="button" className={!mismoDia ? 'activo' : undefined} aria-pressed={!mismoDia} onClick={() => setMismoDia(false)}>No, llega después</button>
          </div>
        </div>
        {!mismoDia && (
          <label>Fecha esperada de llegada<input type="date" value={esperada} min={fecha} onChange={(e) => setEsperada(e.target.value)} />
            <span className="ayuda-campo">Mientras tanto queda en «Fondos en tránsito». Si no llega en esa fecha, se marca «Demorada».</span></label>
        )}
        <label>Referencia<input value={referencia} maxLength={120} onChange={(e) => setReferencia(e.target.value)} placeholder="N.º de transacción o SWIFT" /></label>
        <label>Comprobante (foto o PDF)<input className="teso-archivo" type="file" accept="application/pdf,image/jpeg,image/png,image/webp" onChange={(e) => setArchivo(e.target.files?.[0] ?? null)} /></label>
      </div>
      <div className="teso-aviso teso-aviso-verde" role="note"><p>
        No es ingreso ni gasto: el dinero sigue siendo de la empresa. Se guarda como un solo hecho con dos líneas
        {cambio ? ' (sale en una moneda, entra en la otra) con el concepto «Compra o venta de dólares»' : ' con el concepto «Transferencia entre cuentas propias»'}, para que no se cuente dos veces. La comisión sí es gasto y va en su propia línea.
      </p></div>
      {aviso && (
        <div className="mensaje-error" role="alert">
          <p>{aviso}</p>
          {tc !== null && tc >= 1 && <label className="teso-check"><input type="checkbox" checked={confirmarTc} onChange={(e) => setConfirmarTc(e.target.checked)} /> Confirmo el tipo de cambio</label>}
        </div>
      )}
      <Mensaje estado={estado} />
      <div className="teso-pie">
        <span className="ayuda">{control ? control.texto : 'Desde Bs 1.000 equivalentes la aprueba administración o gerencia.'}</span>
        <button type="button" className="boton" disabled={ocupado} onClick={guardar}>{ocupado ? 'Guardando…' : 'Guardar transferencia'}</button>
      </div>
      <p className="ayuda"><Link href="/tesoreria/revisar">Ver fondos en tránsito</Link></p>
    </section>
  );
}
