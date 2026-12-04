/**
 * Cola sin conexión de la tableta de planta (Control de producción · Fase 2d).
 * Solo eventos (consumo, merma, parada, humedad, energía, nota): si se corta la señal
 * quedan guardados en la tableta con su identificador y se envían solos al volver.
 * La base ignora un envío repetido (mismo uid). Abrir, cerrar y envasar necesitan señal.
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
  if (item.evento.tipo === 'nota') return item.evento;
  const nota = item.evento.nota ? `${item.evento.nota} · ${marca}` : marca;
  return { ...item.evento, nota: nota.slice(0, 500) };
}

/** ¿Falló por falta de señal (y no porque la base lo rechazó)? */
export function esFaltaDeSenal(e: unknown, enLinea: boolean): boolean {
  if (!enLinea) return true;
  const m = e instanceof Error ? `${e.name} ${e.message}` : String(e);
  return /fetch|network|failed to|load failed|timeout|abort/i.test(m);
}
