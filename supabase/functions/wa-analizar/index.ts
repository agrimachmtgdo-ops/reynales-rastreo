// Función de Supabase «wa-analizar» (WhatsApp A1: análisis 24/7).
//
// Cada minuto (cron wa-analizar-1-min, solo si hay mensajes nuevos) toma las ráfagas de mensajes entrantes sin
// analizar (wa_analisis_tomar), le pide a Claude una ficha corta de cada una (resumen, qué quiere, si hace falta
// responder, tipo de contacto sugerido, datos para cotizar) y la guarda (wa_analisis_guardar). La IA nunca escribe
// al cliente. La prioridad urgente la decide la base de datos con una regla fija.
//
// Entrega 2: el horario de atención llega en los datos (Reglas de atención); el costo usa el modelo que respondió
// y suma lo que cobra OpenAI por cada audio.
//
// A1b: también ve las fotos y los PDF nuevos (se los pasa a Claude) y guarda lo que leyó; los audios se
// transcriben antes con OpenAI (gpt-transcribe) si existe el secreto OPENAI_API_KEY.
//
// Necesita el secreto ANTHROPIC_API_KEY (ya cargado para el análisis de mercado).
// La llaman pg_cron (cabecera x-clave-tarea), la clave de servicio o un administrador con su sesión.
// Salida (JSON): { ok, analizados, errores } o { ok: false, error }
import Anthropic from 'npm:@anthropic-ai/sdk@1.17.0';
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { encodeBase64 } from 'jsr:@std/encoding@1/base64';
import { adjuntosDe, costoAudio, ESQUEMA, MODELO, mensajeUsuario, revisarAnalisis, sistemaPara, type Adjunto } from './analisis.ts';

// deno-lint-ignore no-explicit-any
type Cliente = any;
const EN_PARALELO = 4;
/** Transcripción de audios: modelo vigente y respaldo (el anterior, hasta su apagado el 26-feb-2027). */
const MODELO_AUDIO = 'gpt-transcribe';
const MODELO_AUDIO_RESPALDO = 'gpt-4o-mini-transcribe';

Deno.serve(async (req) => {
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });
  if (!(await autorizado(req, supabase, url, clave))) return json({ ok: false, error: 'No autorizado.' }, 401);

  const { data: lote, error: eTomar } = await supabase.rpc('wa_analisis_tomar', { p_limite: 8 });
  if (eTomar) return json({ ok: false, error: `No se pudo leer lo pendiente: ${eTomar.message}` }, 500);
  const items = (lote ?? []) as Record<string, unknown>[];
  if (items.length === 0) return json({ ok: true, analizados: 0, errores: 0 });

  const claveIA = Deno.env.get('ANTHROPIC_API_KEY');
  if (!claveIA) {
    await Promise.all(items.map((it) => anotarError(supabase, it, 'Falta la clave ANTHROPIC_API_KEY en los secretos de Supabase.')));
    return json({ ok: false, error: 'Falta ANTHROPIC_API_KEY.' }, 500);
  }
  const { data: config } = await supabase.rpc('wa_analisis_config');
  const modelo = typeof config?.modelo === 'string' && config.modelo ? config.modelo : MODELO;
  const ia = new Anthropic({ apiKey: claveIA, timeout: 90_000, maxRetries: 2 });
  const sistema = sistemaPara(await nombreEmpresa(supabase));

  let analizados = 0;
  let errores = 0;
  const cola = [...items];
  const trabajador = async () => {
    for (let it = cola.shift(); it; it = cola.shift()) {
      const ok = await analizar(ia, supabase, modelo, sistema, it);
      if (ok) analizados++; else errores++;
    }
  };
  await Promise.all(Array.from({ length: Math.min(EN_PARALELO, items.length) }, trabajador));
  return json({ ok: true, analizados, errores });
});

async function analizar(ia: Anthropic, supabase: Cliente, modelo: string, sistema: string, it: Record<string, unknown>): Promise<boolean> {
  const adjuntos = adjuntosDe(it);
  // Audios: se transcriben primero y la transcripción entra como texto del mensaje.
  for (const a of adjuntos.filter((x) => x.tipo === 'audio')) {
    const texto = await transcribir(supabase, a);
    if (texto) {
      for (const m of (it.mensajes as Record<string, unknown>[])) if (m.id === a.id) m.transcripcion = texto;
    }
  }
  // Fotos y PDF: van como archivos después de los datos.
  // deno-lint-ignore no-explicit-any
  const contenido: any[] = [{ type: 'text', text: mensajeUsuario(it) }];
  const vistos: Adjunto[] = [];
  for (const a of adjuntos.filter((x) => x.tipo !== 'audio')) {
    const bytes = await bajar(supabase, a.ruta);
    if (!bytes) continue;
    contenido.push({ type: 'text', text: `Adjunto ${a.ref}` });
    contenido.push(a.tipo === 'imagen'
      ? { type: 'image', source: { type: 'base64', media_type: a.mime, data: encodeBase64(bytes) } }
      : { type: 'document', source: { type: 'base64', media_type: 'application/pdf', data: encodeBase64(bytes) } });
    vistos.push(a);
  }
  let respuesta;
  try {
    // Si el modelo rechaza la consulta, la API reintenta sola con otro modelo (fallbacks: 'default').
    respuesta = await ia.beta.messages.create({
      model: modelo,
      max_tokens: 4000,
      betas: ['server-side-fallback-2026-07-01'],
      fallbacks: 'default',
      output_config: { effort: 'low', format: { type: 'json_schema', schema: ESQUEMA } },
      system: sistema,
      messages: [{ role: 'user', content: contenido }],
    // deno-lint-ignore no-explicit-any
    } as any);
  } catch (e) {
    if (e instanceof Anthropic.AuthenticationError) return await anotarError(supabase, it, 'La clave ANTHROPIC_API_KEY no es válida.');
    if (e instanceof Anthropic.RateLimitError) return await anotarError(supabase, it, 'La IA está saturada o se alcanzó el límite de la cuenta; se reintenta.');
    if (e instanceof Anthropic.APIError) return await anotarError(supabase, it, `La IA respondió con error ${e.status}: ${e.message}`);
    return await anotarError(supabase, it, `No se pudo consultar a la IA: ${mensaje(e)}`);
  }
  const tokens = { entrada: respuesta.usage?.input_tokens ?? 0, salida: respuesta.usage?.output_tokens ?? 0 };
  // El costo va al precio del modelo que respondió (puede ser el de respaldo).
  const usado = typeof respuesta.model === 'string' ? respuesta.model : modelo;
  if (respuesta.stop_reason === 'refusal') return await anotarError(supabase, it, 'La IA no quiso analizar estos mensajes.', tokens, usado);
  if (respuesta.stop_reason === 'max_tokens') return await anotarError(supabase, it, 'La respuesta de la IA quedó cortada.', tokens, usado);
  // deno-lint-ignore no-explicit-any
  const textoIA = respuesta.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('');
  let analisis;
  try {
    analisis = revisarAnalisis(JSON.parse(textoIA));
  } catch (e) {
    return await anotarError(supabase, it, `La respuesta de la IA no se pudo usar: ${mensaje(e)}`, tokens, usado);
  }
  const { error } = await supabase.rpc('wa_analisis_guardar', {
    p_id: it.analisis_id,
    p: {
      ...analisis,
      adjuntos: analisis.adjuntos.flatMap((x) => {
        const a = vistos.find((v) => v.ref === x.ref);
        return a ? [{ id: a.id, lectura: x.lectura }] : [];
      }),
      modelo: respuesta.model, tokens_entrada: tokens.entrada, tokens_salida: tokens.salida,
    },
  });
  if (error) return await anotarError(supabase, it, `No se pudo guardar: ${error.message}`, tokens, usado);
  return true;
}

async function bajar(supabase: Cliente, ruta: string): Promise<Uint8Array | null> {
  const { data, error } = await supabase.storage.from('whatsapp').download(ruta);
  if (error || !data) return null;
  return new Uint8Array(await data.arrayBuffer());
}

/** Transcribe un audio con OpenAI. Sin OPENAI_API_KEY no hace nada (el audio queda sin escuchar). */
async function transcribir(supabase: Cliente, a: Adjunto): Promise<string | null> {
  const clave = Deno.env.get('OPENAI_API_KEY');
  if (!clave) return null;
  const bytes = await bajar(supabase, a.ruta);
  if (!bytes) return null;
  try {
    // gpt-transcribe reemplaza a gpt-4o-mini-transcribe (se apaga el 26-feb-2027). Si la cuenta todavía no tiene
    // el modelo nuevo, se usa el anterior para no perder el audio.
    const pedir = (modelo: string) => {
      const form = new FormData();
      form.append('file', new Blob([bytes], { type: a.mime.split(';')[0] }), 'audio.ogg');
      form.append('model', modelo);
      form.append('language', 'es');
      return fetch('https://api.openai.com/v1/audio/transcriptions', {
        method: 'POST', headers: { Authorization: `Bearer ${clave}` }, body: form, signal: AbortSignal.timeout(60_000),
      });
    };
    let usado = MODELO_AUDIO;
    let r = await pedir(usado);
    if (r.status === 404 || (r.status === 400 && /model/i.test(await r.clone().text()))) {
      usado = MODELO_AUDIO_RESPALDO;
      r = await pedir(usado);
    }
    if (!r.ok) {
      const detalle = (await r.text()).slice(0, 200);
      await supabase.rpc('wa_mensaje_transcripcion', { p_id: a.id, p_texto: null, p_error: `OpenAI ${r.status}: ${detalle}` });
      return null;
    }
    const cuerpo = await r.json();
    const texto = String(cuerpo?.text ?? '').trim();
    // Entrega 2: lo que cobró OpenAI entra al gasto del mes (y al límite).
    await supabase.rpc('wa_mensaje_transcripcion', {
      p_id: a.id, p_texto: texto || null, p_error: texto ? null : 'Audio sin voz.',
      p_costo: costoAudio(usado, cuerpo?.usage, bytes.length), p_modelo: usado,
    });
    return texto || null;
  } catch (e) {
    await supabase.rpc('wa_mensaje_transcripcion', { p_id: a.id, p_texto: null, p_error: `No se pudo transcribir: ${mensaje(e)}` });
    return null;
  }
}

async function anotarError(supabase: Cliente, it: Record<string, unknown>, error: string, tokens = { entrada: 0, salida: 0 }, modelo?: string) {
  await supabase.rpc('wa_analisis_error', {
    p_id: it.analisis_id, p_error: error, p_tokens_entrada: tokens.entrada, p_tokens_salida: tokens.salida,
    ...(modelo ? { p_modelo: modelo } : {}),
  });
  return false;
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

/** Nombre corto de la empresa (tabla empresa, Fase 0 B). Si no se puede leer, las instrucciones dicen «la empresa». */
async function nombreEmpresa(supabase: Cliente): Promise<string | null> {
  const { data } = await supabase.from('empresa').select('nombre_corto').maybeSingle();
  return typeof data?.nombre_corto === 'string' ? data.nombre_corto : null;
}
