// Lógica de «whatsapp-media» sin dependencias de Deno ni de npm, para poder probarla con Node
// (manejador.test.ts). index.ts solo la conecta con Deno.serve y el cliente de Supabase.

// deno-lint-ignore no-explicit-any
export type Dependencias = { env: (clave: string) => string | undefined; crearCliente: (url: string, clave: string, opciones?: any) => any };

const BASE = 'https://waba-v2.360dialog.io';
const LIMITE_BYTES = 50 * 1024 * 1024; // igual al límite del almacenamiento «whatsapp»
const TIEMPO_MAX_MS = 110_000;
const MAX_ERRORES = 5;

export type Pendiente = { id: string; conversacion_id: string; media_id: string; media_mime: string | null; nombre_archivo: string | null; tipo: string };

export async function manejar(req: Request, deps: Dependencias): Promise<Response> {
  const url = deps.env('SUPABASE_URL');
  const claveServicio = deps.env('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !claveServicio) return json({ error: 'Falta la configuración del servidor.' }, 500);
  const supabase = deps.crearCliente(url, claveServicio, { auth: { persistSession: false } });

  const { data: valida } = await supabase.rpc('clave_tarea_valida', { p_clave: req.headers.get('x-clave-tarea') ?? '' });
  if (valida !== true) return json({ error: 'No autorizado.' }, 401);

  const apiKey = deps.env('D360_API_KEY') ?? '';
  if (!apiKey) return json({ error: 'Falta el secreto D360_API_KEY.' }, 503);

  const inicio = Date.now();
  let descargados = 0;
  let noDisponibles = 0;
  let fallidos = 0;
  let detenido: string | undefined;

  const { data, error } = await supabase.rpc('wa_media_pendientes', { p_limite: 30 });
  if (error) return json({ error: error.message }, 500);
  const cola = (data ?? []) as Pendiente[];

  for (let i = 0; i < cola.length; i++) {
    const p = cola[i];
    if (detenido || Date.now() - inicio > TIEMPO_MAX_MS) {
      // No alcanzó el tiempo: vuelve a la cola sin contar como error.
      await supabase.rpc('wa_media_resultado', { p_id: p.id, p_estado: 'fallido', p_error: detenido ?? 'Sin tiempo en esta vuelta.' });
      continue;
    }
    const r = await bajar(p, apiKey);
    if (r.estado === 'detener') {
      detenido = r.error;
      await supabase.rpc('wa_media_resultado', { p_id: p.id, p_estado: 'fallido', p_error: r.error });
      continue;
    }
    if (r.estado === 'no_disponible') {
      noDisponibles++;
      await supabase.rpc('wa_media_resultado', { p_id: p.id, p_estado: 'no_disponible', p_error: r.error });
      continue;
    }
    if (r.estado === 'fallido') {
      fallidos++;
      await supabase.rpc('wa_media_resultado', { p_id: p.id, p_estado: 'fallido', p_error: r.error });
      if (fallidos >= MAX_ERRORES) detenido = 'Demasiados errores seguidos; se reintenta en la próxima vuelta.';
      continue;
    }
    const ruta = `${p.conversacion_id}/${p.id}.${extension(r.mime, p.nombre_archivo)}`;
    const { error: errSubir } = await supabase.storage.from('whatsapp').upload(ruta, r.datos, { contentType: r.mime, upsert: true });
    if (errSubir) {
      fallidos++;
      await supabase.rpc('wa_media_resultado', { p_id: p.id, p_estado: 'fallido', p_error: `Almacenamiento: ${errSubir.message}` });
      continue;
    }
    const { error: errMarcar } = await supabase.rpc('wa_media_resultado', { p_id: p.id, p_estado: 'descargado', p_ruta: ruta, p_bytes: r.datos.byteLength });
    if (errMarcar) fallidos++;
    else descargados++;
  }

  return json({ descargados, no_disponibles: noDisponibles, fallidos, ...(detenido ? { detenido } : {}) });
}

export type Resultado =
  | { estado: 'ok'; datos: Uint8Array; mime: string }
  | { estado: 'no_disponible' | 'fallido' | 'detener'; error: string };

export async function bajar(p: Pendiente, apiKey: string): Promise<Resultado> {
  const cabeceras = { 'D360-API-KEY': apiKey };
  try {
    const info = await fetch(`${BASE}/${encodeURIComponent(p.media_id)}`, { headers: cabeceras });
    if (info.status === 429) return { estado: 'detener', error: '360dialog pidió esperar (429).' };
    if (info.status === 401 || info.status === 403) return { estado: 'detener', error: `Clave de API rechazada (${info.status}).` };
    if (info.status === 404 || info.status === 400) {
      await info.body?.cancel();
      return { estado: 'no_disponible', error: `Meta ya no tiene el archivo (${info.status}).` };
    }
    if (!info.ok) return { estado: 'fallido', error: `Consulta del archivo: ${info.status}` };
    const meta = await info.json() as { url?: string; mime_type?: string; file_size?: number | string };
    if (!meta.url) return { estado: 'fallido', error: 'La respuesta no trae el enlace del archivo.' };
    if (Number(meta.file_size ?? 0) > LIMITE_BYTES) return { estado: 'no_disponible', error: 'Archivo de más de 50 MB.' };

    const enlace = meta.url.replace('https://lookaside.fbsbx.com', BASE);
    if (!enlace.startsWith(BASE + '/')) return { estado: 'fallido', error: 'Enlace del archivo inesperado.' };
    const archivo = await fetch(enlace, { headers: cabeceras });
    if (archivo.status === 429) return { estado: 'detener', error: '360dialog pidió esperar (429).' };
    if (archivo.status === 404) return { estado: 'no_disponible', error: 'Meta ya no tiene el archivo (404).' };
    if (!archivo.ok) return { estado: 'fallido', error: `Descarga: ${archivo.status}` };
    const datos = new Uint8Array(await archivo.arrayBuffer());
    if (datos.byteLength === 0) return { estado: 'fallido', error: 'Archivo vacío.' };
    if (datos.byteLength > LIMITE_BYTES) return { estado: 'no_disponible', error: 'Archivo de más de 50 MB.' };
    const mime = (meta.mime_type || p.media_mime || archivo.headers.get('content-type') || 'application/octet-stream').split(';')[0].trim();
    return { estado: 'ok', datos, mime };
  } catch (e) {
    return { estado: 'fallido', error: `Red: ${e instanceof Error ? e.message : String(e)}`.slice(0, 300) };
  }
}

const EXTENSIONES: Record<string, string> = {
  'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'image/gif': 'gif',
  'audio/ogg': 'ogg', 'audio/mpeg': 'mp3', 'audio/mp4': 'm4a', 'audio/aac': 'aac', 'audio/amr': 'amr',
  'video/mp4': 'mp4', 'video/3gpp': '3gp',
  'application/pdf': 'pdf', 'text/plain': 'txt',
  'application/msword': 'doc', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document': 'docx',
  'application/vnd.ms-excel': 'xls', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': 'xlsx',
  'application/vnd.ms-powerpoint': 'ppt', 'application/vnd.openxmlformats-officedocument.presentationml.presentation': 'pptx',
};

export function extension(mime: string, nombre: string | null): string {
  const porNombre = nombre?.match(/\.([A-Za-z0-9]{1,8})$/)?.[1]?.toLowerCase();
  return EXTENSIONES[mime] ?? porNombre ?? 'bin';
}

function json(cuerpo: unknown, estado = 200): Response {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
