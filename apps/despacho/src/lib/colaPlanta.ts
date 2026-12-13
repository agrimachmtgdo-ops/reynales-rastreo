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
  /** La base lo rechazó (no es falta de señal): queda a la vista para que el jefe lo descarte o lo reintente. */
  error?: string;
  /** Falta o venció la firma del jefe: no es un error del registro; la tableta pide el PIN y lo vuelve a enviar. */
  pidePin?: boolean;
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
export const marcarError = (items: ItemCola[], uid: string, error: string, pidePin = false) =>
  items.map((x) => (x.evento.uid === uid ? { ...x, error, pidePin: pidePin || undefined } : x));
/** «Reintentar» (o PIN escrito de nuevo): el registro vuelve a esperar su envío, en el mismo lugar de la cola. */
export const limpiarError = (items: ItemCola[], uid: string) =>
  items.map((x) => (x.evento.uid === uid ? { ...x, error: undefined, pidePin: undefined } : x));
/** Registros que necesitan el PIN del jefe para enviarse (envasado firmado o cierre). */
export const necesitaPin = (x: ItemCola) => x.evento.tipo === 'cierre' || (x.evento.tipo === 'envasado' && x.evento.pide_pin === true);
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
  // Producción · Fase 2: la hora real del evento es la hora en que se anotó (la base guarda aparte la de llegada).
  const horaReal = item.evento.hora_real ?? (esEspecial(item.evento.tipo) || item.evento.tipo === 'parada' ? undefined : horaLaPaz(item.creado).replace(/^24/, '00'));
  return { ...item.evento, nota: nota.slice(0, 500), ...(horaReal ? { hora_real: horaReal } : {}) };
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

export type ResultadoEnvio = { ok: true } | { ok: false; mensaje: string; pidePin?: boolean; sinSesion?: boolean };

/** ¿Falló por la sesión o el permiso (401, 42501, JWT, respuesta inesperada del servidor)? */
export function esErrorDeSesion(e: unknown): boolean {
  const m = e instanceof Error ? `${e.name} ${e.message}` : String(e);
  return /\b401\b|42501|jwt|unauthori[sz]ed|unexpected response|respuesta inesperada|sesi[oó]n/i.test(m);
}

export interface ResultadoVaciar { enviados: number; sinSenal: boolean; sinSesion?: boolean }

/** Lo que necesita vaciarCola (inyectado para probarlo sin navegador ni servidor). */
export interface EnvioCola {
  leer(): ItemCola[];
  quitar(uid: string): void;
  anotarError(uid: string, error: string, pidePin?: boolean): void;
  /** Envía un registro. Lanza si no hay señal; responde ok:false si la base lo rechaza. */
  enviarUno(item: ItemCola): Promise<ResultadoEnvio>;
  enLinea(): boolean;
  /** Error que no es de señal ni del registro (por ejemplo, versión vieja del panel): se detiene sin marcar. */
  detener?(e: unknown): boolean;
}

let enCurso: Promise<ResultadoVaciar> | null = null;

/**
 * Envía la cola en orden, cada registro UNA vez: si falta la señal se detiene y lo que queda espera
 * (el orden se conserva: un cierre nunca se adelanta a los registros anotados antes). Si ya hay un envío
 * en curso, devuelve ese mismo (dos llamadas a la vez no envían dos veces).
 */
export function vaciarCola(d: EnvioCola): Promise<ResultadoVaciar> {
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
        // Sin respuesta legible (la sesión venció y el servidor respondió otra cosa): se detiene sin marcar.
        if (!r || typeof r !== 'object' || typeof r.ok !== 'boolean') return { enviados, sinSenal: false, sinSesion: true };
        if (r.ok) { d.quitar(item.evento.uid); enviados += 1; continue; }
        if (r.sinSesion) return { enviados, sinSenal: false, sinSesion: true };
        d.anotarError(item.evento.uid, r.mensaje, !!r.pidePin);
      } catch (e) {
        if (esFaltaDeSenal(e, d.enLinea())) return { enviados, sinSenal: true };
        if (d.detener?.(e)) return { enviados, sinSenal: false };
        if (esErrorDeSesion(e)) return { enviados, sinSenal: false, sinSesion: true };
        d.anotarError(item.evento.uid, 'No se pudo enviar. Revise el registro y pulse «Reintentar».');
      }
    }
    return { enviados, sinSenal: false };
  })().finally(() => { enCurso = null; });
  return enCurso;
}
