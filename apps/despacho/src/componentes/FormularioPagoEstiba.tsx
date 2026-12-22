'use client';
import { mensajeExcepcion } from '@/lib/errores';
import { useEffect, useMemo, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { bs, MEDIOS_PAGO, pasaAAprobacion, type DisponibleAnticipo, type MedioPago } from '@/lib/estiba';
import { subirConAvance } from '@/lib/subir';
import type { DatosPagoEstiba, ResultadoPagoEstiba } from '@/app/(panel)/almacen/acciones';
import CampoCuentaPago from './CampoCuentaPago';
import type { CuentaPago } from '@/lib/tesoreria';

const ICONO: Record<MedioPago, string> = { efectivo: '💵', transferencia: '🏦', qr: '▦' };

/**
 * P3 · Registrar el pago de una semana aprobada (diseño «Estiba - v3 registrar pago»): fecha, medio,
 * quién recibió y su carnet, comprobante (foto del recibo firmado o captura) y nota.
 * El monto es fijo: el total aprobado, sin pagos parciales.
 * I1 (v5) · Dos pasos: al registrar se asigna el número; el recibo se imprime con ese número, se firma y su foto
 * se sube después (en el recibo o en la tarjeta de la cuadrilla). Una captura de transferencia puede ir ya.
 * P4 · Con `anticipo`, el mismo formulario registra un anticipo: monto editable, lo disponible según la base
 * (M5: 80 % del acumulado de la semana menos lo ya dado), aviso de aprobación para un anticipo grande (C3) y, si
 * el servidor lo pide, confirmación para entregarlo igual.
 * `destino` es la página a la que se va al terminar; «{id}» se cambia por el id del registro.
 */
export default function FormularioPagoEstiba({
  semana, cuadrilla, total, jefe, ciSugerido, hoy, fechaMax, destino, registrar, anticipo, cuentasPago = [], inicioLibro = null,
}: {
  semana: string; cuadrilla: string; total: number; jefe: string; ciSugerido: string | null; hoy: string; fechaMax?: string;
  destino: string;
  registrar: (d: DatosPagoEstiba) => Promise<ResultadoPagoEstiba>;
  anticipo?: DisponibleAnticipo;
  /** E2b: cuentas o cajas de donde sale el dinero; inicioLibro = fecha desde la que se exige (si todavía no llegó). */
  cuentasPago?: CuentaPago[]; inicioLibro?: string | null;
}) {
  const router = useRouter();
  const esAnticipo = !!anticipo;
  const quien = esAnticipo ? 'el anticipo' : 'el pago';
  const [fecha, setFecha] = useState(fechaMax && fechaMax < hoy ? fechaMax : hoy);
  const [monto, setMonto] = useState('');
  const [tope, setTope] = useState<string | null>(null);
  const [subida, setSubida] = useState<{ archivo: File; ruta: string } | null>(null);
  const [medio, setMedio] = useState<MedioPago>('efectivo');
  const [cuenta, setCuenta] = useState('');
  const [referencia, setReferencia] = useState('');
  const [recibio, setRecibio] = useState(jefe);
  const [ci, setCi] = useState(ciSugerido ?? '');
  const [nota, setNota] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const camara = useRef<HTMLInputElement>(null);
  const galeria = useRef<HTMLInputElement>(null);
  const vista = useMemo(() => (archivo && archivo.type.startsWith('image/') ? URL.createObjectURL(archivo) : null), [archivo]);
  useEffect(() => () => { if (vista) URL.revokeObjectURL(vista); }, [vista]);

  const montoNum = esAnticipo ? Number(monto.includes(',') ? monto.replace(/\./g, '').replace(',', '.') : monto) : total;
  const montoValido = Number.isFinite(montoNum) && montoNum > 0;
  const dados = anticipo ? anticipo.anticipos + anticipo.por_aprobar : 0;
  const pasaTope = !!anticipo && montoValido && dados + montoNum > anticipo.tope;
  // C3: un anticipo grande se registra sin comprobante: primero lo aprueba otra persona, después se entrega y se firma.
  const aAprobar = !!anticipo && montoValido && pasaAAprobacion(montoNum, anticipo);

  async function guardar(e: React.FormEvent | null, confirmar = false) {
    e?.preventDefault();
    setEstado(null);
    if (!fecha) return setEstado({ tipo: 'error', texto: `Indique la fecha d${quien.slice(1)}.` });
    if (esAnticipo && (!Number.isFinite(montoNum) || montoNum <= 0)) return setEstado({ tipo: 'error', texto: 'Escriba el monto del anticipo.' });
    if (medio !== 'efectivo' && referencia.trim().length < 3) return setEstado({ tipo: 'error', texto: 'Anote el número de la transferencia o del QR.' });
    // E2b: un anticipo «por aprobar» todavía no sale; el resto dice de qué cuenta o caja sale (desde el inicio del libro).
    if (!inicioLibro && !aAprobar && total + montoNum > 0 && !cuenta) return setEstado({ tipo: 'error', texto: 'Elija de qué cuenta o caja sale el dinero.' });
    if (recibio.trim().length < 3) return setEstado({ tipo: 'error', texto: `Anote quién recibió ${quien}.` });
    if (ci.trim().length < 5) return setEstado({ tipo: 'error', texto: 'Anote el carnet de identidad de quien recibió.' });
    setOcupado(true);
    try {
      let ruta: string | null = null;
      if (aAprobar) ruta = null;
      else if (archivo && subida?.archivo === archivo) ruta = subida.ruta;
      else if (archivo) {
        const { prepararArchivo } = await import('@/lib/comprimir');
        setEstado({ tipo: 'avance', texto: 'Preparando el comprobante…' });
        const listo = await prepararArchivo(archivo);
        ruta = `${semana}/${cuadrilla}/${esAnticipo ? 'anticipo' : 'pago'}-${crypto.randomUUID()}.${listo.extension}`;
        await subirConAvance(ruta, listo.blob, listo.tipo, (p) => setEstado({ tipo: 'avance', texto: `Subiendo el comprobante… ${p} %` }), 'estiba');
        setSubida({ archivo, ruta });
      }
      setEstado({ tipo: 'avance', texto: esAnticipo ? 'Registrando el anticipo…' : 'Registrando el pago…' });
      const r = await registrar({
        fecha, medio, referencia: medio === 'efectivo' ? (referencia.trim() || null) : referencia.trim(), recibio: recibio.trim(), ci: ci.trim(),
        comprobante: ruta, nota: nota.trim() || null, cuenta: cuenta || null, ...(esAnticipo ? { monto: montoNum, confirmar } : {}),
      });
      if (r.tope) { setTope(r.mensaje); setEstado(null); return; }
      setTope(null);
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) router.push(destino.replace('{id}', r.id ?? ''));
    } catch (err) {
      setEstado({ tipo: 'error', texto: mensajeExcepcion(err, `No se pudo registrar ${quien}.`) });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <form className="form-pago-estiba" onSubmit={(e) => guardar(e)}>
      {estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>}
      {tope && (
        <div role="alert" className="aviso-tope-anticipo">
          <p><strong>Pasa el tope del 80 % de lo acumulado.</strong> {tope}</p>
          <div className="acciones-pie">
            <button type="button" className="boton secundario" onClick={() => setTope(null)} disabled={ocupado}>Corregir el monto</button>
            <button type="button" className="boton" onClick={() => guardar(null, true)} disabled={ocupado}>Entregar igual (queda marcado)</button>
          </div>
        </div>
      )}
      <fieldset disabled={ocupado} className="campos-pago-estiba">
        <div className="rejilla rejilla-2">
          <label><span className="etiqueta-campo">Fecha {esAnticipo ? 'del anticipo' : 'del pago'} <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <input type="date" value={fecha} min={semana} max={fechaMax && fechaMax < hoy ? fechaMax : hoy} required onChange={(e) => setFecha(e.target.value)} />
            {esAnticipo && <span className="ayuda-campo">Un día de esta semana: se descuenta en su liquidación.</span>}
          </label>
          {anticipo ? (
            <label><span className="etiqueta-campo">Monto del anticipo (Bs) <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
              <input value={monto} onChange={(e) => { setMonto(e.target.value); setTope(null); }} inputMode="decimal" required placeholder="Ej. 300" autoComplete="off" />
              <span className={`ayuda-campo${pasaTope ? ' texto-alerta' : ''}`}>
                {pasaTope ? `Pasa el tope: con lo ya dado (${bs(dados)}) llega a ${bs(dados + montoNum)} de ${bs(anticipo.tope)}.`
                  : `Disponible: ${bs(anticipo.disponible)} (80 % de ${bs(anticipo.acumulado)} acumulados, menos lo ya dado).`}
              </span>
              {aAprobar && (
                <span className="ayuda-campo texto-alerta">Pasa a aprobación: más de {bs(anticipo.aprobar_desde, 0)} o más de la mitad de lo acumulado.
                  Otra persona de gerencia o el administrador lo aprueba antes de entregarlo.</span>
              )}
            </label>
          ) : (
            <div className="monto-fijo-pago">
              <span className="etiqueta-campo">Monto pagado</span>
              <strong>{bs(total)}</strong>
              <span className="ayuda-campo">{total === 0 ? 'Los anticipos cubren la semana: se liquida en 0' : 'Fijo: es el total aprobado (sin pagos parciales)'}</span>
            </div>
          )}
        </div>

        <div role="radiogroup" aria-label="Medio de pago" className="medios-pago">
          <span className="etiqueta-campo">Medio de pago <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
          <div className="opciones-medio">
            {MEDIOS_PAGO.map((m) => (
              <label key={m.id} className={`opcion-medio${medio === m.id ? ' elegida' : ''}`}>
                <input type="radio" name="medio" value={m.id} checked={medio === m.id} onChange={() => setMedio(m.id)} />
                <span aria-hidden="true">{ICONO[m.id]}</span>{m.nombre}
              </label>
            ))}
          </div>
        </div>

        {(esAnticipo || total > 0) && (
          <CampoCuentaPago cuentas={cuentasPago} moneda="BOB" medio={medio} inicio={inicioLibro} valor={cuenta} alCambiar={setCuenta} />
        )}

        {medio !== 'efectivo' && (
          <label><span className="etiqueta-campo">N.º de {medio === 'qr' ? 'la operación QR' : 'la transferencia'} <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <input value={referencia} onChange={(e) => setReferencia(e.target.value)} maxLength={100} required placeholder="Ej. TRX-0012345" autoComplete="off" />
          </label>
        )}

        <div className="rejilla rejilla-2">
          <label><span className="etiqueta-campo">Recibió <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <input value={recibio} onChange={(e) => setRecibio(e.target.value)} maxLength={120} required placeholder="Nombre del jefe de cuadrilla" />
            <span className="ayuda-campo">Por defecto, el jefe de la cuadrilla.</span>
          </label>
          <label><span className="etiqueta-campo">Carnet de identidad <span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></span>
            <input value={ci} onChange={(e) => setCi(e.target.value)} maxLength={30} required placeholder="Ej. 6482315 SC" autoComplete="off" />
          </label>
        </div>

        {aAprobar ? (
          <p className="ayuda-campo comprobante-despues">El comprobante se sube cuando el anticipo esté aprobado, entregado y firmado.</p>
        ) : (
        <div className="comprobante-pago">
          <span className="etiqueta-campo">{medio === 'efectivo' ? 'Foto del recibo firmado' : 'Captura del comprobante'}{' '}
            <span className="opcional">(puede subirla ahora o después de imprimir el recibo con su número)</span></span>
          {archivo ? (
            <div className="archivo-elegido">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              {vista ? <img src={vista} alt="Comprobante elegido" /> : <span className="icono-pdf" aria-hidden="true">PDF</span>}
              <span>{archivo.name}</span>
              <button type="button" className="boton boton-chico secundario" onClick={() => setArchivo(null)}>Cambiar</button>
            </div>
          ) : (
            <div className="zona-comprobante">
              <span aria-hidden="true" className="icono-camara">📷</span>
              <div>
                <strong>Tomar foto o subir archivo</strong>
                <span className="ayuda-campo">{medio !== 'efectivo' ? 'Captura del comprobante con su número.' : esAnticipo ? 'Foto del vale con el monto y la firma de quien recibe.' : 'Foto del recibo impreso con la firma del jefe.'} Foto o PDF, hasta 10 MB.</span>
              </div>
              <div className="botones-fotos">
                <button type="button" className="boton secundario" onClick={() => camara.current?.click()}>Sacar foto</button>
                <button type="button" className="boton secundario" onClick={() => galeria.current?.click()}>Elegir archivo</button>
              </div>
            </div>
          )}
          <input ref={camara} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { setArchivo(e.target.files?.[0] ?? null); e.target.value = ''; }} />
          <input ref={galeria} type="file" accept="image/*,application/pdf" hidden onChange={(e) => { setArchivo(e.target.files?.[0] ?? null); e.target.value = ''; }} />
        </div>
        )}

        <label><span className="etiqueta-campo">Nota <span className="opcional">(opcional)</span></span>
          <input value={nota} onChange={(e) => setNota(e.target.value)} maxLength={300} placeholder="Ej. pagado en caja de planta" />
        </label>
      </fieldset>

      <div className="pie-pago-estiba">
        <span className="ayuda-campo">{esAnticipo
          ? aAprobar ? 'Al guardar se asigna el número ANT y queda por aprobar.' : 'Al guardar se asigna el número ANT y se abre el recibo: imprímalo, hágalo firmar y suba la foto.'
          : 'Al guardar se asigna el número EST, la semana queda pagada y se abre el recibo para imprimir, firmar y subir su foto.'}</span>
        <div className="acciones-pie">
          <button type="submit" className="boton" disabled={ocupado}>{ocupado ? 'Registrando…'
            : esAnticipo ? `✓ Registrar anticipo${montoNum > 0 ? ` de ${bs(montoNum)}` : ''}` : `✓ Registrar pago de ${bs(total)}`}</button>
        </div>
      </div>
    </form>
  );
}
