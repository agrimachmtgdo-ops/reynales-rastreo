// Archivos crudos de la SUNAT (C0 parte A): guardar cada ZIP semanal tal como lo publica Aduanet
// y leerlo desde la memoria (al bajarlo de Aduanet o al reprocesar un crudo guardado).
// Sin dependencias (solo node:crypto, que traen Deno y Node): se usa en la función de Supabase (Deno) y en las pruebas (Node).
// Las decisiones (qué guardar, cuándo parar, quién puede reprocesar) son funciones puras para poder probarlas.
import { createHash } from 'node:crypto';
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

// ---------------------------------------------------------------------------
// Memoria: la función de Supabase tiene ~256 MB. Con el ZIP entero en memoria (~22 MB) cada archivo suma
// el ZIP, una copia pasajera para la subida (fetch copia el cuerpo) y los trozos que se descomprimen
// (~340 MB por archivo que el recolector suelta con atraso). Por eso una llamada maneja un solo ZIP a la vez,
// el barrido guarda a lo más uno por llamada y después del primer ZIP otro solo entra si la memoria bajó.
// ---------------------------------------------------------------------------
/**
 * Trozo con que se pasa el ZIP a la descompresión (4 KB → trozos descomprimidos de ~60 KB).
 * Con trozos grandes la descompresión suelta cientos de MB de basura más rápido de lo que se recoge:
 * medido en Deno 2 con un ZIP de 25 MB (DBF de 337 MB), memoria del proceso: 64 KB → 239 MB; 4 KB → 84 MB.
 */
export const TROZO_ZIP = 4 * 1024;
/** El barrido guarda a lo más un crudo por llamada (la tarea corre cada 10 min; alcanza). */
export const CRUDOS_BARRIDO_POR_LLAMADA = 1;
/** Un ZIP más grande no se baja (los de la SUNAT pesan ~22 MB): se anota el fallo en vez de pasar el límite. */
export const MAX_ZIP_BYTES = 60 * 1024 * 1024;
/**
 * Después del primer ZIP de una llamada, no se empieza otro si la memoria en uso (montón de V8 + arreglos)
 * pasa en más de esto a la que había al empezar la llamada: lo que el recolector todavía no soltó del
 * archivo anterior más el ZIP siguiente con sus copias se acercaría al límite.
 */
export const MARGEN_MEMORIA_BYTES = 64 * 1024 * 1024;
/**
 * Además, después del primer ZIP no se empieza otro si la memoria en uso (montón de V8 + arreglos) pasa de esto
 * en total, aunque haya crecido poco en la llamada: una llamada que empezó con mucha memoria no suma otro ZIP.
 */
export const MAX_MEMORIA_EN_USO_BYTES = 96 * 1024 * 1024;
/** El archivo que toma el barrido cambia cada 10 minutos (lo que tarda la tarea del primer barrido en volver). */
export const TURNO_BARRIDO_MS = 600_000;

/**
 * Barrido de esta llamada: los archivos visibles sin crudo que se pueden intentar, menos los que la lectura
 * de esta misma llamada ya intentó, y a lo más `porLlamada` (uno). Lo demás queda para la siguiente llamada.
 * No toma siempre el más antiguo: si la función muere con un archivo (y su fallo no llega a anotarse), ese
 * archivo no debe trabar el resto. Cada turno de 10 minutos (`ahoraMs`) empieza por otro archivo, elegido
 * por mezcla del número de turno, para que también varíe entre las llamadas del martes (cada 2 horas).
 */
export function turnoBarrido(
  archivos: Archivo[], guardados: Guardado[], fallos: Fallos, max: number, intentados: Set<string>,
  porLlamada = CRUDOS_BARRIDO_POR_LLAMADA, ahoraMs = Date.now(),
): Archivo[] {
  const candidatos = pendientesCrudo(archivos, guardados, fallos, max).filter((a) => !intentados.has(a.archivo));
  const n = Math.min(candidatos.length, Math.max(0, porLlamada));
  if (n === 0) return [];
  const turno = Math.floor((Number.isFinite(ahoraMs) ? ahoraMs : 0) / TURNO_BARRIDO_MS);
  const inicio = mezclar(turno) % candidatos.length;
  return Array.from({ length: n }, (_, i) => candidatos[(inicio + i) % candidatos.length]);
}

/** Mezcla un número entero en 32 bits (sin signo): reparte los turnos entre los archivos, también cada 12 turnos (2 horas). */
function mezclar(x: number): number {
  let h = (Math.trunc(x) ^ Math.trunc(x / 0x1_0000_0000)) >>> 0;
  h = Math.imul(h ^ (h >>> 16), 0x7feb352d) >>> 0;
  h = Math.imul(h ^ (h >>> 15), 0x846ca68b) >>> 0;
  return (h ^ (h >>> 16)) >>> 0;
}

/**
 * ¿Hay memoria para empezar otro archivo? El primer ZIP de la llamada siempre se empieza (como antes).
 * Para los siguientes, la memoria en uso no debe pasar la del comienzo de la llamada más `margen`, ni
 * `tope` en total. Si el entorno no informa la memoria (null), no se arriesga: un solo ZIP por llamada.
 */
export function memoriaAlcanza(
  p: { usado: number | null; alEmpezar: number | null; zipsEnLaLlamada: number },
  margen = MARGEN_MEMORIA_BYTES, tope = MAX_MEMORIA_EN_USO_BYTES,
): boolean {
  if (p.zipsEnLaLlamada <= 0) return true;
  if (p.usado === null || p.alEmpezar === null || !Number.isFinite(p.usado) || !Number.isFinite(p.alEmpezar)) return false;
  return p.usado - p.alEmpezar <= margen && p.usado <= tope;
}

/**
 * ¿Viene comprimido para el transporte? (cabecera content-encoding distinta de «identity»). Entonces fetch
 * entrega el cuerpo ya descomprimido y content-length es el tamaño comprimido: no sirve para reservar el arreglo.
 */
export function transporteComprimido(codificacion: string | null | undefined): boolean {
  if (!codificacion) return false;
  return codificacion.split(',').map((x) => x.trim().toLowerCase()).some((x) => x !== '' && x !== 'identity');
}

/** Tamaño anunciado que vale para el cuerpo que entrega fetch: content-length, o 0 (desconocido) si viene comprimido. */
export function largoAnunciado(largo: string | null | undefined, codificacion: string | null | undefined): number {
  if (transporteComprimido(codificacion)) return 0;
  const n = Number(largo ?? 0);
  return Number.isSafeInteger(n) && n > 0 ? n : 0;
}

/**
 * Junta el cuerpo de una descarga en un solo arreglo, sin pasar `maximo` bytes.
 * Con el tamaño anunciado (content-length) reserva el arreglo una sola vez y lo va llenando
 * (r.arrayBuffer() junta los trozos y después los copia: el doble de memoria por un momento).
 * Si llegan menos bytes de los anunciados devuelve lo que llegó (quien llama compara el largo).
 * Si `codificacion` (content-encoding) dice que vino comprimido, el tamaño anunciado no cuenta: se junta como
 * desconocido, igual con el tope de `maximo`.
 */
export async function juntarCuerpo(
  cuerpo: ReadableStream<Uint8Array>, anunciado: number, maximo = MAX_ZIP_BYTES, codificacion: string | null = null,
): Promise<Uint8Array> {
  if (transporteComprimido(codificacion)) anunciado = 0;
  const grande = (n: number) => new Error(`El archivo pesa ${n} bytes o más; el máximo es ${maximo}: no se baja.`);
  if (anunciado > maximo) {
    await cuerpo.cancel().catch(() => {});
    throw grande(anunciado);
  }
  const lector = cuerpo.getReader();
  try {
    if (anunciado > 0) {
      const t = new Uint8Array(anunciado);
      let n = 0;
      for (;;) {
        const { value, done } = await lector.read();
        if (done) break;
        if (n + value.length > anunciado) throw new Error(`Llegaron más bytes de los anunciados (${anunciado}).`);
        t.set(value, n);
        n += value.length;
      }
      return n === anunciado ? t : t.subarray(0, n);
    }
    const partes: Uint8Array[] = [];
    let n = 0;
    for (;;) {
      const { value, done } = await lector.read();
      if (done) break;
      n += value.length;
      if (n > maximo) throw grande(n);
      partes.push(value);
    }
    const t = new Uint8Array(n);
    let p = 0;
    for (const x of partes) { t.set(x, p); p += x.length; }
    return t;
  } catch (e) {
    lector.cancel().catch(() => {});
    throw e;
  }
}

/**
 * Entrega `datos` en trozos de `tam` bytes, a pedido (vistas sobre el mismo arreglo, sin copiarlo).
 * No usar new Blob([datos]).stream(): en Deno entrega todo de una vez y DecompressionStream descomprime
 * el DBF entero (~340 MB) en un solo trozo, y la función muere con «Memory limit exceeded».
 */
export function enTrozos(datos: Uint8Array, tam = TROZO_ZIP): ReadableStream<Uint8Array<ArrayBuffer>> {
  let p = 0;
  return new ReadableStream<Uint8Array<ArrayBuffer>>({
    pull(c) {
      if (p >= datos.length) { c.close(); return; }
      const fin = Math.min(p + tam, datos.length);
      c.enqueue(datos.subarray(p, fin) as Uint8Array<ArrayBuffer>);
      p = fin;
    },
  }, { highWaterMark: 0 });
}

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

/**
 * SHA-256 en hexadecimal, con node:crypto (existe en Deno y en Node). No con crypto.subtle.digest:
 * en Deno copia el ZIP entero (~22 MB más mientras calcula); createHash lo lee sin copiarlo.
 */
export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const h = createHash('sha256');
  for (let p = 0; p < bytes.length; p += 1 << 20) h.update(bytes.subarray(p, Math.min(bytes.length, p + (1 << 20))));
  return h.digest('hex');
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
  const base = enTrozos(zip.subarray(ini, ini + ent.comprimido));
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
  const base = enTrozos(datos);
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
