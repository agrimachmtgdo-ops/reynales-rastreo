'use client';
import { useEffect, useState } from 'react';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { esFaltaDeSenal } from '@/lib/colaPlanta';
import type { Asunto } from '@/lib/operacionTurno';
import { confirmarFoto, reservarFoto } from './accionesOperacion';
import { cuentaDeLaPantalla } from './cola';

/**
 * Fotografías del turno sin conexión: la imagen se guarda en el equipo (IndexedDB), se achica a JPEG de hasta 1600 px
 * y sale sola al volver la señal. Se borra del equipo solo cuando la base confirma que el archivo llegó completo.
 */
export interface FotoLocal {
  uid: string; turnoId: string; asunto: Asunto; nota: string | null; tomado_en: string; imagen: Blob; usuario: string | null; usuarioNombre: string | null;
  error?: string;
}
const BASE = 'reynales-planta', TABLA = 'fotos', EVENTO = 'reynales-fotos-planta';
const LADO = 1600;

const abrir = () => new Promise<IDBDatabase>((si, no) => {
  const p = indexedDB.open(BASE, 1);
  p.onupgradeneeded = () => p.result.createObjectStore(TABLA, { keyPath: 'uid' });
  p.onsuccess = () => si(p.result);
  p.onerror = () => no(p.error ?? new Error('No se pudo abrir el almacén del equipo'));
});
async function con<T>(modo: IDBTransactionMode, f: (t: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  const db = await abrir();
  try {
    return await new Promise<T>((si, no) => {
      const tx = db.transaction(TABLA, modo), r = f(tx.objectStore(TABLA));
      tx.oncomplete = () => si(r.result);
      tx.onerror = tx.onabort = () => no(tx.error ?? new Error('No se pudo guardar en el equipo'));
    });
  } finally { db.close(); }
}
const avisar = () => window.dispatchEvent(new Event(EVENTO));
const todas = () => con<FotoLocal[]>('readonly', (t) => t.getAll());

/** Achica la fotografía. Los datos ocultos de la cámara (ubicación) no pasan al archivo nuevo. */
export async function achicar(archivo: Blob): Promise<Blob> {
  const img = await createImageBitmap(archivo, { imageOrientation: 'from-image' });
  const k = Math.min(1, LADO / Math.max(img.width, img.height));
  const c = document.createElement('canvas');
  c.width = Math.max(1, Math.round(img.width * k)); c.height = Math.max(1, Math.round(img.height * k));
  const x = c.getContext('2d');
  if (!x) throw new Error('No se pudo preparar la fotografía');
  x.drawImage(img, 0, 0, c.width, c.height);
  img.close();
  return new Promise((si, no) => c.toBlob((b) => (b ? si(b) : no(new Error('No se pudo preparar la fotografía'))), 'image/jpeg', 0.82));
}
export async function guardarFoto(f: Omit<FotoLocal, 'usuario' | 'usuarioNombre'>): Promise<void> {
  const c = cuentaDeLaPantalla();
  await con('readwrite', (t) => t.put({ ...f, usuario: c?.id ?? null, usuarioNombre: c?.nombre ?? null }));
  avisar();
  void enviarFotos().catch(() => {});
}
export async function descartarFoto(uid: string) { await con('readwrite', (t) => t.delete(uid)); avisar(); }
export async function reintentarFoto(f: FotoLocal) { await con('readwrite', (t) => t.put({ ...f, error: undefined })); avisar(); await enviarFotos(); }

let enCurso: Promise<void> | null = null;
/** Envía las fotografías de la cuenta abierta, una por una. Sin señal, espera. */
export function enviarFotos(): Promise<void> {
  if (enCurso) return enCurso;
  if (typeof indexedDB === 'undefined' || !navigator.onLine) return Promise.resolve();
  enCurso = (async () => {
    const yo = cuentaDeLaPantalla()?.id;
    for (const f of (await todas()).filter((x) => !x.error && (!x.usuario || x.usuario === yo))) {
      try {
        const r = await reservarFoto(f.turnoId, { uid: f.uid, asunto: f.asunto, nota: f.nota, tomado_en: f.tomado_en, bytes: f.imagen.size, tipo_archivo: 'image/jpeg' });
        if (!r.ok) { if (r.sinSesion) return; await con('readwrite', (t) => t.put({ ...f, error: r.mensaje })); avisar(); continue; }
        if (r.estado !== 'confirmada') {
          const { error } = await crearClienteNavegador().storage.from('erp').upload(r.ruta, f.imagen, { contentType: 'image/jpeg', upsert: false });
          // Un archivo que ya estaba es el mismo envío, cortado antes de confirmar.
          if (error && !/exists|duplicate/i.test(error.message)) throw error;
          const c = await confirmarFoto(f.turnoId, f.uid);
          if (!c.ok) { if (!('sinSesion' in c && c.sinSesion)) { await con('readwrite', (t) => t.put({ ...f, error: c.mensaje })); avisar(); } continue; }
        }
        await con('readwrite', (t) => t.delete(f.uid));
        avisar();
      } catch (e) {
        if (esFaltaDeSenal(e, navigator.onLine)) return;
        await con('readwrite', (t) => t.put({ ...f, error: 'No se pudo enviar. Pulse «Reintentar».' }));
        avisar();
      }
    }
  })().finally(() => { enCurso = null; });
  return enCurso;
}

/** Fotografías de este turno que siguen en el equipo. */
export function useFotos(turnoId: string): FotoLocal[] {
  const [f, setF] = useState<FotoLocal[]>([]);
  useEffect(() => {
    let vivo = true;
    const leer = () => { void todas().then((x) => { if (vivo) setF(x.filter((y) => y.turnoId === turnoId)); }).catch(() => {}); };
    leer();
    window.addEventListener(EVENTO, leer);
    return () => { vivo = false; window.removeEventListener(EVENTO, leer); };
  }, [turnoId]);
  return f;
}
