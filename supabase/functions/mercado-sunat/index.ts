// Función de Supabase «mercado-sunat» (Precios → Mercado, M1; crudos desde C0).
//
// Lee los archivos semanales de importaciones de la SUNAT (Aduanet) y guarda solo las
// subpartidas vigiladas de las aduanas elegidas (aduanas: «*» = todas, desde Compradores F1a;
// antes solo Desaguadero 262), con mercado_guardar_importaciones() y mercado_guardar_items()
// (migración 20270405000100_mercado_sunat.sql).
//
//   * Mira qué semanas están publicadas (unas 8) y lee las que aún no tienen lectura correcta,
//     de la más antigua a la más reciente, primero «ma» (declaraciones) y luego «mb» (ítems).
//   * C0: antes de leer un archivo lo guarda tal como lo publica Aduanet (ZIP de ~22 MB) en el
//     almacenamiento privado «mercado-crudo», con su tamaño y su SHA-256 en mercado_crudos
//     (migración 20270826000300_mercado_crudos.sql). Si el mismo hash ya está, no lo vuelve a subir.
//     Si el guardado falla, la lectura sigue igual (y el barrido lo reintenta).
//   * Barrido: después de leer, guarda el crudo de toda semana visible que todavía no lo tenga,
//     aunque ya tenga lectura correcta.
//   * El ZIP se baja entero a la memoria (~22 MB) y el DBF de adentro (~300 MB) se descomprime
//     en flujo, sin juntarlo en memoria.
//   * Para no pasar el tiempo máximo, no empieza un archivo nuevo después de ~100 s;
//     lo que falte queda para la siguiente llamada.
//   * Cuando no queda nada pendiente, borra las tareas temporales (carga inicial y barrido).
//   * Reprocesar: cuerpo {"reprocesar": <id de mercado_crudos>} vuelve a leer un crudo guardado.
//     Solo un administrador con su sesión o la clave de servicio (no la tarea programada).
//
// La llama pg_cron (martes 08:00, 12:00 y 18:00 de La Paz) con la cabecera x-clave-tarea,
// o un administrador con su sesión, o la clave de servicio (prueba desde el panel de Supabase).
// Salida (JSON): { ok, leidos: [{archivo, lineas, guardadas, ms}], crudos: [{archivo, bytes, nuevo}],
//                  pendientes, crudos_pendientes, errores }
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { BASE_ADUANET, PAGINA_BASES, filaImportacion, filaItem, semanasPublicadas } from './lector.ts';
import { archivosDe, BUCKET_CRUDO, FUENTE_SUNAT, leerZip, rutaSiFalta, sha256Hex, sinCrudo, type Archivo } from './crudo.ts';

const UA = { 'User-Agent': 'Mozilla/5.0 (compatible; reynales-mercado/1.0)' };
const PRESUPUESTO_MS = 100_000;
const LOTE = 300;

// deno-lint-ignore no-explicit-any
type Cliente = any;
type Quien = 'tarea' | 'servicio' | 'administrador';
type Guardado = { id: number; archivo: string; sha256: string };

Deno.serve(async (req) => {
  const t0 = Date.now();
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });
  const quien = await autorizado(req, supabase, url, clave);
  if (!quien) return json({ ok: false, error: 'No autorizado.' }, 401);
  const cuerpo = await req.json().catch(() => ({})) as Record<string, unknown>;

  const { data: par, error: ePar } = await supabase.rpc('mercado_parametros');
  if (ePar) return json({ ok: false, error: `No se pudieron leer los parámetros: ${ePar.message}` }, 500);
  const subpartidas = new Set<string>(par.subpartidas);
  const aduanas = new Set<string>(par.aduanas);
  const leidos = new Set<string>(par.leidos);

  if (cuerpo.reprocesar !== undefined) {
    if (quien === 'tarea') return json({ ok: false, error: 'Reprocesar lo pide un administrador o la clave de servicio.' }, 403);
    const id = Number(cuerpo.reprocesar);
    if (!Number.isSafeInteger(id) || id <= 0) return json({ ok: false, error: 'Indique el número del crudo a reprocesar.' }, 400);
    return await reprocesar(supabase, id, subpartidas, aduanas);
  }

  // Crudos ya guardados (si la migración de C0 aún no está aplicada, se sigue leyendo como antes).
  const { data: gData, error: eGuardados } = await supabase.from('mercado_crudos').select('id, archivo, sha256').eq('fuente', FUENTE_SUNAT);
  const guardados: Guardado[] | null = eGuardados ? null : (gData ?? []) as Guardado[];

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

  const visibles = archivosDe(semanas);
  const pendientes = visibles.filter((a) => !leidos.has(a.archivo));

  const hechos = [];
  const crudos: { archivo: string; bytes: number; nuevo: boolean }[] = [];
  const errores: { archivo: string; error: string }[] = [];
  if (eGuardados) errores.push({ archivo: '(crudos)', error: `No se pueden guardar los crudos: ${eGuardados.message}` });

  const intentados = new Set<string>();
  for (const a of pendientes) {
    if (Date.now() - t0 > PRESUPUESTO_MS) break;
    intentados.add(a.archivo);
    const t1 = Date.now();
    let crudoId: number | null = null;
    try {
      const zip = await bajar(BASE_ADUANET + a.archivo);
      if (guardados) {
        try {
          const g = await guardarCrudo(supabase, a, zip, guardados);
          crudoId = g.id;
          crudos.push({ archivo: a.archivo, bytes: zip.length, nuevo: g.nuevo });
        } catch (e) {
          errores.push({ archivo: a.archivo, error: `No se guardó el crudo: ${mensaje(e)}` });
        }
      }
      const r = await procesar(supabase, a.archivo, a.tipo, zip, subpartidas, aduanas);
      await anotar(supabase, a.semana, a.archivo, a.tipo, true, r.lineas, r.guardadas, Date.now() - t1, null);
      if (crudoId) await supabase.rpc('mercado_crudo_procesado', { p_id: crudoId, p_ok: true, p_mensaje: null });
      hechos.push({ archivo: a.archivo, lineas: r.lineas, guardadas: r.guardadas, ms: Date.now() - t1 });
    } catch (e) {
      await anotar(supabase, a.semana, a.archivo, a.tipo, false, 0, 0, Date.now() - t1, mensaje(e));
      if (crudoId) await supabase.rpc('mercado_crudo_procesado', { p_id: crudoId, p_ok: false, p_mensaje: mensaje(e) });
      errores.push({ archivo: a.archivo, error: mensaje(e) });
    }
  }

  // Barrido: semanas visibles sin crudo guardado (aunque ya estén leídas).
  let crudosPendientes: number | null = null;
  if (guardados) {
    // (No se reintenta en esta misma corrida un archivo que ya se intentó arriba.)
    const faltan = sinCrudo(visibles, guardados).filter((a) => !intentados.has(a.archivo));
    for (const a of faltan) {
      if (Date.now() - t0 > PRESUPUESTO_MS) break;
      try {
        const zip = await bajar(BASE_ADUANET + a.archivo);
        const g = await guardarCrudo(supabase, a, zip, guardados);
        crudos.push({ archivo: a.archivo, bytes: zip.length, nuevo: g.nuevo });
      } catch (e) {
        errores.push({ archivo: a.archivo, error: `No se guardó el crudo: ${mensaje(e)}` });
      }
    }
    crudosPendientes = sinCrudo(visibles, guardados).length;
  }

  const quedan = pendientes.length - hechos.length;
  const fallos = await demasiadosFallos(supabase);
  if (quedan === 0 || fallos) await supabase.rpc('mercado_terminar_carga_inicial');
  if (crudosPendientes === 0 || (crudosPendientes !== null && fallos)) await supabase.rpc('mercado_crudo_terminar_barrido');
  return json({ ok: errores.length === 0, semanas: semanas.length, leidos: hechos, crudos, pendientes: quedan,
    crudos_pendientes: crudosPendientes, errores, ms: Date.now() - t0 });
});

/** Baja el ZIP entero (~22 MB) de Aduanet a la memoria. */
async function bajar(url: string): Promise<Uint8Array> {
  const r = await fetch(url, { headers: UA, signal: AbortSignal.timeout(120000) });
  if (!r.ok) throw new Error(`El archivo no está disponible (${r.status}).`);
  const largo = Number(r.headers.get('content-length') ?? 0);
  const bytes = new Uint8Array(await r.arrayBuffer());
  if (!bytes.length) throw new Error('Aduanet entregó un archivo vacío.');
  if (largo && bytes.length !== largo) throw new Error(`Descarga incompleta: ${bytes.length} de ${largo} bytes.`);
  return bytes;
}

/** Sube el crudo (si ese contenido no estaba) y lo anota. Devuelve el id de mercado_crudos. */
async function guardarCrudo(supabase: Cliente, a: Archivo, zip: Uint8Array, guardados: Guardado[]) {
  const sha = await sha256Hex(zip);
  const ruta = rutaSiFalta(a, sha, guardados);
  if (!ruta) return { id: guardados.find((g) => g.sha256 === sha)!.id, nuevo: false };
  const { error: eSubir } = await supabase.storage.from(BUCKET_CRUDO)
    .upload(ruta, zip, { contentType: 'application/zip', upsert: true });
  if (eSubir) throw new Error(`El almacenamiento no aceptó el archivo: ${eSubir.message}`);
  const { data: id, error } = await supabase.rpc('mercado_crudo_registrar', {
    p_semana: a.semana, p_archivo: a.archivo, p_tipo: a.tipo, p_bytes: zip.length, p_sha256: sha, p_ruta: ruta,
  });
  if (error) throw new Error(`No se pudo anotar el crudo: ${error.message}`);
  guardados.push({ id: Number(id), archivo: a.archivo, sha256: sha });
  return { id: Number(id), nuevo: true };
}

/** Lee el DBF del ZIP y guarda las filas vigiladas. */
async function procesar(supabase: Cliente, archivo: string, tipo: 'ma' | 'mb', zip: Uint8Array, subpartidas: Set<string>, aduanas: Set<string>) {
  let guardadas = 0;
  const fn = tipo === 'ma' ? 'mercado_guardar_importaciones' : 'mercado_guardar_items';
  const r = await leerZip(zip, { subpartidas, aduanas }, async (filas) => {
    const { data, error } = await supabase.rpc(fn, { p_archivo: archivo, p_filas: filas.map((f) => (tipo === 'ma' ? filaImportacion(f) : filaItem(f))) });
    if (error) throw new Error(`No se pudo guardar: ${error.message}`);
    guardadas += Number(data) || 0;
  }, LOTE);
  return { lineas: r.lineas, guardadas };
}

/** Vuelve a leer un crudo guardado (comprueba que el contenido sea el mismo que se guardó). */
async function reprocesar(supabase: Cliente, id: number, subpartidas: Set<string>, aduanas: Set<string>) {
  const t1 = Date.now();
  const { data: c, error } = await supabase.from('mercado_crudos').select('id, semana, archivo, tipo, sha256, ruta').eq('id', id).maybeSingle();
  if (error) return json({ ok: false, error: `No se pudo buscar el crudo: ${error.message}` }, 500);
  if (!c) return json({ ok: false, error: `No existe el crudo ${id}.` }, 404);
  try {
    const { data: blob, error: eBajar } = await supabase.storage.from(BUCKET_CRUDO).download(c.ruta);
    if (eBajar || !blob) throw new Error(`No se pudo abrir el crudo guardado: ${eBajar?.message ?? 'sin datos'}`);
    const zip = new Uint8Array(await blob.arrayBuffer());
    if ((await sha256Hex(zip)) !== c.sha256) throw new Error('El crudo guardado no coincide con su SHA-256: no se reprocesa.');
    const r = await procesar(supabase, c.archivo, c.tipo, zip, subpartidas, aduanas);
    await anotar(supabase, c.semana, c.archivo, c.tipo, true, r.lineas, r.guardadas, Date.now() - t1, 'Reprocesado desde el crudo guardado.');
    await supabase.rpc('mercado_crudo_procesado', { p_id: id, p_ok: true, p_mensaje: 'Reprocesado.' });
    return json({ ok: true, reprocesado: { id, archivo: c.archivo, lineas: r.lineas, guardadas: r.guardadas, ms: Date.now() - t1 } });
  } catch (e) {
    await anotar(supabase, c.semana, c.archivo, c.tipo, false, 0, 0, Date.now() - t1, `Reproceso: ${mensaje(e)}`);
    await supabase.rpc('mercado_crudo_procesado', { p_id: id, p_ok: false, p_mensaje: mensaje(e) });
    return json({ ok: false, error: mensaje(e) }, 500);
  }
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
async function autorizado(req: Request, supabase: Cliente, url: string, claveServicio: string): Promise<Quien | null> {
  const claveTarea = req.headers.get('x-clave-tarea');
  if (claveTarea) {
    const { data } = await supabase.rpc('clave_tarea_valida', { p_clave: claveTarea });
    return data === true ? 'tarea' : null;
  }
  const sesion = req.headers.get('Authorization');
  if (!sesion) return null;
  if (sesion === `Bearer ${claveServicio}`) return 'servicio';
  const publica = Deno.env.get('SUPABASE_ANON_KEY');
  if (!publica) return null;
  const usuario = createClient(url, publica, { auth: { persistSession: false }, global: { headers: { Authorization: sesion } } });
  const { data } = await usuario.rpc('es_administrador');
  return data === true ? 'administrador' : null;
}

function mensaje(e: unknown) {
  return e instanceof Error ? e.message : String(e);
}

function json(cuerpo: unknown, estado = 200) {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
