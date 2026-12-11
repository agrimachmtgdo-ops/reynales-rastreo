/**
 * Cola sin conexión de la tableta de planta (Control de producción · Fase 2d; C5).
 * Eventos (consumo, merma, parada, humedad, energía, nota), envasado, transferencia de subproducto
 * y cierre del turno: si se corta la señal quedan guardados en la tableta con su identificador y se
 * envían solos al volver, en el orden en que se anotaron. La base ignora un envío repetido (mismo uid).
 * Abrir el turno necesita señal. El PIN del jefe NO se guarda en la tableta: queda solo en la memoria
 * de la pantalla hasta enviarse (si la tableta se recarga antes, el registro pide la firma de nuevo).
 */

export interface EventoEnCola {
  uid: string; tipo: string; nota?: string | null;
  [clave: string]: unknown;
}
export interface ItemCola {
  turnoId: string;
  evento: EventoEnCola;
  /** Cuándo se anotó en la tableta (ISO). */
  creado: string;
  /** Lo que se muestra en «Lo registrado» mientras no se envía. */
  titulo: string;
  detalle: string;
  /** La base lo rechazó (no es falta de señal): queda a la vista para que el jefe lo descarte. */
  error?: string;
}

/** Lo mínimo de localStorage (para probar sin navegador). */
export interface Almacen { getItem(k: string): string | null; setItem(k: string, v: string): void }

export const CLAVE_COLA = 'reynales.planta.cola.v1';
export const EVENTO_COLA = 'reynales-cola-planta';

export function leerCola(a: Almacen | null): ItemCola[] {
  if (!a) return [];
  try {
    const v = JSON.parse(a.getItem(CLAVE_COLA) ?? '[]');
    return Array.isArray(v) ? v.filter((x) => x && typeof x.turnoId === 'string' && x.evento && typeof x.evento.uid === 'string') : [];
  } catch {
    return [];
  }
}

export function guardarCola(a: Almacen | null, items: ItemCola[]): boolean {
  if (!a) return false;
  try {
    a.setItem(CLAVE_COLA, JSON.stringify(items));
    return true;
  } catch {
    return false;
  }
}

/** Agrega un evento (sin repetir el uid). Devuelve la cola nueva. */
export function agregarACola(items: ItemCola[], item: ItemCola): ItemCola[] {
  return items.some((x) => x.evento.uid === item.evento.uid) ? items : [...items, item];
}

export const quitarDeCola = (items: ItemCola[], uid: string) => items.filter((x) => x.evento.uid !== uid);
export const marcarError = (items: ItemCola[], uid: string, error: string) =>
  items.map((x) => (x.evento.uid === uid ? { ...x, error } : x));
export const pendientesDe = (items: ItemCola[], turnoId: string) => items.filter((x) => x.turnoId === turnoId);

const horaLaPaz = (iso: string) =>
  new Date(iso).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' });

/**
 * El evento tal como se envía: la base pone la hora de llegada, así que la hora real
 * en que se anotó sin señal va en la nota (hasta 500 letras).
 */
export function eventoParaEnviar(item: ItemCola): EventoEnCola {
  const marca = `Anotado sin señal a las ${horaLaPaz(item.creado)}`;
  if (item.evento.tipo === 'nota' || item.evento.tipo === 'cierre') return item.evento;
  const nota = item.evento.nota ? `${item.evento.nota} · ${marca}` : marca;
  return { ...item.evento, nota: nota.slice(0, 500) };
}

/** ¿Falló por falta de señal (y no porque la base lo rechazó)? */
export function esFaltaDeSenal(e: unknown, enLinea: boolean): boolean {
  if (!enLinea) return true;
  const m = e instanceof Error ? `${e.name} ${e.message}` : String(e);
  return /fetch|network|failed to|load failed|timeout|abort/i.test(m);
}

/** C5 · Tipos que no son eventos sueltos: cada uno va a su propia acción. */
export type TipoEspecial = 'envasado' | 'transferencia' | 'cierre';
export const esEspecial = (tipo: string): tipo is TipoEspecial => tipo === 'envasado' || tipo === 'transferencia' || tipo === 'cierre';

/** Registros de la cola que siguen esperando señal (sin los que la base rechazó). */
export const esperandoSenal = (items: ItemCola[]) => items.filter((x) => !x.error).length;

export const MENSAJE_CIERRE_CON_ERROR =
  'No se cerró: hay un registro anterior de este turno que no se guardó. Revíselo, descártelo y cierre de nuevo.';

export type ResultadoEnvio = { ok: true } | { ok: false; mensaje: string };

/** Lo que necesita vaciarCola (inyectado para probarlo sin navegador ni servidor). */
export interface EnvioCola {
  leer(): ItemCola[];
  quitar(uid: string): void;
  anotarError(uid: string, error: string): void;
  /** Envía un registro. Lanza si no hay señal; responde ok:false si la base lo rechaza. */
  enviarUno(item: ItemCola): Promise<ResultadoEnvio>;
  enLinea(): boolean;
  /** Error que no es de señal ni del registro (por ejemplo, versión vieja del panel): se detiene sin marcar. */
  detener?(e: unknown): boolean;
}

let enCurso: Promise<{ enviados: number; sinSenal: boolean }> | null = null;

/**
 * Envía la cola en orden, cada registro UNA vez: si falta la señal se detiene y lo que queda espera
 * (el orden se conserva: un cierre nunca se adelanta a los registros anotados antes). Si ya hay un envío
 * en curso, devuelve ese mismo (dos llamadas a la vez no envían dos veces).
 */
export function vaciarCola(d: EnvioCola): Promise<{ enviados: number; sinSenal: boolean }> {
  if (enCurso) return enCurso;
  enCurso = (async () => {
    let enviados = 0;
    if (!d.enLinea()) return { enviados, sinSenal: true };
    for (const item of d.leer().filter((x) => !x.error)) {
      // Sigue en la cola (otro envío pudo sacarlo) y sin error.
      if (!d.leer().some((x) => x.evento.uid === item.evento.uid && !x.error)) continue;
      if (item.evento.tipo === 'cierre'
        && d.leer().some((x) => x.turnoId === item.turnoId && x.error && x.evento.uid !== item.evento.uid)) {
        d.anotarError(item.evento.uid, MENSAJE_CIERRE_CON_ERROR);
        continue;
      }
      try {
        const r = await d.enviarUno(item);
        if (r.ok) { d.quitar(item.evento.uid); enviados += 1; } else d.anotarError(item.evento.uid, r.mensaje);
      } catch (e) {
        if (esFaltaDeSenal(e, d.enLinea())) return { enviados, sinSenal: true };
        if (d.detener?.(e)) return { enviados, sinSenal: false };
        d.anotarError(item.evento.uid, 'No se pudo enviar. Revise el registro.');
      }
    }
    return { enviados, sinSenal: false };
  })().finally(() => { enCurso = null; });
  return enCurso;
}
