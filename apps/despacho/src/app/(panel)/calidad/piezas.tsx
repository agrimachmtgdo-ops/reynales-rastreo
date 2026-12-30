'use client';
import { useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { useRouter } from 'next/navigation';
import { mensajeFallo, subirConAvance } from '@/lib/subir';
import { camposBo, instanteBo, situacionHora } from '@/lib/calidadOperativa';
import CampoHora from '@/componentes/CampoHora';
import type { ResultadoCalidad } from './acciones';

export const Req = () => <><span className="obligatorio" aria-hidden="true"> *</span><span className="solo-lector"> (obligatorio)</span></>;

export interface Momento { fecha: string; hora: string; tardio: string }
export const MOMENTO_VACIO: Momento = { fecha: '', hora: '', tardio: '' };

/** Lo que falta o está mal en la fecha y hora de la muestra. */
export function errorMomento(m: Momento, toleranciaMin: number): string | null {
  const s = situacionHora(m.fecha, m.hora, Date.now(), toleranciaMin);
  if (s === 'falta') return 'Escriba la fecha y la hora en que se tomó la muestra.';
  if (s === 'futura') return 'La hora de la muestra no puede ser futura.';
  if (s === 'tardia' && m.tardio.trim().length < 5) return 'El registro es tardío: escriba por qué.';
  return null;
}
export const momentoBase = (m: Momento) => ({ tomada_en: instanteBo(m.fecha, m.hora), tardio_motivo: m.tardio.trim() || null });

/** Fecha y hora reales de la muestra. No vienen puestas: «Ahora» las llena con un toque. */
export function CampoMomento({ valor, cambiar, tolerancia, ocupado }: { valor: Momento; cambiar: (m: Momento) => void; tolerancia: number; ocupado: boolean }) {
  const [ahora, setAhora] = useState<number | null>(null);
  useEffect(() => {
    const poner = () => setAhora(Date.now());
    poner();
    const id = setInterval(poner, 30_000);
    return () => clearInterval(id);
  }, []);
  const s = ahora === null ? 'falta' : situacionHora(valor.fecha, valor.hora, Math.max(ahora, Date.now()), tolerancia);
  return (
    <>
      <div className="cal-momento">
        <label><span className="etiqueta-campo">Fecha de la muestra<Req /></span>
          <input type="date" value={valor.fecha} max={ahora === null ? undefined : camposBo(ahora).fecha} disabled={ocupado} onChange={(e) => cambiar({ ...valor, fecha: e.target.value })} /></label>
        <label><span className="etiqueta-campo">Hora real<Req /></span>
          <CampoHora value={valor.hora} disabled={ocupado} aria-invalid={s === 'futura'} onChange={(hora) => cambiar({ ...valor, hora })} /></label>
        <button type="button" className="boton secundario" disabled={ocupado} onClick={() => cambiar({ ...valor, ...camposBo(Date.now()) })}>Ahora</button>
      </div>
      {s === 'futura' && <p className="cal-error" role="alert">La hora no puede ser futura.</p>}
      {s === 'tardia' && (
        <label><span className="etiqueta-campo">¿Por qué se registra tarde?<Req /></span>
          <input value={valor.tardio} maxLength={300} disabled={ocupado} onChange={(e) => cambiar({ ...valor, tardio: e.target.value })} placeholder="Ej. sin señal en la sala de extrusión" />
          <span className="ayuda-campo">Se guardan las dos horas: la de la muestra y la del registro.</span></label>
      )}
    </>
  );
}

/** Fotos o PDF de respaldo. Las reglas del almacenamiento solo admiten la carpeta de un lote. */
export function Adjuntos({ archivos, cambiar, pdf = false, maximo, titulo, obligatorio = false, ocupado }: {
  archivos: File[]; cambiar: (f: File[]) => void; pdf?: boolean; maximo: number; titulo: string; obligatorio?: boolean; ocupado: boolean;
}) {
  const camara = useRef<HTMLInputElement>(null);
  const elegir = useRef<HTMLInputElement>(null);
  const miniaturas = useMemo(() => archivos.map((f) => (f.type.startsWith('image/') ? URL.createObjectURL(f) : null)), [archivos]);
  useEffect(() => () => miniaturas.forEach((u) => u && URL.revokeObjectURL(u)), [miniaturas]);
  const agregar = (l: FileList | null) => l && cambiar([...archivos, ...Array.from(l).filter((f) => f.type.startsWith('image/') || (pdf && f.type === 'application/pdf'))].slice(0, maximo));
  const lleno = ocupado || archivos.length >= maximo;
  return (
    <div role="group" aria-label={titulo}>
      <span className="etiqueta-campo">{titulo}{obligatorio ? <Req /> : <span className="opcional"> (opcional)</span>}</span>
      <div className="botones-fotos">
        <button type="button" className="boton secundario" disabled={lleno} onClick={() => camara.current?.click()}>Sacar foto</button>
        <button type="button" className="boton secundario" disabled={lleno} onClick={() => elegir.current?.click()}>{pdf ? 'Adjuntar foto o PDF' : 'Elegir foto'}</button>
      </div>
      <input ref={camara} type="file" accept="image/*" capture="environment" hidden onChange={(e) => { agregar(e.target.files); e.target.value = ''; }} />
      <input ref={elegir} type="file" accept={pdf ? 'image/*,application/pdf' : 'image/*'} multiple hidden onChange={(e) => { agregar(e.target.files); e.target.value = ''; }} />
      {archivos.length > 0 && (
        <ul className="miniaturas">
          {archivos.map((a, i) => (
            <li key={`${a.name}-${i}`}>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              {miniaturas[i] ? <img src={miniaturas[i]!} alt={`Adjunto ${i + 1}`} /> : <span className="miniatura-pdf">PDF</span>}
              <button type="button" className="boton boton-chico secundario" disabled={ocupado} onClick={() => cambiar(archivos.filter((_, j) => j !== i))}>Quitar</button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

/** Sube los archivos a la carpeta de Calidad del lote y devuelve sus rutas. */
export async function subirACalidad(lote: string, prefijo: string, archivos: File[], avance: (t: string) => void): Promise<string[]> {
  if (!archivos.length) return [];
  const { prepararArchivo } = await import('@/lib/comprimir');
  const rutas: string[] = [];
  for (const [n, a] of archivos.entries()) {
    avance(`Subiendo archivo ${n + 1} de ${archivos.length}…`);
    const listo = await prepararArchivo(a);
    const ruta = `calidad/${lote}/${prefijo}-${crypto.randomUUID()}.${listo.extension}`;
    await subirConAvance(ruta, listo.blob, listo.tipo, () => {});
    rutas.push(ruta);
  }
  return rutas;
}

/** Envío común: un mensaje a la vez, botón apagado mientras guarda y datos intactos si falla. */
export function useEnvio() {
  const router = useRouter();
  const [estado, setEstado] = useState<{ tipo: 'ok' | 'error' | 'avance'; texto: string } | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const enviar = async (trabajo: (avance: (t: string) => void) => Promise<ResultadoCalidad>, alGuardar?: () => void) => {
    setOcupado(true); setEstado({ tipo: 'avance', texto: 'Guardando…' });
    try {
      const r = await trabajo((texto) => setEstado({ tipo: 'avance', texto }));
      setEstado({ tipo: r.ok ? 'ok' : 'error', texto: r.mensaje });
      if (r.ok) { alGuardar?.(); router.refresh(); }
    } catch (e) {
      setEstado({ tipo: 'error', texto: mensajeFallo(e, 'No se pudo guardar. Sus datos siguen en el formulario.') });
    } finally { setOcupado(false); }
  };
  return { estado, ocupado, enviar, error: (texto: string) => setEstado({ tipo: 'error', texto }) };
}

export function MensajeEnvio({ estado }: { estado: ReturnType<typeof useEnvio>['estado'] }) {
  return estado && <div role={estado.tipo === 'error' ? 'alert' : 'status'} className={estado.tipo === 'error' ? 'mensaje-error' : 'mensaje-ok'}>{estado.texto}</div>;
}

export function AvisoBorrador({ recuperado, descartar }: { recuperado: boolean; descartar: () => void }) {
  return recuperado && <div className="cal-borrador" role="status">Se recuperó su borrador de esta operación. <button type="button" className="boton secundario boton-chico" onClick={descartar}>Descartar</button></div>;
}

/** Campos complementarios, plegados. Se abren si traen datos y no se vuelven a cerrar solos al vaciar un campo. */
export function Complementos({ titulo, conDatos, children }: { titulo: string; conDatos: boolean; children: ReactNode }) {
  const [abierto, setAbierto] = useState(conDatos);
  if (conDatos && !abierto) setAbierto(true);
  return <details className="cal-mas" open={abierto || undefined}><summary>{titulo}</summary>{children}</details>;
}
