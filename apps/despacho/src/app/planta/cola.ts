'use client';
import { useSyncExternalStore } from 'react';
import {
  CLAVE_COLA, CLAVE_CONFIRMADOS, EVENTO_COLA, agregarACola, agregarConfirmado, guardarCola, leerCola, leerConfirmados, limpiarError, marcarError, quitarDeCola, type Almacen, type Confirmado, type ItemCola,
} from '@/lib/colaPlanta';
import { sinCantidades } from '@/lib/operacionTurno';

const almacen = (): Almacen | null => {
  try {
    return typeof window === 'undefined' ? null : window.localStorage;
  } catch {
    return null;
  }
};
const avisar = () => window.dispatchEvent(new Event(EVENTO_COLA));

// Cuenta con la que se abrió la pantalla: cada registro la lleva, para que otra no lo envíe a su nombre.
export interface CuentaPlanta { id: string; nombre: string; planta?: string | null }
let cuenta: CuentaPlanta | null = null;
export const fijarCuenta = (c: CuentaPlanta | null) => { cuenta = c; };
export const cuentaDeLaPantalla = () => cuenta;
const VERSION = process.env.NEXT_PUBLIC_VERSION_APP ?? 'local';

// Pantalla abierta desde la copia del turno, tras un reinicio sin señal: cada registro lo dice y la base comprueba el permiso.
let recuperado = false;
export const fijarRecuperado = (si: boolean) => { recuperado = si; };

// Conteo físico abierto: los avisos de la base que se guardan en el equipo no llevan cantidades.
let conteo = false;
export const fijarConteo = (si: boolean) => { conteo = si; };

/** Identificador de este equipo: dice de dónde salió cada registro y cuántos le faltan enviar. */
const CLAVE_DISPOSITIVO = 'reynales.planta.dispositivo';
const CLAVE_INFORMADOS = 'reynales.planta.informados';
export function dispositivo(): string | null {
  try {
    const a = almacen();
    if (!a) return null;
    let id = a.getItem(CLAVE_DISPOSITIVO);
    if (!id) { id = crypto.randomUUID(); a.setItem(CLAVE_DISPOSITIVO, id); }
    return id;
  } catch { return null; }
}
export function leerInformados(): Record<string, number> {
  try { return JSON.parse(almacen()?.getItem(CLAVE_INFORMADOS) ?? '{}') as Record<string, number>; } catch { return {}; }
}
export function guardarInformados(x: Record<string, number>) {
  try { almacen()?.setItem(CLAVE_INFORMADOS, JSON.stringify(Object.fromEntries(Object.entries(x).filter(([, n]) => n > 0)))); } catch { /* se informa otra vez */ }
}

/** Guarda un evento en la tableta. false si el navegador no deja guardar (modo privado o sin espacio). */
export function encolar(item: ItemCola): boolean {
  const ok = guardarCola(almacen(), agregarACola(leerCola(almacen()), {
    ...item, usuario: item.usuario ?? cuenta?.id, usuarioNombre: item.usuarioNombre ?? cuenta?.nombre, planta: item.planta ?? cuenta?.planta ?? undefined, version: item.version ?? VERSION,
    dispositivo: item.dispositivo ?? dispositivo() ?? undefined, recuperado: item.recuperado ?? (recuperado || undefined),
  }));
  if (ok) avisar();
  return ok;
}
export function sacarDeCola(uid: string) {
  guardarCola(almacen(), quitarDeCola(leerCola(almacen()), uid));
  olvidarPin(uid);
  avisar();
}
/** La base lo recibió: sale de la cola y queda un momento a la vista como confirmado. */
export function confirmarDeCola(uid: string, nota?: string) {
  const a = almacen(), x = leerCola(a).find((i) => i.evento.uid === uid);
  if (x) try { a?.setItem(CLAVE_CONFIRMADOS, JSON.stringify(agregarConfirmado(leerConfirmados(a), x, new Date().toISOString(), nota))); } catch { /* es solo un aviso */ }
  sacarDeCola(uid);
}
export function anotarError(uid: string, error: string, pidePin = false) {
  guardarCola(almacen(), marcarError(leerCola(almacen()), uid, conteo ? sinCantidades(error) : error, pidePin));
  avisar();
}
/** Pide a la barra de la tableta que envíe la cola ahora (ColaPlanta lo escucha). */
export const EVENTO_REINTENTAR = 'reynales-cola-reintentar';
/** «Reintentar»: el registro vuelve a esperar su envío y se intenta enseguida. */
export function reintentar(uid: string) {
  guardarCola(almacen(), limpiarError(leerCola(almacen()), uid));
  avisar();
  window.dispatchEvent(new Event(EVENTO_REINTENTAR));
}
/** «Reintentar» de la barra: todos los registros con error (menos los que esperan el PIN) y se envía la cola. */
export function reintentarErrores() {
  let items = leerCola(almacen());
  for (const x of items) if (x.error && !x.pidePin) items = limpiarError(items, x.evento.uid);
  guardarCola(almacen(), items);
  avisar();
  window.dispatchEvent(new Event(EVENTO_REINTENTAR));
}
/** PIN escrito de nuevo para un registro firmado: queda en memoria (nunca en la tableta) y se reintenta. */
export function firmarYReintentar(uid: string, pin: string) {
  guardarPin(uid, pin);
  reintentar(uid);
}
/** Guarda y pide el envío enseguida: el mismo camino con señal y sin ella, siempre con el mismo identificador. */
export function guardarYEnviar(item: ItemCola): boolean {
  if (!encolar(item)) return false;
  window.dispatchEvent(new Event(EVENTO_REINTENTAR));
  return true;
}
export const colaActual = () => leerCola(almacen());

// Instantánea estable para useSyncExternalStore (misma referencia mientras no cambie el texto guardado).
let ultimoTexto: string | null = null;
let ultimaCola: ItemCola[] = [];
const VACIA: ItemCola[] = [];
function instantanea(): ItemCola[] {
  let texto: string | null = null;
  try { texto = almacen()?.getItem(CLAVE_COLA) ?? null; } catch { texto = null; }
  if (texto !== ultimoTexto) {
    ultimoTexto = texto;
    ultimaCola = leerCola(almacen());
  }
  return ultimaCola;
}
function suscribir(cambio: () => void) {
  window.addEventListener(EVENTO_COLA, cambio);
  window.addEventListener('storage', cambio);
  return () => {
    window.removeEventListener(EVENTO_COLA, cambio);
    window.removeEventListener('storage', cambio);
  };
}

/** La cola de la tableta, viva (vacía al dibujar en el servidor). */
export function useCola(): ItemCola[] {
  return useSyncExternalStore(suscribir, instantanea, () => VACIA);
}

let textoConfirmados: string | null = null, ultimosConfirmados: Confirmado[] = [];
const SIN_CONFIRMADOS: Confirmado[] = [];
function instantaneaConfirmados(): Confirmado[] {
  let t: string | null = null;
  try { t = almacen()?.getItem(CLAVE_CONFIRMADOS) ?? null; } catch { t = null; }
  if (t !== textoConfirmados) { textoConfirmados = t; ultimosConfirmados = leerConfirmados(almacen()); }
  return ultimosConfirmados;
}
/** Lo último que este equipo envió y la base confirmó. */
export const useConfirmados = () => useSyncExternalStore(suscribir, instantaneaConfirmados, () => SIN_CONFIRMADOS);

// C5 · PIN del jefe para un registro en cola: solo en la memoria de la pantalla, nunca en la tableta.
const pines = new Map<string, string>();
export const guardarPin = (uid: string, pin: string) => { if (pin) pines.set(uid, pin); };
export const pinDe = (uid: string) => pines.get(uid) ?? '';
export const olvidarPin = (uid: string) => { pines.delete(uid); };
