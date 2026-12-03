'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { bs, MEDIOS_PAGO, type MedioPago } from '@/lib/estiba';
import { subirConAvance } from '@/lib/subir';
import type { Resultado } from '@/app/(panel)/misiones/acciones';
import type { DatosPagoEstiba } from '@/app/(panel)/almacen/acciones';

const ICONO: Record<MedioPago, string> = { efectivo: '💵', transferencia: '🏦', qr: '▦' };

/**
 * P3 · Registrar el pago de una semana aprobada (diseño «Estiba - v3 registrar pago»): fecha, medio,
 * quién recibió y su carnet, comprobante obligatorio (foto del recibo firmado o captura) y nota.
 * El monto es fijo: el total aprobado, sin pagos parciales.
 */
export default function FormularioPagoEstiba({
  semana, cuadrilla, total, jefe, ciSugerido, hoy, reciboHref, registrar,
}: {
  semana: string; cuadrilla: string; total: number; jefe: string; ciSugerido: string | null; hoy: string; reciboHref: string;
  registrar: (semana: string, cuadrilla: string, d: DatosPagoEstiba) => Promise<Resultado & { numero?: string }>;
}) {
  const router = useRouter();
  const [fecha, setFecha] = useState(hoy);
  const [medio, setMedio] = useState<MedioPago>('efectivo');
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

  async function guardar(e: React.FormEvent) {
    e.preventDefault();
    setEstado(null);
    if (!fecha) return setEstado({ tipo: 'error', texto: 'Indique la fecha del pago.' });
    if (medio !== 'efectivo' && referencia.trim().length < 3) return setEstado({ tipo: 'error', texto: 'Anote el número de la transferencia o del QR.' });
    if (recibio.trim().length < 3) return setEstado({ tipo: 'error', texto: 'Anote quién recibió el pago.' });
    if (ci.trim().length < 5) return setEstado({ tipo: 'error', texto: 'Anote el carnet de identidad de quien recibió.' });
    if (!archivo) {
      return setEstado({ tipo: 'error', texto: medio === 'efectivo' ? 'Suba la foto del recibo firmado por el jefe.' : 'Suba la captura del comprobante.' });
    }
    setOcupado(true);
    try {
      const { prepararArchivo } = await import('@/lib/comprimir');
      setEstado({ tipo: 'avance', texto: 'Preparando el comprobante…' });
      const listo = await prepararArchivo(archivo);
      const ruta = `${semana}/${cuadrilla}/pago-${crypto.randomUUID()}.${listo.extension}`;
      await subirConAvance(ruta, listo.blob, listo.tipo, (p) => setEstado({ tipo: 'avance', texto: `Subiendo el comprobante… ${p} %` }), 'estiba');
      setEstado({ tipo: 'avance', texto: 'Registrando el pago…' });
      const r = await registrar(semana, cuadrilla, {
        fecha, medio, referencia: medio === 'efectivo' ? (referencia.trim() || null) : referencia.trim(), recibio: recibio.trim(), ci: ci.trim(),
        comprobante: ruta, nota: nota.trim() || null,
      });
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) router.push(reciboHref);
    } catch (err) {
      setEstado({ tipo: 'error', texto: err instanceof Error ? err.message : 'No se pudo registrar el pago.' });
    } finally {
      setOcupado(false);
    }
  }

  return (
    <form className="form-pago-estiba" onSubmit={guardar}>
      {estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>}
      <fieldset disabled={ocupado} className="campos-pago-estiba">
        <div className="rejilla rejilla-2">
          <label><span className="etiqueta-campo">Fecha del pago <span className="obligatorio" aria-hidden="true">*</span></span>
            <input type="date" value={fecha} min={semana} max={hoy} required onChange={(e) => setFecha(e.target.value)} />
          </label>
          <div className="monto-fijo-pago">
            <span className="etiqueta-campo">Monto pagado</span>
            <strong>{bs(total)}</strong>
            <span className="ayuda-campo">Fijo: es el total aprobado (sin pagos parciales)</span>
          </div>
        </div>

        <div role="radiogroup" aria-label="Medio de pago" className="medios-pago">
          <span className="etiqueta-campo">Medio de pago <span className="obligatorio" aria-hidden="true">*</span></span>
          <div className="opciones-medio">
            {MEDIOS_PAGO.map((m) => (
              <label key={m.id} className={`opcion-medio${medio === m.id ? ' elegida' : ''}`}>
                <input type="radio" name="medio" value={m.id} checked={medio === m.id} onChange={() => setMedio(m.id)} />
                <span aria-hidden="true">{ICONO[m.id]}</span>{m.nombre}
              </label>
            ))}
          </div>
        </div>

        {medio !== 'efectivo' && (
          <label><span className="etiqueta-campo">N.º de {medio === 'qr' ? 'la operación QR' : 'la transferencia'} <span className="obligatorio" aria-hidden="true">*</span></span>
            <input value={referencia} onChange={(e) => setReferencia(e.target.value)} maxLength={100} required placeholder="Ej. TRX-0012345" autoComplete="off" />
          </label>
        )}

        <div className="rejilla rejilla-2">
          <label><span className="etiqueta-campo">Recibió <span className="obligatorio" aria-hidden="true">*</span></span>
            <input value={recibio} onChange={(e) => setRecibio(e.target.value)} maxLength={120} required placeholder="Nombre del jefe de cuadrilla" />
            <span className="ayuda-campo">Por defecto, el jefe de la cuadrilla.</span>
          </label>
          <label><span className="etiqueta-campo">Carnet de identidad <span className="obligatorio" aria-hidden="true">*</span></span>
            <input value={ci} onChange={(e) => setCi(e.target.value)} maxLength={30} required placeholder="Ej. 6482315 SC" autoComplete="off" />
          </label>
        </div>

        <div className="comprobante-pago">
          <span className="etiqueta-campo">{medio === 'efectivo' ? 'Recibo firmado por el jefe' : 'Comprobante del pago'} <span className="obligatorio" aria-hidden="true">*</span></span>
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
                <span className="ayuda-campo">{medio === 'efectivo' ? 'Foto del recibo impreso con la firma del jefe.' : 'Captura del comprobante con su número.'} Foto o PDF, hasta 10 MB.</span>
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

        <label><span className="etiqueta-campo">Nota <span className="opcional">(opcional)</span></span>
          <input value={nota} onChange={(e) => setNota(e.target.value)} maxLength={300} placeholder="Ej. pagado en caja de planta" />
        </label>
      </fieldset>

      <div className="pie-pago-estiba">
        <span className="ayuda-campo">{medio === 'efectivo' ? 'Imprima el recibo para que el jefe lo firme; luego suba su foto.' : 'Al guardar, la semana queda pagada y no cambia más.'}</span>
        <div className="acciones-pie">
          <a className="boton secundario" href={reciboHref} target="_blank" rel="noreferrer">Imprimir recibo</a>
          <button type="submit" className="boton" disabled={ocupado}>{ocupado ? 'Registrando…' : `✓ Registrar pago de ${bs(total)}`}</button>
        </div>
      </div>
    </form>
  );
}
