/**
 * Recuperación del turno sin señal. Mientras hay señal, el equipo guarda una copia mínima del turno abierto; si se reinicia sin
 * internet, con ella se puede seguir anotando. La copia no lleva PIN, contraseñas, saldos, kilos ni nombres de personas.
 * La identidad se comprueba con la sesión que el equipo ya tenía: misma cuenta y permiso de la base sin vencer. Al volver la
 * señal, la base comprueba otra vez la sesión, el permiso y cada registro. Firmar, cerrar y aprobar necesita señal.
 */
import type { AccionMarcha, Marcha, ParadaTipo, TurnoOp } from './operacionTurno.ts';
import type { Almacen } from './colaPlanta.ts';

export const CLAVE_COPIA = 'reynales.planta.turno.v1';
type MarchaCopia = { uid: string; equipo_id: string; accion: AccionMarcha; ocurrido_en: string; parada_tipo: ParadaTipo | null };
export interface CopiaTurno {
  turno_id: string; linea: string; turno: string; fecha: string; inicio: string; fin: string; vence: string; guardado: string;
  equipos: { id: string; nombre: string; recibida_en: string | null }[]; marcha: MarchaCopia[]; motivos: { id: string; nombre: string; parada_tipo: ParadaTipo | null }[];
  ingredientes: { id: string; codigo: string; nombre: string | null; lotes: { id: string; codigo: string; producto: string }[] }[];
}
export interface CopiaEquipo { cuenta: string; turnos: CopiaTurno[] }

/** Solo lo necesario, nombrado campo por campo: lo que la pantalla tenga de más no llega a la copia. */
export function armarCopia(x: {
  turno: { id: string; fecha: string; linea: string; nombre: string }; d: Pick<TurnoOp, 'inicio' | 'fin' | 'equipos' | 'marcha'>; motivos: { id: string; nombre: string; parada_tipo: ParadaTipo | null }[];
  silos: { id: string; codigo: string; nombre?: string | null; lotes: { id: string; codigo: string; producto: string; clase: string }[] }[]; vence: string; ahora: string;
}): CopiaTurno {
  return {
    turno_id: x.turno.id, linea: x.turno.linea, turno: x.turno.nombre, fecha: x.turno.fecha, inicio: x.d.inicio, fin: x.d.fin, vence: x.vence, guardado: x.ahora,
    equipos: x.d.equipos.map(({ id, nombre, recibida_en }) => ({ id, nombre, recibida_en })),
    marcha: x.d.marcha.filter((m) => !m.anulado_en && !m.en_cola).map(({ uid, equipo_id, accion, ocurrido_en, parada_tipo }) => ({ uid, equipo_id, accion, ocurrido_en, parada_tipo })),
    motivos: x.motivos.map(({ id, nombre, parada_tipo }) => ({ id, nombre, parada_tipo })),
    ingredientes: x.silos.map((s) => ({ id: s.id, codigo: s.codigo, nombre: s.nombre ?? null, lotes: s.lotes.filter((l) => l.clase === 'aditivo').map(({ id, codigo, producto }) => ({ id, codigo, producto })) })),
  };
}
export function leerCopia(a: Almacen | null): CopiaEquipo | null {
  try {
    const v = JSON.parse(a?.getItem(CLAVE_COPIA) ?? 'null') as CopiaEquipo | null;
    return v && typeof v.cuenta === 'string' && Array.isArray(v.turnos) ? { cuenta: v.cuenta, turnos: v.turnos.filter((t) => t && typeof t.turno_id === 'string' && Array.isArray(t.equipos) && Array.isArray(t.marcha) && Number.isFinite(Date.parse(t.vence))) } : null;
  } catch { return null; }
}
/** Pone o quita la copia de un turno. Otra cuenta empieza de cero. */
export function conTurno(c: CopiaEquipo | null, cuenta: string, turnoId: string, copia: CopiaTurno | null, ahora: number): CopiaEquipo {
  const otros = (c?.cuenta === cuenta ? c.turnos : []).filter((t) => t.turno_id !== turnoId && Date.parse(t.vence) > ahora);
  return { cuenta, turnos: copia ? [...otros, copia] : otros };
}

/** Cuenta de la sesión que guarda el equipo (`sb-…-auth-token`, entera o en partes). null: no hay sesión. No la valida: eso lo hace la base al recibir. */
export function cuentaDeLaSesion(cookies: string): string | null {
  const partes = cookies.split(';').map((x) => x.trim()).flatMap((x) => { const i = x.indexOf('='), m = /^sb-.+-auth-token(?:\.(\d+))?$/.exec(x.slice(0, i)); return m ? [{ n: Number(m[1] ?? -1), v: x.slice(i + 1) }] : []; });
  if (!partes.length) return null;
  const deBase64 = (t: string) => new TextDecoder().decode(Uint8Array.from(atob(t.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0)));
  try {
    const t = decodeURIComponent(partes.sort((a, b) => a.n - b.n).map((p) => p.v).join(''));
    const s = JSON.parse(t.startsWith('base64-') ? deBase64(t.slice(7)) : t) as { access_token?: string; refresh_token?: string };
    if (!s.access_token || !s.refresh_token) return null;
    const sub = (JSON.parse(deBase64(s.access_token.split('.')[1] ?? '')) as { sub?: unknown }).sub;
    return typeof sub === 'string' && sub ? sub : null;
  } catch { return null; }
}

export type Recuperacion = { ok: true; cuenta: string; turnos: CopiaTurno[] } | { ok: false; motivo: 'sin_copia' | 'sin_sesion' | 'otra_cuenta' | 'vencido' };
/** ¿Se puede seguir anotando en este equipo? Solo con la misma sesión y antes de que venza el permiso. */
export function puedeRecuperar(c: CopiaEquipo | null, sesion: string | null, ahora: number): Recuperacion {
  if (!c?.turnos.length) return { ok: false, motivo: 'sin_copia' };
  if (!sesion) return { ok: false, motivo: 'sin_sesion' };
  if (sesion !== c.cuenta) return { ok: false, motivo: 'otra_cuenta' };
  const turnos = c.turnos.filter((t) => Date.parse(t.vence) > ahora);
  return turnos.length ? { ok: true, cuenta: c.cuenta, turnos } : { ok: false, motivo: 'vencido' };
}
/** La marcha guardada, con la forma que usa la pantalla. */
export const marchaDeCopia = (t: CopiaTurno): Marcha[] => t.marcha.map((m) => ({
  ...m, equipo: t.equipos.find((e) => e.id === m.equipo_id)?.nombre ?? '', motivo: null, motivo_id: null, nota: null, corrige_uid: null, antes_en: null, antes_accion: null, justificacion: null,
  registrado_en: m.ocurrido_en, por: null, anulado_en: null, anulado_por: null, motivo_anulacion: null,
}));
