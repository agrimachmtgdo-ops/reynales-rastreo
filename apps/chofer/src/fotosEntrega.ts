import * as SQLite from 'expo-sqlite';
import { Directory, File, Paths } from 'expo-file-system';
import * as Location from 'expo-location';
import * as Network from 'expo-network';
import { supabase } from './supabase';

/**
 * Fotos de la entrega (guía firmada y novedades) y de los avisos de demora. Se guardan primero en el teléfono
 * y se suben cuando hay señal: la prueba de entrega no espera a las fotos. Cada foto
 * se borra del teléfono solo cuando el servidor confirma que la recibió.
 */
let db: SQLite.SQLiteDatabase | null = null;

async function abrir() {
  if (!db) {
    db = await SQLite.openDatabaseAsync('entregas.db');
    await db.execAsync(`
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS fotos_pendientes (
        ruta TEXT PRIMARY KEY,        -- <misión>/entrega-<id>.jpg en el almacenamiento
        asignacion TEXT NOT NULL,
        archivo TEXT NOT NULL,        -- copia local (carpeta de documentos de la app)
        intentos INTEGER NOT NULL DEFAULT 0,
        creado INTEGER NOT NULL
      );
    `);
    // M2: fotos tomadas fuera de Bolivia (roaming caro) se suben solo con Wi-Fi o de vuelta en Bolivia.
    const columnas = await db.getAllAsync<{ name: string }>('PRAGMA table_info(fotos_pendientes)');
    if (!columnas.some((c) => c.name === 'solo_wifi')) {
      await db.execAsync('ALTER TABLE fotos_pendientes ADD COLUMN solo_wifi INTEGER NOT NULL DEFAULT 0');
    }
  }
  return db;
}

function carpeta() {
  const d = new Directory(Paths.document, 'entregas');
  if (!d.exists) d.create({ intermediates: true, idempotent: true });
  return d;
}

function idAleatorio() {
  return `${Date.now().toString(36)}${Math.random().toString(36).slice(2, 10)}`;
}

/** Copia la foto de la cámara a la carpeta de la app (la caché se puede borrar sola). */
export function guardarFotoLocal(uriTemporal: string): string {
  const origen = new File(uriTemporal);
  const destino = new File(carpeta(), `${idAleatorio()}.jpg`);
  origen.copy(destino);
  try { origen.delete(); } catch { /* la caché la limpia el sistema */ }
  return destino.uri;
}

/** Borra una foto local que el chofer descartó antes de enviar. */
export function borrarFotoLocal(uri: string) {
  try {
    const f = new File(uri);
    if (f.exists) f.delete();
  } catch { /* nada que borrar */ }
}

/** Ruta en el almacenamiento para una foto de la entrega de esta misión. */
export function rutaFoto(misionId: string) {
  return `${misionId}/entrega-${idAleatorio()}.jpg`;
}

/** Nombre de archivo para la foto de un aviso de demora (el servidor le pone la carpeta de la misión). */
export function nombreFotoDemora() {
  return `demora-${idAleatorio()}.jpg`;
}

/**
 * Deja fotos en la cola de subida.
 * @param soloWifi foto tomada fuera de Bolivia: se sube solo con Wi-Fi o al volver a Bolivia.
 */
export async function encolarFotos(asignacion: string, fotos: { ruta: string; archivo: string }[], soloWifi = false) {
  if (fotos.length === 0) return;
  const base = await abrir();
  await base.withTransactionAsync(async () => {
    for (const f of fotos) {
      await base.runAsync(
        'INSERT OR IGNORE INTO fotos_pendientes (ruta, asignacion, archivo, creado, solo_wifi) VALUES (?, ?, ?, ?, ?)',
        f.ruta, asignacion, f.archivo, Date.now(), soloWifi ? 1 : 0,
      );
    }
  });
}

/** ¿El teléfono está conectado por Wi-Fi? */
async function conWifi(): Promise<boolean> {
  try {
    const r = await Network.getNetworkStateAsync();
    return r.type === Network.NetworkStateType.WIFI && r.isConnected !== false;
  } catch {
    return false;
  }
}

/**
 * ¿El teléfono está de vuelta en Bolivia? Según la última ubicación conocida (de menos de 12 h),
 * dentro de Bolivia y al este de la frontera con Perú (lejos de Desaguadero, donde las dos
 * redes se cruzan). Sin ubicación se supone que no.
 */
async function enBolivia(): Promise<boolean> {
  try {
    const p = await Location.getLastKnownPositionAsync({ maxAge: 12 * 60 * 60 * 1000 });
    if (!p) return false;
    const { latitude: lat, longitude: lon } = p.coords;
    return lat > -22.9 && lat < -9.6 && lon > -68.9 && lon < -57.4;
  } catch {
    return false;
  }
}

/** Fotos que esperan Wi-Fi o volver a Bolivia (para avisar al chofer). */
export async function contarFotosEsperandoWifi(): Promise<number> {
  const base = await abrir();
  const fila = await base.getFirstAsync<{ n: number }>('SELECT COUNT(*) AS n FROM fotos_pendientes WHERE solo_wifi = 1');
  return fila?.n ?? 0;
}

export async function contarFotosPendientes(): Promise<number> {
  const base = await abrir();
  const fila = await base.getFirstAsync<{ n: number }>('SELECT COUNT(*) AS n FROM fotos_pendientes');
  return fila?.n ?? 0;
}

async function quitar(ruta: string, archivo: string) {
  const base = await abrir();
  await base.runAsync('DELETE FROM fotos_pendientes WHERE ruta = ?', ruta);
  borrarFotoLocal(archivo);
}

/** Errores que no se arreglan reintentando (la foto ya no corresponde a ninguna entrega ni demora). */
function esDefinitivo(mensaje: string) {
  return /no es de esta (entrega|demora)|no tiene prueba de entrega|Sin acceso/i.test(mensaje);
}

let subiendo: Promise<number> | null = null;

/**
 * Sube las fotos pendientes, una por una. Se detiene al primer problema de señal.
 * Las fotos tomadas fuera de Bolivia esperan Wi-Fi o la vuelta a Bolivia, salvo que el
 * chofer pida enviarlas igual (forzar). Devuelve cuántas quedan.
 */
export function subirFotosPendientes(forzar = false): Promise<number> {
  if (!subiendo) {
    subiendo = subir(forzar).finally(() => { subiendo = null; });
  }
  return subiendo;
}

async function subir(forzar: boolean): Promise<number> {
  const base = await abrir();
  const filas = await base.getAllAsync<{ ruta: string; asignacion: string; archivo: string; intentos: number; solo_wifi: number }>(
    'SELECT ruta, asignacion, archivo, intentos, solo_wifi FROM fotos_pendientes ORDER BY creado',
  );
  // Se averigua una sola vez, y solo si hay fotos que esperan Wi-Fi.
  let sinRoaming: boolean | null = forzar ? true : null;
  for (const f of filas) {
    if (f.solo_wifi === 1) {
      if (sinRoaming === null) sinRoaming = (await conWifi()) || (await enBolivia());
      if (!sinRoaming) continue;
    }
    const local = new File(f.archivo);
    if (!local.exists) {
      // La foto ya no está en el teléfono: no hay nada que subir.
      await quitar(f.ruta, f.archivo);
      continue;
    }
    await base.runAsync('UPDATE fotos_pendientes SET intentos = intentos + 1 WHERE ruta = ?', f.ruta);
    try {
      const datos = await local.arrayBuffer();
      const { error: errorSubida } = await supabase.storage
        .from('documentos')
        .upload(f.ruta, datos, { contentType: 'image/jpeg', upsert: false });
      // Si ya estaba subida (un intento anterior se cortó después de subir), se sigue.
      if (errorSubida && !/exists|duplicate/i.test(errorSubida.message)) throw errorSubida;
      const confirmar = f.ruta.includes('/demora-') ? 'foto_demora_subida' : 'foto_entrega_subida';
      const { error } = await supabase.rpc(confirmar, { p_asignacion: f.asignacion, p_ruta: f.ruta });
      if (error) {
        if (esDefinitivo(error.message)) {
          await quitar(f.ruta, f.archivo);
          continue;
        }
        throw error;
      }
      await quitar(f.ruta, f.archivo);
    } catch {
      break; // sin señal (u otro problema pasajero): se reintenta la próxima vez
    }
  }
  return contarFotosPendientes();
}
