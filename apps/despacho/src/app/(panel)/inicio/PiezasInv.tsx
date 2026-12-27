'use client';
import { createContext, useContext, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import type { DetalleInv } from '@/lib/panel/inventarios';
import type { Grupo, VistaInv } from '@/lib/panel/resumenInv';

/** Piezas que comparten los detalles del Resumen de Inventarios y Calidad (01.03-A). */
export const es = (x: number, d: number) => x.toLocaleString('es-BO', { maximumFractionDigits: d }), pct = (x: number | null) => (x === null ? 'Sin base' : `${es(x, 2)} %`), n = (x: number, uno: string, varios: string) => `${es(x, 0)} ${x === 1 ? uno : varios}`;
export type Kg = (x: number | null, falta?: string) => string;
/** Los decimales que tenga el registro: tres en kilos y seis en toneladas. Redondear antes fabricaría diferencias. */
export const formato = (t: boolean): Kg => (x, falta = 'Sin dato') => (x === null ? falta : `${t ? es(x / 1000, 6) : es(x, 3)}\u00a0${t ? 't' : 'kg'}`);
/** Los textos que arma el servidor llevan kilos: aquí se pasan a la unidad elegida. */
export const enUnidad = (s: string, t: boolean) => (t ? s.replace(/(-?\d[\d.]*(?:,\d+)?) kg/g, (_, x: string) => `${es(Number(x.replaceAll('.', '').replace(',', '.')) / 1000, 6)} t`) : s);

export const Linea = ({ t, children, tono }: { t: ReactNode; children: ReactNode; tono?: 'atencion' | 'alerta' }) => <div className="rg-renglon"><dt>{t}</dt><dd className={tono}>{children}</dd></div>;
export const Caja = ({ id, titulo, ver, nota, children }: { id: string; titulo: string; ver?: ReactNode; nota?: ReactNode; children: ReactNode }) => <section className="rg-decidir ri-caja" aria-labelledby={`ri-${id}`}><header><h2 id={`ri-${id}`}>{titulo}</h2>{ver}</header>{nota && <p className="pg-nota">{nota}</p>}{children}</section>;
export interface Col { t: string; der?: boolean }
/** Tabla que en el celular se lee como tarjetas. */
export function Tabla({ titulo, cols, filas, vacio = 'Nada que mostrar.' }: { titulo: string; cols: Col[]; filas: ReactNode[][]; vacio?: string }) {
  return !filas.length ? <p className="pg-vacio">{vacio}</p> : (
    <div className="tabla-desplazable" tabIndex={0} role="region" aria-label={titulo}><table className={`pg-tabla pg-apilable${cols.length > 7 ? ' pg-ancha' : ''}`}>
      <thead><tr>{cols.map((c) => <th key={c.t} scope="col" className={c.der ? 'der' : undefined}>{c.t}</th>)}</tr></thead>
      <tbody>{filas.map((f, i) => <tr key={i}>{f.map((c, k) => <td key={k} data-t={cols[k]!.t} className={cols[k]!.der ? 'der' : undefined}>{c}</td>)}</tr>)}</tbody>
    </table></div>
  );
}
export const Marca = ({ tono, children }: { tono: 'bien' | 'atencion' | 'alerta'; children: ReactNode }) => <span className={`pg-tono ${tono}`}><span aria-hidden="true">{tono === 'bien' ? '✓' : tono === 'alerta' ? '▲' : '!'}</span> {children}</span>;
export const diferencia = (d: { kg: number; pct: number | null } | null, kg: Kg) => (d ? `${d.kg > 0 ? '+' : ''}${kg(d.kg)}${d.pct === null ? '' : `, ${pct(d.pct)}`}` : 'Sin base');
export const COLOR: Record<Grupo, string> = { materia_prima: 'g1', aditivo: 'g2', subproducto: 'g3', terminado: 'g4', otro: 'g6' };

/** Desde dónde se abre la composición: una categoría, una ubicación o un producto. */
export interface Foco { grupo?: Grupo; lugar?: string; producto?: string }
export interface Propio { v: VistaInv; kg: Kg; t: boolean; ir: (d: DetalleInv, foco?: Foco) => void }

const Abrir = createContext<(id: string) => void>(() => undefined);
export const AbrirLote = Abrir.Provider;
/** Un lote se abre siempre en la misma ficha, desde cualquier tabla. */
export function Lote({ id, children }: { id: string; children: ReactNode }) { const abrir = useContext(Abrir); return <button type="button" className="ri-ver" aria-haspopup="dialog" onClick={() => abrir(id)}>{children}</button>; }

const MIN = 60_000, TOPE = 5 * MIN;
export type Vigencia = 'si' | 'comprobando' | 'no' | 'sin-respuesta';
/**
 * Lo que está en pantalla vale mientras el servidor diga que esta persona puede verlo. Se pregunta cada minuto, al volver a la pestaña, al volver atrás y antes de imprimir.
 * Un no retira los datos en el acto; si el servidor no contesta por cinco minutos, también.
 */
export function useVigencia(leido: string): { vigencia: Vigencia; comprobar: () => Promise<boolean>; reciente: () => boolean } {
  const [vigencia, setVigencia] = useState<Vigencia>('si'), bien = useRef(0);
  const comprobar = useRef(async () => {
    try {
      const r = await fetch('/inicio/vigente', { cache: 'no-store', redirect: 'manual' });
      if (r.status === 204) { bien.current = Date.now(); setVigencia('si'); return true; }
      if (r.status < 500) { setVigencia('no'); return false; }
    } catch { /* Sin red: decide el tiempo que pasó. */ }
    if (Date.now() - bien.current > TOPE) setVigencia('sin-respuesta');
    return false;
  }).current;
  // Una página que el navegador guardó puede ser de antes de un cambio de permiso: no se dibuja hasta preguntar.
  useLayoutEffect(() => { if (Math.abs(Date.now() - Date.parse(leido)) > 2 * MIN) { setVigencia('comprobando'); void comprobar(); } else bien.current = Date.now(); }, [leido, comprobar]);
  useEffect(() => {
    const t = setInterval(comprobar, MIN), ver = () => { if (document.visibilityState === 'visible') void comprobar(); }, volver = (e: PageTransitionEvent) => { if (e.persisted) { setVigencia('comprobando'); void comprobar(); } };
    document.addEventListener('visibilitychange', ver); window.addEventListener('pageshow', volver);
    return () => { clearInterval(t); document.removeEventListener('visibilitychange', ver); window.removeEventListener('pageshow', volver); };
  }, [comprobar]);
  return { vigencia, comprobar, reciente: () => Date.now() - bien.current < 1.5 * MIN };
}
/** Lo que se ve cuando ya no se puede mostrar saldos: nunca lo último que hubo. */
export function Retirado({ vigencia, reintentar }: { vigencia: Exclude<Vigencia, 'si'>; reintentar: () => void }) {
  return <section className="aviso-alerta ri-retirado" role="alert"><strong>{vigencia === 'no' ? 'Los saldos se retiraron de esta pantalla' : vigencia === 'comprobando' ? 'Comprobando su acceso' : 'No se pudo comprobar su acceso'}</strong><p>{vigencia === 'no' ? 'Cambió su permiso o hay un conteo a ciegas abierto. Lo que tenía congelado también se borró.' : vigencia === 'comprobando' ? 'La página estaba guardada: se pregunta al servidor antes de mostrar saldos.' : 'El servidor lleva cinco minutos sin responder. Los saldos vuelven cuando conteste.'}</p><button type="button" className="boton secundario" onClick={reintentar}>Volver a intentar</button></section>;
}
