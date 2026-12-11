// Función de Supabase «mercado-sunat» (Precios → Mercado, M1).
//
// Lee los archivos semanales de importaciones de la SUNAT (Aduanet) y guarda solo las
// subpartidas vigiladas de las aduanas elegidas (hoy 1208.10 y 1201.90; aduanas: «*» = todas, desde
// Compradores F1a; antes solo Desaguadero 262),
// con mercado_guardar_importaciones() y mercado_guardar_items()
// (migración 20270405000100_mercado_sunat.sql).
//
//   * Mira qué semanas están publicadas (unas 8) y lee las que aún no tienen lectura correcta,
//     de la más antigua a la más reciente, primero «ma» (declaraciones) y luego «mb» (ítems).
//   * Cada archivo pesa ~22 MB comprimido y ~300 MB descomprimido: se descarga por rangos y
//     se descomprime en flujo, sin juntarlo en memoria.
//   * Para no pasar el tiempo máximo, no empieza un archivo nuevo después de ~100 s;
//     lo que falte queda para la siguiente llamada.
//   * Cuando no queda nada pendiente, borra la tarea temporal de carga inicial.
//
// La llama pg_cron (martes 08:00, 12:00 y 18:00 de La Paz) con la cabecera x-clave-tarea,
// o un administrador con su sesión, o la clave de servicio (prueba desde el panel de Supabase).
// Salida (JSON): { ok, leidos: [{archivo, lineas, guardadas, ms}], pendientes, errores }
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import {
  BASE_ADUANET, PAGINA_BASES, entradaZip, filaImportacion, filaItem, inicioDatos, LectorDbf, partida, semanasPublicadas, texto,
} from './lector.ts';

const UA = { 'User-Agent': 'Mozilla/5.0 (compatible; reynales-mercado/1.0)' };
const PRESUPUESTO_MS = 100_000;
const LOTE = 300;

// deno-lint-ignore no-explicit-any
type Cliente = any;

Deno.serve(async (req) => {
  const t0 = Date.now();
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });
  if (!(await autorizado(req, supabase, url, clave))) return json({ ok: false, error: 'No autorizado.' }, 401);

  const { data: par, error: ePar } = await supabase.rpc('mercado_parametros');
  if (ePar) return json({ ok: false, error: `No se pudieron leer los parámetros: ${ePar.message}` }, 500);
  const subpartidas = new Set<string>(par.subpartidas);
  const aduanas = new Set<string>(par.aduanas);
  const leidos = new Set<string>(par.leidos);

  let html: string;
  try {
    const r = await fetch(PAGINA_BASES, { headers: UA, signal: AbortSignal.timeout(30000) });
    if (!r.ok) throw new Error(`Aduanet respondió ${r.status}.`);
    html = new TextDecoder('latin1').decode(new Uint8Array(await r.arrayBuffer()));
  } catch (e) {
    await anotar(supabase, null, null, null, false, 0, 0, null, `No se pudo abrir la página de bases de Aduanet: ${mensaje(e)}`);
    return json({ ok: false, error: mensaje(e) }, 502);
  }
  const semanas = semanasPublicadas(html);
  if (!semanas.length) {
    await anotar(supabase, null, null, null, false, 0, 0, null, 'La página de bases de Aduanet no muestra archivos semanales.');
    return json({ ok: false, error: 'Sin archivos publicados.' }, 502);
  }

  const pendientes = semanas.flatMap((s) => [
    { semana: s.semana, archivo: s.ma, tipo: 'ma' as const },
    { semana: s.semana, archivo: s.mb, tipo: 'mb' as const },
  ]).filter((a) => !leidos.has(a.archivo));

  const hechos = [];
  const errores = [];
  for (const a of pendientes) {
    if (Date.now() - t0 > PRESUPUESTO_MS) break;
    const t1 = Date.now();
    try {
      const r = await leerArchivo(supabase, a.archivo, a.tipo, subpartidas, aduanas);
      await anotar(supabase, a.semana, a.archivo, a.tipo, true, r.lineas, r.guardadas, Date.now() - t1, null);
      hechos.push({ archivo: a.archivo, lineas: r.lineas, guardadas: r.guardadas, ms: Date.now() - t1 });
    } catch (e) {
      await anotar(supabase, a.semana, a.archivo, a.tipo, false, 0, 0, Date.now() - t1, mensaje(e));
      errores.push({ archivo: a.archivo, error: mensaje(e) });
    }
  }
  const quedan = pendientes.length - hechos.length;
  if (quedan === 0 || (await demasiadosFallos(supabase))) await supabase.rpc('mercado_terminar_carga_inicial');
  return json({ ok: errores.length === 0, semanas: semanas.length, leidos: hechos, pendientes: quedan, errores, ms: Date.now() - t0 });
});

async function leerArchivo(supabase: Cliente, archivo: string, tipo: 'ma' | 'mb', subpartidas: Set<string>, aduanas: Set<string>) {
  const url = BASE_ADUANET + archivo;
  const head = await fetch(url, { method: 'HEAD', headers: UA, signal: AbortSignal.timeout(20000) });
  if (!head.ok) throw new Error(`El archivo no está disponible (${head.status}).`);
  const largo = Number(head.headers.get('content-length') ?? 0);
  if (!largo) throw new Error('Aduanet no informó el tamaño del archivo.');

  const cola = await rango(url, Math.max(0, largo - 4096), largo);
  const ent = entradaZip(cola, largo);
  const ini = inicioDatos(await rango(url, ent.local, ent.local + 30), ent.local);
  const resp = await fetch(url, { headers: { ...UA, Range: `bytes=${ini}-${ini + ent.comprimido - 1}` }, signal: AbortSignal.timeout(120000) });
  if (resp.status !== 206 && resp.status !== 200) throw new Error(`Descarga fallida (${resp.status}).`);
  if (resp.status === 200) throw new Error('Aduanet ya no acepta descargas por partes.');
  if (ent.metodo !== 8 && ent.metodo !== 0) throw new Error(`Compresión no soportada (${ent.metodo}).`);
  const flujo = ent.metodo === 8 ? resp.body!.pipeThrough(new DecompressionStream('deflate-raw')) : resp.body!;
  const lector = flujo.getReader();

  let lote: Record<string, unknown>[] = [];
  let guardadas = 0;
  const pend: Promise<void>[] = [];
  let errorGuardar: unknown = null;
  const guardar = async (filas: Record<string, unknown>[]) => {
    const fn = tipo === 'ma' ? 'mercado_guardar_importaciones' : 'mercado_guardar_items';
    const { data, error } = await supabase.rpc(fn, { p_archivo: archivo, p_filas: filas });
    if (error) throw new Error(`No se pudo guardar: ${error.message}`);
    guardadas += Number(data) || 0;
  };

  const todasAduanas = aduanas.has('*');
  let cAduana: ReturnType<LectorDbf['campo']> | null = null;
  let cPartida: ReturnType<LectorDbf['campo']> | null = null;
  const dbf: LectorDbf = new LectorDbf((b, p) => {
    if (!cAduana) { cAduana = dbf.campo('CODI_ADUAN'); cPartida = dbf.campo('PART_NANDI'); }
    if (!todasAduanas && !aduanas.has(texto(b, p, cAduana))) return;
    if (!subpartidas.has(partida(texto(b, p, cPartida!)))) return;
    const f = dbf.fila(b, p);
    lote.push(tipo === 'ma' ? filaImportacion(f) : filaItem(f));
    if (lote.length >= LOTE) { pend.push(guardar(lote).catch((e) => { errorGuardar = e; })); lote = []; }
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
  if (lote.length) pend.push(guardar(lote).catch((e) => { errorGuardar = e; }));
  await Promise.all(pend);
  if (errorGuardar) throw errorGuardar;
  return { lineas: dbf.leidos, guardadas };
}

async function rango(url: string, a: number, b: number) {
  const r = await fetch(url, { headers: { ...UA, Range: `bytes=${a}-${b - 1}` }, signal: AbortSignal.timeout(30000) });
  if (r.status !== 206) throw new Error(`Aduanet no entregó la parte pedida (${r.status}).`);
  return new Uint8Array(await r.arrayBuffer());
}

async function anotar(supabase: Cliente, semana: string | null, archivo: string | null, tipo: string | null, ok: boolean,
  leidas: number, guardadas: number, ms: number | null, msg: string | null) {
  await supabase.rpc('mercado_registrar_lectura', {
    p_semana: semana, p_archivo: archivo, p_tipo: tipo, p_ok: ok, p_leidas: leidas, p_guardadas: guardadas, p_ms: ms, p_mensaje: msg,
  });
}

/** Si la carga inicial falla una y otra vez (6 en 2 horas), se detiene para no insistir cada 10 minutos. */
async function demasiadosFallos(supabase: Cliente) {
  const { count } = await supabase.from('mercado_lecturas').select('id', { count: 'exact', head: true })
    .eq('ok', false).gte('leido_en', new Date(Date.now() - 2 * 3600_000).toISOString());
  return (count ?? 0) >= 6;
}

// La tarea programada (clave de Vault), la clave de servicio o un administrador con sesión.
async function autorizado(req: Request, supabase: Cliente, url: string, claveServicio: string): Promise<boolean> {
  const claveTarea = req.headers.get('x-clave-tarea');
  if (claveTarea) {
    const { data } = await supabase.rpc('clave_tarea_valida', { p_clave: claveTarea });
    return data === true;
  }
  const sesion = req.headers.get('Authorization');
  if (!sesion) return false;
  if (sesion === `Bearer ${claveServicio}`) return true;
  const publica = Deno.env.get('SUPABASE_ANON_KEY');
  if (!publica) return false;
  const usuario = createClient(url, publica, { auth: { persistSession: false }, global: { headers: { Authorization: sesion } } });
  const { data } = await usuario.rpc('es_administrador');
  return data === true;
}

function mensaje(e: unknown) {
  return e instanceof Error ? e.message : String(e);
}

function json(cuerpo: unknown, estado = 200) {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
