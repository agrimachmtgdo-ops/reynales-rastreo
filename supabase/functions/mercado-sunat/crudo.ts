// Archivos crudos de la SUNAT (C0 parte A): guardar cada ZIP semanal tal como lo publica Aduanet
// y leerlo desde la memoria (al bajarlo de Aduanet o al reprocesar un crudo guardado).
// Sin dependencias: se usa en la función de Supabase (Deno) y en las pruebas (Node).
import { entradaZip, inicioDatos, LectorDbf, partida, texto, type Semana } from './lector.ts';

export const FUENTE_SUNAT = 'SUNAT_PE';
export const BUCKET_CRUDO = 'mercado-crudo';

export type Archivo = { semana: string; archivo: string; tipo: 'ma' | 'mb' };
export type Guardado = { archivo: string; sha256: string };

/** «23291126» → «2026» (el año está en las dos últimas cifras). */
export function anioSemana(semana: string): string {
  if (!/^\d{8}$/.test(semana)) throw new Error(`Semana inválida: ${semana}.`);
  return `20${semana.slice(6, 8)}`;
}

/**
 * Ruta en el almacenamiento: SUNAT_PE/<año>/<semana>/<archivo>.
 * Si ese archivo ya está guardado con otro contenido (la SUNAT lo volvió a publicar), la versión nueva
 * va en una carpeta con las 12 primeras letras de su hash, para no pisar la anterior.
 */
export function rutaCrudo(semana: string, archivo: string, sha256: string, otraVersion: boolean): string {
  if (!/^[A-Za-z0-9._-]{1,80}$/.test(archivo) || archivo.includes('..')) throw new Error(`Nombre de archivo inválido: ${archivo}.`);
  const base = `${FUENTE_SUNAT}/${anioSemana(semana)}/${semana}`;
  return otraVersion ? `${base}/${sha256.slice(0, 12)}/${archivo}` : `${base}/${archivo}`;
}

/** SHA-256 en hexadecimal (crypto.subtle existe en Deno y en Node). */
export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes as Uint8Array<ArrayBuffer>));
  let s = '';
  for (const b of d) s += b.toString(16).padStart(2, '0');
  return s;
}

/** Los archivos (ma y mb) de las semanas visibles, de la más antigua a la más reciente. */
export function archivosDe(semanas: Semana[]): Archivo[] {
  return semanas.flatMap((s) => [
    { semana: s.semana, archivo: s.ma, tipo: 'ma' as const },
    { semana: s.semana, archivo: s.mb, tipo: 'mb' as const },
  ]);
}

/** Barrido: archivos visibles que todavía no tienen ningún crudo guardado (aunque ya se hayan leído bien). */
export function sinCrudo(archivos: Archivo[], guardados: Guardado[]): Archivo[] {
  const ya = new Set(guardados.map((g) => g.archivo.toLowerCase()));
  return archivos.filter((a) => !ya.has(a.archivo.toLowerCase()));
}

/** ¿Hace falta subirlo? Devuelve la ruta nueva, o null si ese mismo contenido (hash) ya está guardado. */
export function rutaSiFalta(a: Archivo, sha256: string, guardados: Guardado[]): string | null {
  if (guardados.some((g) => g.sha256 === sha256)) return null;
  const otraVersion = guardados.some((g) => g.archivo.toLowerCase() === a.archivo.toLowerCase());
  return rutaCrudo(a.semana, a.archivo, sha256, otraVersion);
}

/**
 * Lee el DBF dentro de un ZIP completo que está en memoria y entrega las filas que pasan el filtro.
 * `guardar` recibe lotes de filas ya filtradas (crudas, como objetos campo → texto).
 */
export async function leerZip(
  zip: Uint8Array,
  filtro: { subpartidas: Set<string>; aduanas: Set<string> },
  alLote: (filas: Record<string, string>[]) => Promise<void>,
  lote = 300,
): Promise<{ lineas: number }> {
  const ent = entradaZip(zip.subarray(Math.max(0, zip.length - 65536)), zip.length);
  if (ent.metodo !== 8 && ent.metodo !== 0) throw new Error(`Compresión no soportada (${ent.metodo}).`);
  const ini = inicioDatos(zip.subarray(ent.local, ent.local + 30), ent.local);
  if (ini + ent.comprimido > zip.length) throw new Error('El ZIP está cortado: falta parte del archivo.');
  const datos = zip.subarray(ini, ini + ent.comprimido);
  const base = new Blob([datos as Uint8Array<ArrayBuffer>]).stream();
  const flujo = ent.metodo === 8 ? base.pipeThrough(new DecompressionStream('deflate-raw')) : base;
  const lector = flujo.getReader();

  const todasAduanas = filtro.aduanas.has('*');
  let filas: Record<string, string>[] = [];
  const pend: Promise<void>[] = [];
  let errorGuardar: unknown = null;
  let cAduana: ReturnType<LectorDbf['campo']> | null = null;
  let cPartida: ReturnType<LectorDbf['campo']> | null = null;
  const dbf: LectorDbf = new LectorDbf((b, p) => {
    if (!cAduana) { cAduana = dbf.campo('CODI_ADUAN'); cPartida = dbf.campo('PART_NANDI'); }
    if (!todasAduanas && !filtro.aduanas.has(texto(b, p, cAduana))) return;
    if (!filtro.subpartidas.has(partida(texto(b, p, cPartida!)))) return;
    filas.push(dbf.fila(b, p));
    if (filas.length >= lote) { pend.push(alLote(filas).catch((e) => { errorGuardar = e; })); filas = []; }
  });
  try {
    while (!dbf.terminado) {
      const { value, done } = await lector.read();
      if (done || !value) break;
      dbf.agregar(value);
    }
  } finally {
    lector.cancel().catch(() => {});
  }
  if (dbf.leidos < dbf.registros) throw new Error(`Lectura incompleta: ${dbf.leidos} de ${dbf.registros} líneas.`);
  if (filas.length) pend.push(alLote(filas).catch((e) => { errorGuardar = e; }));
  await Promise.all(pend);
  if (errorGuardar) throw errorGuardar;
  return { lineas: dbf.leidos };
}
