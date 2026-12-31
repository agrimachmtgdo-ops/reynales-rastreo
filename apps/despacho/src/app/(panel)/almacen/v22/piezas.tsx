'use client';
import type { ReactNode } from 'react';

/** Piezas pequeñas del diseño aprobado, comunes a los cinco submódulos. */
export const Cifra = ({ n, v }: { n: string; v: ReactNode }) => <div><small>{n}</small><b>{v}</b></div>;
export const Dato = ({ n, children }: { n: ReactNode; children?: ReactNode }) => <div className="line"><div>{n}</div>{children != null && <strong>{children}</strong>}</div>;

export function Pestanas({ clase = 'mvnav', etiqueta, valor, poner, opciones, children }: { clase?: string; etiqueta: string; valor: string; poner: (v: string) => void; opciones: { id: string; nombre: string }[]; children?: ReactNode }) {
  return <div className={`row sub ${clase}`} role="group" aria-label={etiqueta}>{opciones.map((o) => <button type="button" key={o.id} aria-pressed={o.id === valor} className={o.id === valor ? 'active' : ''} onClick={() => poner(o.id)}>{o.nombre}</button>)}{children}</div>;
}

/** Hora de Bolivia para un campo de fecha y hora, y de vuelta. */
export const ahoraBo = () => new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 16);
export const aIso = (local: string) => new Date(`${local}:00-04:00`).toISOString();
export const locales = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 16);

export function Momento({ texto = 'Fecha y hora efectiva · Bolivia', valor, poner, min }: { texto?: string; valor: string; poner: (v: string) => void; min?: string }) {
  return <label>{texto}<input type="datetime-local" required value={valor} min={min} max={ahoraBo()} onChange={(e) => poner(e.target.value)} /></label>;
}
export function Numero({ texto, valor, poner, paso = 1, max, deshabilitado, req }: { texto: string; valor: string; poner: (v: string) => void; paso?: number; max?: number; deshabilitado?: boolean; req?: boolean }) {
  return <label>{texto}<input type="number" required={req} min={0} max={max} step={paso} inputMode={paso === 1 ? 'numeric' : 'decimal'} value={valor} disabled={deshabilitado} onChange={(e) => poner(e.target.value)} onWheel={(e) => e.currentTarget.blur()} /></label>;
}
/** «ENV-204» no existe en el ERP: la referencia corta sale de la identidad del registro y es la misma en Operaciones y en el Kardex. */
const PREFIJO: Record<string, string> = { transferencia: 'TR', embodegamiento: 'RP', ingreso: 'DV', reenvasado: 'RE', salida: 'SE', origen: 'OR' };
export const refOperacion = (tipo: string, id: string) => `${PREFIJO[tipo] ?? 'OP'}-${id.slice(0, 6).toUpperCase()}`;
