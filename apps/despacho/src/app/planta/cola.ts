'use client';
import { useSyncExternalStore } from 'react';
import {
  CLAVE_COLA, EVENTO_COLA, agregarACola, guardarCola, leerCola, limpiarError, marcarError, quitarDeCola, type Almacen, type ItemCola,
} from '@/lib/colaPlanta';

const almacen = (): Almacen | null => {
  try {
    return typeof window === 'undefined' ? null : window.localStorage;
  } catch {
    return null;
  }
};
const avisar = () => window.dispatchEvent(new Event(EVENTO_COLA));

/** Guarda un evento en la tableta. false si el navegador no deja guardar (modo privado o sin espacio). */
export function encolar(item: ItemCola): boolean {
  const ok = guardarCola(almacen(), agregarACola(leerCola(almacen()), item));
  if (ok) avisar();
  return ok;
}
export function sacarDeCola(uid: string) {
  guardarCola(almacen(), quitarDeCola(leerCola(almacen()), uid));
  olvidarPin(uid);
  avisar();
}
export function anotarError(uid: string, error: string, pidePin = false) {
  guardarCola(almacen(), marcarError(leerCola(almacen()), uid, error, pidePin));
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

// C5 · PIN del jefe para un registro en cola: solo en la memoria de la pantalla, nunca en la tableta.
const pines = new Map<string, string>();
export const guardarPin = (uid: string, pin: string) => { if (pin) pines.set(uid, pin); };
export const pinDe = (uid: string) => pines.get(uid) ?? '';
export const olvidarPin = (uid: string) => { pines.delete(uid); };
