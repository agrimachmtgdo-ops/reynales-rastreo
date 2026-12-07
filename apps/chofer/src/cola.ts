import * as SQLite from 'expo-sqlite';
import type { PosicionCompacta } from '@reynales/shared';

/**
 * Cola local de posiciones: se guardan siempre aquí primero y se borran
 * solo cuando el servidor confirma. Así no se pierde nada sin señal.
 *
 * Cada punto lleva el viaje (asignación) al que pertenece: al empezar un viaje nuevo
 * los puntos sin enviar del anterior se conservan y se envían a su propio viaje.
 */
let db: SQLite.SQLiteDatabase | null = null;

/** Tope de puntos guardados (≈ 10 días de viaje sin señal). Al pasarlo se descartan los más viejos. */
export const MAX_PENDIENTES = 20_000;

async function abrir() {
  if (!db) {
    const base = await SQLite.openDatabaseAsync('rastreo.db');
    await base.execAsync(`
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS pendientes (
        t INTEGER PRIMARY KEY,   -- segundos unix (evita duplicados del mismo segundo)
        lat INTEGER NOT NULL, lon INTEGER NOT NULL,
        vel INTEGER NOT NULL, prec INTEGER NOT NULL, sim INTEGER NOT NULL
      );
    `);
    // Versiones hasta 0.2.0 no guardaban el viaje: esos puntos (a = NULL) son del viaje vigente.
    const columnas = await base.getAllAsync<{ name: string }>('PRAGMA table_info(pendientes)');
    if (!columnas.some((c) => c.name === 'a')) await base.execAsync('ALTER TABLE pendientes ADD COLUMN a TEXT');
    db = base;
  }
  return db;
}

export async function encolar(posiciones: PosicionCompacta[], asignacion: string) {
  if (posiciones.length === 0) return;
  const base = await abrir();
  await base.withTransactionAsync(async () => {
    for (const p of posiciones) {
      await base.runAsync(
        'INSERT OR IGNORE INTO pendientes (t, lat, lon, vel, prec, sim, a) VALUES (?, ?, ?, ?, ?, ?, ?)',
        p[0], p[1], p[2], p[3], p[4], p[5], asignacion,
      );
    }
    // Tope: si el teléfono pasó muchos días sin señal, se descartan los puntos más viejos.
    await base.runAsync(
      `DELETE FROM pendientes WHERE t IN (
         SELECT t FROM pendientes ORDER BY t
          LIMIT MAX(0, (SELECT COUNT(*) FROM pendientes) - ?))`,
      MAX_PENDIENTES,
    );
  });
}

export interface Lote {
  /** Viaje al que pertenecen todos los puntos del lote. */
  asignacion: string;
  posiciones: PosicionCompacta[];
}

/**
 * Lote de puntos de un solo viaje, empezando por el viaje del punto más antiguo.
 * Los puntos sin viaje (versiones anteriores) se toman como del viaje vigente.
 */
export async function tomarLote(maximo: number, vigente: string): Promise<Lote | null> {
  const base = await abrir();
  const primero = await base.getFirstAsync<{ a: string }>(
    'SELECT COALESCE(a, ?) AS a FROM pendientes ORDER BY t LIMIT 1', vigente,
  );
  if (!primero) return null;
  const filas = await base.getAllAsync<{ t: number; lat: number; lon: number; vel: number; prec: number; sim: number }>(
    'SELECT t, lat, lon, vel, prec, sim FROM pendientes WHERE COALESCE(a, ?) = ? ORDER BY t LIMIT ?',
    vigente, primero.a, maximo,
  );
  return {
    asignacion: primero.a,
    posiciones: filas.map((f) => [f.t, f.lat, f.lon, f.vel, f.prec, f.sim === 1 ? 1 : 0]),
  };
}

/** Borra exactamente los puntos que el servidor confirmó (por su segundo, que es la clave). */
export async function confirmar(lote: PosicionCompacta[]) {
  if (lote.length === 0) return;
  const base = await abrir();
  await base.withTransactionAsync(async () => {
    for (const p of lote) await base.runAsync('DELETE FROM pendientes WHERE t = ?', p[0]);
  });
}

export async function contarPendientes(): Promise<number> {
  const base = await abrir();
  const fila = await base.getFirstAsync<{ n: number }>('SELECT COUNT(*) AS n FROM pendientes');
  return fila?.n ?? 0;
}

/**
 * Descarta los puntos de un viaje: el servidor ya no los acepta (viaje cerrado hace
 * más de 7 días o sin acceso) o el viaje no llegó a iniciarse (privacidad del chofer).
 */
export async function descartarViaje(asignacion: string, vigente: string | null) {
  const base = await abrir();
  if (asignacion === vigente) {
    await base.runAsync('DELETE FROM pendientes WHERE a = ? OR a IS NULL', asignacion);
  } else {
    await base.runAsync('DELETE FROM pendientes WHERE a = ?', asignacion);
  }
}
