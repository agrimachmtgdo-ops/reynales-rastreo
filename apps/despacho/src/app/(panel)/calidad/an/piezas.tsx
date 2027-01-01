'use client';
import { useEffect, useState, type ReactNode } from 'react';
import { useRouter } from 'next/navigation';
import { ahoraBo, clase, horaToma } from '@/lib/analisis';
import { enlaceRespaldo } from './accion';
import { useMarco } from './Marco';
import { subirACalidad as subir } from '../piezas';
/** Sube los respaldos a la carpeta del lote y devuelve sus rutas. */
export const subirRespaldo = (lote: string, prefijo: 'lab' | 'fis' | 'dic' | 'acta', archivos: File[]) => subir(lote, prefijo, archivos, () => {});
export { subir as subirACalidad };

export const Etiqueta = ({ t }: { t: string }) => <span className={clase(t)}>{t}</span>;
/** Identidad de un envío: repetirlo por doble toque o falta de señal no duplica el registro. */
export const useUid = () => useState(() => crypto.randomUUID())[0];
export const Fila = ({ t, h, children }: { t: ReactNode; h?: ReactNode; children?: ReactNode }) => <div className="entry5"><div><b>{t}</b>{h && <small>{h}</small>}</div>{children != null && <strong>{children}</strong>}</div>;

export interface Toma { en: string; ref: string; tardio: string }
/** Hora real de la muestra y su referencia. No vienen puestas; «Usar hora actual» llena la hora con un toque. */
export function CampoToma({ v, poner, tolerancia, refTexto = 'Referencia de muestra *', sinRef = false, ocupado }: { v: Toma; poner: (c: Partial<Toma>) => void; tolerancia: number; refTexto?: string; sinRef?: boolean; ocupado?: boolean }) {
  const [ahora, setAhora] = useState<number | null>(null);
  useEffect(() => { const f = () => setAhora(Date.now()); f(); const i = setInterval(f, 30_000); return () => clearInterval(i); }, []);
  const s = ahora === null ? 'falta' : horaToma(v.en, ahora, tolerancia);
  return <>
    <div className="grid two toma"><label>Fecha y hora de la muestra *<input type="datetime-local" value={v.en} max={ahora === null ? undefined : ahoraBo()} disabled={ocupado} onChange={(e) => poner({ en: e.target.value })} />{s === 'futura' && <output className="alert">La hora no puede ser futura.</output>}</label>
      {!sinRef && <label>{refTexto}<input maxLength={50} value={v.ref} disabled={ocupado} placeholder="Código de la muestra" onChange={(e) => poner({ ref: e.target.value })} /></label>}</div>
    <div className="row" style={{ margin: '6px 0 12px' }}><button type="button" disabled={ocupado} onClick={() => poner({ en: ahoraBo() })}>Usar hora actual</button><small>Hora de Bolivia</small></div>
    {s === 'tardia' && <label style={{ marginBottom: 12 }}>Motivo del registro tardío *<input maxLength={300} value={v.tardio} disabled={ocupado} placeholder="Por qué se registra después" onChange={(e) => poner({ tardio: e.target.value })} /><output>Han pasado más de {tolerancia} minutos. Se guardan la hora de la muestra y la del registro.</output></label>}
  </>;
}

/** Respaldo real: fotos o PDF del documento. */
export function Archivos({ texto, valor, poner, maximo = 5, ocupado }: { texto: string; valor: File[]; poner: (f: File[]) => void; maximo?: number; ocupado?: boolean }) {
  return <label>{texto}<input type="file" multiple accept="image/*,application/pdf" disabled={ocupado} onChange={(e) => { poner([...valor, ...Array.from(e.target.files ?? []).filter((f) => f.type.startsWith('image/') || f.type === 'application/pdf')].slice(0, maximo)); e.target.value = ''; }} />
    {valor.map((f, i) => <output key={i}>{f.name} <button type="button" className="plano" aria-label={`Quitar ${f.name}`} onClick={(e) => { e.preventDefault(); poner(valor.filter((_, j) => j !== i)); }}>Quitar</button></output>)}
    {!valor.length && <output>Foto o PDF. Máximo {maximo}.</output>}</label>;
}
/** Abre los respaldos guardados con un enlace temporal. */
export function Respaldos({ rutas }: { rutas: string[] | null | undefined }) {
  const { avisar } = useMarco();
  if (!rutas?.length) return <small>Sin archivo adjunto.</small>;
  return <div className="row">{rutas.map((r, i) => <button type="button" key={r} onClick={async () => { const v = window.open('', '_blank'); const u = await enlaceRespaldo(r); if (u && v) v.location.href = u; else { v?.close(); avisar('No se pudo abrir el respaldo.'); } }}>Ver respaldo{rutas.length > 1 ? ` ${i + 1}` : ''}</button>)}</div>;
}

/** Cambia de registro sin perder el lugar y deja el enlace en la dirección. */
export function useIr(ruta: string) {
  const router = useRouter();
  return (q: Record<string, string | null | undefined>) => { const s = new URLSearchParams(Object.entries(q).filter((e): e is [string, string] => !!e[1])).toString(); router.push(s ? `${ruta}?${s}` : ruta, { scroll: false }); };
}
/** Pie común de los formularios: el error, «Volver» y la acción principal. */
export function Pie({ error, va, volver, boton, accion, desactivado }: { error: string; va: boolean; volver: () => void; boton: string; accion?: () => void; desactivado?: boolean }) {
  return <>{error && <div id="an-err" role="alert">{error}</div>}<div className="row actions"><button type="button" onClick={volver} disabled={va}>Volver</button><button type={accion ? 'button' : 'submit'} className="main" onClick={accion} disabled={va || desactivado}>{va ? 'Guardando…' : boton}</button></div></>;
}
