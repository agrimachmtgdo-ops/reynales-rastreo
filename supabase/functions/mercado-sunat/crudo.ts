// Archivos crudos de la SUNAT (C0 parte A): guardar cada ZIP semanal tal como lo publica Aduanet
// y leerlo desde la memoria (al bajarlo de Aduanet o al reprocesar un crudo guardado).
// Sin dependencias: se usa en la función de Supabase (Deno) y en las pruebas (Node).
// Las decisiones (qué guardar, cuándo parar, quién puede reprocesar) son funciones puras para poder probarlas.
import { entradaZip, inicioDatos, LectorDbf, partida, texto, type EntradaZip, type Semana } from './lector.ts';

export const FUENTE_SUNAT = 'SUNAT_PE';
export const BUCKET_CRUDO = 'mercado-crudo';

export type Archivo = { semana: string; archivo: string; tipo: 'ma' | 'mb' };
export type Guardado = { archivo: string; sha256: string };
/** Fallos al guardar el crudo, por archivo (en minúsculas) → cuántas veces falló. */
export type Fallos = Record<string, number>;
export type Quien = 'tarea' | 'servicio' | 'administrador';

// ---------------------------------------------------------------------------
// Tiempo: pg_net corta la llamada a los 150 s (timeout_milliseconds de las tareas).
// Un archivo nuevo se empieza solo si queda tiempo para terminarlo entero (en producción, ma tarda
// 28 s de media y 47 s como máximo; mb, 13 s y 23 s; a eso se suman la validación y la subida).
// ---------------------------------------------------------------------------
export const LIMITE_MS = 150_000;
export const MARGEN_ARCHIVO_MS = 50_000;
export const CIERRE_MS = 10_000; // anotar resultados y responder
export const MAX_FALLOS_DEFECTO = 3;

/** ¿Queda tiempo para un archivo completo? (con los valores por defecto: empezar a los 90 s como mucho) */
export function quedaTiempo(transcurridoMs: number, margenMs = MARGEN_ARCHIVO_MS, limiteMs = LIMITE_MS, cierreMs = CIERRE_MS): boolean {
  return transcurridoMs + margenMs + cierreMs <= limiteMs;
}

/** Tiempo máximo para una bajada: lo que falta hasta el límite, menos el cierre (entre 1 s y 120 s). */
export function msParaBajar(transcurridoMs: number, limiteMs = LIMITE_MS, cierreMs = CIERRE_MS): number {
  return Math.min(120_000, Math.max(1_000, limiteMs - cierreMs - transcurridoMs));
}

/** «23291126» → «2026» (el año está en las dos últimas cifras). */
export function anioSemana(semana: string): string {
  if (!/^\d{8}$/.test(semana)) throw new Error(`Semana inválida: ${semana}.`);
  return `20${semana.slice(6, 8)}`;
}

/**
 * Ruta en el almacenamiento: SUNAT_PE/<año>/<semana>/<archivo>.
 * Con conHash (la SUNAT volvió a publicar el archivo con otro contenido, o en la ruta normal ya hay un objeto),
 * va en una carpeta con el SHA-256 completo: SUNAT_PE/<año>/<semana>/<sha256>/<archivo>. Así nunca se pisa nada.
 */
export function rutaCrudo(semana: string, archivo: string, sha256: string, conHash: boolean): string {
  if (!/^[A-Za-z0-9._-]{1,80}$/.test(archivo) || archivo.includes('..')) throw new Error(`Nombre de archivo inválido: ${archivo}.`);
  const base = `${FUENTE_SUNAT}/${anioSemana(semana)}/${semana}`;
  if (!conHash) return `${base}/${archivo}`;
  if (!/^[0-9a-f]{64}$/.test(sha256)) throw new Error('SHA-256 inválido.');
  return `${base}/${sha256}/${archivo}`;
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

/** ¿El almacenamiento respondió que el objeto ya existe? (la subida va con upsert: false) */
export function yaExiste(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const e = error as { message?: unknown; statusCode?: unknown; status?: unknown; error?: unknown };
  if (String(e.statusCode ?? '') === '409' || e.status === 409) return true;
  return /already exists|duplicate/i.test(`${e.message ?? ''} ${e.error ?? ''}`);
}

/** ¿El error dice que falta la tabla o la función de la migración? (la función se publica antes que la migración) */
export function faltaMigracion(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const e = error as { code?: unknown; message?: unknown };
  return ['42P01', '42883', 'PGRST202', 'PGRST205'].includes(String(e.code ?? ''))
    || /does not exist|could not find the (table|function)/i.test(String(e.message ?? ''));
}

// ---------------------------------------------------------------------------
// Fallos al guardar el crudo: tras «max» fallos de un archivo ya no se reintenta solo
// (queda la alarma «Crudo de la SUNAT que no se pudo guardar»).
// ---------------------------------------------------------------------------
export function intentable(archivo: string, fallos: Fallos, max: number): boolean {
  return (fallos[archivo.toLowerCase()] ?? 0) < max;
}

/** Anota un fallo en la copia local: con el conteo que devolvió la base, o sumando uno si no lo devolvió. */
export function anotarFallo(fallos: Fallos, archivo: string, conteoBase?: number | null): number {
  const k = archivo.toLowerCase();
  const n = typeof conteoBase === 'number' && Number.isFinite(conteoBase) ? conteoBase : (fallos[k] ?? 0) + 1;
  fallos[k] = n;
  return n;
}

/** Archivos visibles sin crudo que todavía se pueden intentar. */
export function pendientesCrudo(archivos: Archivo[], guardados: Guardado[], fallos: Fallos, max: number): Archivo[] {
  return sinCrudo(archivos, guardados).filter((a) => intentable(a.archivo, fallos, max));
}

/**
 * ¿Se borra la tarea temporal del primer barrido (mercado-sunat-crudos)?
 * Sí cuando no quedan archivos que se puedan intentar, o cuando pasó su plazo (48 h desde que se creó).
 * pendientes = null: no se sabe (falta la migración o no se pudo leer Aduanet); entonces decide solo el plazo.
 */
export function borrarTareaBarrido(p: { pendientes: number | null; hasta: string | null | undefined; ahora: Date }): boolean {
  if (p.pendientes === 0) return true;
  if (!p.hasta) return false;
  const h = Date.parse(p.hasta);
  return Number.isFinite(h) && p.ahora.getTime() >= h;
}

/** Reprocesar: solo un administrador con sesión o la clave de servicio, nunca la tarea programada. */
export function pedidoReprocesar(quien: Quien, valor: unknown): { id: number } | { estado: 400 | 403; error: string } {
  if (quien === 'tarea') return { estado: 403, error: 'Reprocesar lo pide un administrador o la clave de servicio.' };
  const id = typeof valor === 'number' || (typeof valor === 'string' && /^\d+$/.test(valor.trim())) ? Number(valor) : NaN;
  if (!Number.isSafeInteger(id) || id <= 0) return { estado: 400, error: 'Indique el número del crudo a reprocesar.' };
  return { id };
}

// ---------------------------------------------------------------------------
// Validar el ZIP antes de subirlo: que sea el archivo que publica la SUNAT (un ZIP con un DBF «ma…» o «mb…»),
// completo, y que el DBF de adentro dé el tamaño y el CRC-32 que dice el índice del ZIP.
// ---------------------------------------------------------------------------
const TABLA_CRC = (() => {
  const t = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    t[n] = c >>> 0;
  }
  return t;
})();

/** CRC-32 (el del ZIP). Se suma por trozos: crc32(trozo, crcAnterior). */
export function crc32(b: Uint8Array, previo = 0): number {
  let c = ~previo >>> 0;
  for (let i = 0; i < b.length; i++) c = TABLA_CRC[(c ^ b[i]) & 0xff] ^ (c >>> 8);
  return ~c >>> 0;
}

/** Revisa la estructura del ZIP sin descomprimir. Devuelve la entrada y dónde empiezan sus datos. */
export function estructuraZip(zip: Uint8Array, a: Archivo): { ent: EntradaZip; ini: number } {
  const malo = (m: string) => new Error(`${a.archivo} no es el ZIP esperado: ${m}.`);
  if (zip.length < 30 + 46 + 22) throw malo('es demasiado chico');
  const dv = new DataView(zip.buffer, zip.byteOffset, zip.byteLength);
  if (dv.getUint32(0, true) !== 0x04034b50) throw malo('no empieza con la firma PK');
  let ent: EntradaZip;
  let ini: number;
  try {
    ent = entradaZip(zip.subarray(Math.max(0, zip.length - 65536)), zip.length);
    const nombre = ent.nombre.split('/').pop()!.toLowerCase();
    if (!nombre.startsWith(a.tipo) || !nombre.endsWith('.dbf')) throw new Error(`trae «${ent.nombre}» en vez del DBF ${a.tipo}`);
    if (ent.metodo !== 8 && ent.metodo !== 0) throw new Error(`compresión no soportada (${ent.metodo})`);
    if (ent.tamano <= 0) throw new Error('el DBF está vacío');
    if (ent.metodo === 0 && ent.comprimido !== ent.tamano) throw new Error('tamaños inconsistentes');
    if (ent.local + 30 > ent.indice) throw new Error('el encabezado local está fuera del archivo');
    ini = inicioDatos(zip.subarray(ent.local, ent.local + 30), ent.local);
    if (ini + ent.comprimido > ent.indice) throw new Error('los datos pasan el final del archivo (está cortado)');
  } catch (e) {
    throw malo((e instanceof Error ? e.message : String(e)).replace(/\.$/, ''));
  }
  return { ent, ini };
}

/** Valida el ZIP entero: estructura y, si conCrc, el tamaño y el CRC-32 del DBF descomprimido (~1–3 s por archivo). */
export async function validarZip(zip: Uint8Array, a: Archivo, conCrc = true): Promise<EntradaZip> {
  const { ent, ini } = estructuraZip(zip, a);
  if (!conCrc) return ent;
  const base = new Blob([zip.subarray(ini, ini + ent.comprimido) as Uint8Array<ArrayBuffer>]).stream();
  const flujo = ent.metodo === 8 ? base.pipeThrough(new DecompressionStream('deflate-raw')) : base;
  const lector = flujo.getReader();
  let crc = 0;
  let n = 0;
  try {
    for (;;) {
      const { value, done } = await lector.read();
      if (done) break;
      if (!value) continue;
      crc = crc32(value, crc);
      n += value.length;
      if (n > ent.tamano) break;
    }
  } catch (e) {
    throw new Error(`${a.archivo} no es el ZIP esperado: no se puede descomprimir (${e instanceof Error ? e.message : String(e)}).`);
  } finally {
    lector.cancel().catch(() => {});
  }
  if (n !== ent.tamano) throw new Error(`${a.archivo} no es el ZIP esperado: el DBF mide ${n} bytes y el índice dice ${ent.tamano}.`);
  if (crc !== ent.crc) throw new Error(`${a.archivo} no es el ZIP esperado: el CRC-32 no coincide.`);
  return ent;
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
