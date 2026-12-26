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
  /** Choca con lo que ya guardó la base (otra tableta, otro turno o una versión nueva): se revisa, no se fuerza. */
  conflicto?: boolean;
  /** Cuenta que lo anotó: en una tableta compartida, otra cuenta no lo envía a su nombre. */
  usuario?: string;
  usuarioNombre?: string;
  /** Planta y versión de la pantalla en que se anotó. */
  planta?: string;
  version?: string;
  /** Identificador de este equipo, y si se anotó tras un reinicio sin señal (la base comprueba el permiso). */
  dispositivo?: string;
  recuperado?: boolean;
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
  items.map((x) => (x.evento.uid === uid ? { ...x, error, pidePin: pidePin || undefined, conflicto: (!pidePin && esConflicto(error)) || undefined } : x));
/** «Reintentar» (o PIN escrito de nuevo): el registro vuelve a esperar su envío, en el mismo lugar de la cola. */
export const limpiarError = (items: ItemCola[], uid: string) =>
  items.map((x) => (x.evento.uid === uid ? { ...x, error: undefined, pidePin: undefined, conflicto: undefined } : x));
/** Registros que necesitan el PIN del jefe para enviarse (envasado firmado o cierre). */
export const necesitaPin = (x: ItemCola) => x.evento.tipo === 'cierre' || (x.evento.tipo === 'envasado' && x.evento.pide_pin === true);
export const pendientesDe = (items: ItemCola[], turnoId: string) => items.filter((x) => x.turnoId === turnoId);

/** ¿El rechazo es porque la base ya tiene otra cosa (y no porque falte un dato)? */
export const esConflicto = (mensaje: string) =>
  /actualice la pantalla|ya fue|ya tiene un registro|ya está anotado|ya estaba|ya había|ya se entregó|no corresponde|ya no está vigente/i.test(mensaje);

export type EstadoCola = 'guardado' | 'enviando' | 'firma' | 'conflicto' | 'rechazado' | 'otra_cuenta';
export const ESTADO_COLA: Record<EstadoCola, string> = {
  guardado: 'Guardado en este dispositivo', enviando: 'Pendiente de sincronización', firma: 'Falta la firma', conflicto: 'Conflicto que requiere revisión', rechazado: 'Conflicto que requiere revisión', otra_cuenta: 'Espera a la cuenta que lo anotó',
};
export const CONFIRMADO = 'Confirmado por el servidor';
/** Últimos registros de este equipo que la base confirmó: sin datos del turno, solo su título y sus horas. */
export interface Confirmado { uid: string; turnoId: string; titulo: string; creado: string; confirmado: string; nota?: string }
export const CLAVE_CONFIRMADOS = 'reynales.planta.confirmados.v1';
export function leerConfirmados(a: Almacen | null): Confirmado[] {
  try { const v = JSON.parse(a?.getItem(CLAVE_CONFIRMADOS) ?? '[]'); return Array.isArray(v) ? v.filter((x) => x && typeof x.uid === 'string' && typeof x.turnoId === 'string') : []; } catch { return []; }
}
export const agregarConfirmado = (lista: Confirmado[], x: ItemCola, confirmado: string, nota?: string): Confirmado[] =>
  [{ uid: x.evento.uid, turnoId: x.turnoId, titulo: x.titulo, creado: x.creado, confirmado, ...(nota ? { nota } : {}) }, ...lista.filter((c) => c.uid !== x.evento.uid)].slice(0, 20);
/** ¿Lo anotó otra cuenta? Lo guardado antes de llevar la cuenta se envía como siempre. */
export const esDeOtraCuenta = (x: ItemCola, cuenta: string | null | undefined) => !!x.usuario && !!cuenta && x.usuario !== cuenta;
export function estadoDeCola(x: ItemCola, cuenta: string | null, enviando: boolean): EstadoCola {
  if (esDeOtraCuenta(x, cuenta)) return 'otra_cuenta';
  if (x.pidePin) return 'firma';
  if (x.error) return x.conflicto ? 'conflicto' : 'rechazado';
  return enviando ? 'enviando' : 'guardado';
}
/** Pendientes por turno que se informan a la base (el cierre no se cuenta: es el que espera a los demás). */
export function pendientesPorTurno(items: ItemCola[]): Record<string, number> {
  const r: Record<string, number> = {};
  for (const x of items) if (x.evento.tipo !== 'cierre') r[x.turnoId] = (r[x.turnoId] ?? 0) + 1;
  return r;
}
/** Lo que falta informar: los turnos con pendientes y los que ya quedaron en cero desde el último aviso. */
export function porInformar(items: ItemCola[], informados: Record<string, number>): Record<string, number> {
  const ahora = pendientesPorTurno(items), r: Record<string, number> = {};
  for (const t of new Set([...Object.keys(ahora), ...Object.keys(informados)])) if ((ahora[t] ?? 0) !== (informados[t] ?? 0)) r[t] = ahora[t] ?? 0;
  return r;
}

const horaLaPaz = (iso: string) =>
  new Date(iso).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' });

/**
 * El evento tal como se envía: la base pone la hora de llegada, así que la hora real
 * en que se anotó sin señal va en la nota (hasta 500 letras).
 */
export function eventoParaEnviar(item: ItemCola): EventoEnCola {
  const marca = `Anotado sin señal a las ${horaLaPaz(item.creado)}`;
  if (item.evento.tipo === 'nota' || item.evento.tipo === 'cierre') return item.evento;
  // Operación de turno: la base recibe aparte cuándo se anotó y quién; no hace falta escribirlo en la nota.
  if (esOperacion(item.evento.tipo)) return { ...item.evento, anotado_en: item.creado, usuario: item.usuario ?? null, dispositivo: item.dispositivo ?? null, ...(item.recuperado ? { recuperado: true } : {}) };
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

/** Registros de la operación de turno (etapa 02): marcha, producto en proceso, control técnico, revisión e ingrediente. */
export const esOperacion = (tipo: string) => tipo.startsWith('op_');

/** Registros de la cola que siguen esperando señal (sin los que la base rechazó). */
export const esperandoSenal = (items: ItemCola[]) => items.filter((x) => !x.error).length;

export const MENSAJE_CIERRE_CON_ERROR =
  'No se cerró: hay un registro anterior de este turno que no se guardó. Revíselo, descártelo y cierre de nuevo.';

export type ResultadoEnvio = { ok: true; retenido?: boolean } | { ok: false; mensaje: string; pidePin?: boolean; sinSesion?: boolean };

/** ¿Falló por la sesión o el permiso (401, 42501, JWT, respuesta inesperada del servidor)? */
export function esErrorDeSesion(e: unknown): boolean {
  const m = e instanceof Error ? `${e.name} ${e.message}` : String(e);
  return /\b401\b|42501|jwt|unauthori[sz]ed|unexpected response|respuesta inesperada|sesi[oó]n/i.test(m);
}

export const MENSAJE_CIERRE_OTRA_CUENTA =
  'No se cerró: otra cuenta dejó registros de este turno sin enviar en este equipo. Ingrese con ella, envíelos y cierre de nuevo.';

export interface ResultadoVaciar { enviados: number; sinSenal: boolean; sinSesion?: boolean }

/** Lo que necesita vaciarCola (inyectado para probarlo sin navegador ni servidor). */
export interface EnvioCola {
  leer(): ItemCola[];
  /** La base lo confirmó: sale de la cola. `nota`: lo que conviene saber, si no fue un registro común. */
  quitar(uid: string, nota?: string): void;
  anotarError(uid: string, error: string, pidePin?: boolean): void;
  /** Envía un registro. Lanza si no hay señal; responde ok:false si la base lo rechaza. */
  enviarUno(item: ItemCola): Promise<ResultadoEnvio>;
  enLinea(): boolean;
  /** Cuenta con la que está abierta la sesión, preguntada al servidor. null: sin sesión. Sin esta función no se separa por cuenta. */
  cuenta?(): Promise<string | null>;
  /** Avisa a la base cuánto queda por enviar: antes de un cierre y al terminar. Nunca detiene el envío. */
  informar?(): Promise<void>;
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
    let cuenta: string | null = null;
    if (d.cuenta && d.leer().some((x) => !x.error)) {
      try {
        cuenta = await d.cuenta();
      } catch (e) {
        if (esFaltaDeSenal(e, d.enLinea())) return { enviados, sinSenal: true };
        if (d.detener?.(e)) return { enviados, sinSenal: false };
        return { enviados, sinSenal: false, sinSesion: true };
      }
      if (!cuenta) return { enviados, sinSenal: false, sinSesion: true };
    }
    for (const item of d.leer().filter((x) => !x.error)) {
      // Sigue en la cola (otro envío pudo sacarlo) y sin error.
      if (!d.leer().some((x) => x.evento.uid === item.evento.uid && !x.error)) continue;
      if (esDeOtraCuenta(item, cuenta)) continue;
      if (item.evento.tipo === 'cierre') {
        if (d.leer().some((x) => x.turnoId === item.turnoId && x.evento.uid !== item.evento.uid && esDeOtraCuenta(x, cuenta))) {
          d.anotarError(item.evento.uid, MENSAJE_CIERRE_OTRA_CUENTA);
          continue;
        }
        await d.informar?.().catch(() => {});
      }
      if (item.evento.tipo === 'cierre'
        && d.leer().some((x) => x.turnoId === item.turnoId && x.error && x.evento.uid !== item.evento.uid)) {
        d.anotarError(item.evento.uid, MENSAJE_CIERRE_CON_ERROR);
        continue;
      }
      try {
        const r = await d.enviarUno(item);
        // Sin respuesta legible (la sesión venció y el servidor respondió otra cosa): se detiene sin marcar.
        if (!r || typeof r !== 'object' || typeof r.ok !== 'boolean') return { enviados, sinSenal: false, sinSesion: true };
        if (r.ok) { d.quitar(item.evento.uid, r.retenido ? 'Recibido: espera la regularización del inventario' : undefined); enviados += 1; continue; }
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
