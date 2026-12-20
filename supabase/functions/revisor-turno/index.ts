// Función de Supabase «revisor-turno» (IA1: revisor del cierre de turno).
//
// Cada 5 minutos (tarea revisor-turno-5-min, solo si hay pendientes) toma los turnos cerrados con diferencias
// (revision_turno_tomar), le pide a Claude una nota de 3 a 5 líneas para quien aprueba y la guarda
// (revision_turno_guardar). La IA no cambia ningún dato del turno ni lo aprueba.
//
// Necesita el secreto ANTHROPIC_API_KEY (ya cargado para el análisis de WhatsApp y de mercado).
// La llaman pg_cron (cabecera x-clave-tarea), la clave de servicio o un administrador con su sesión.
// Salida (JSON): { ok, redactadas, errores } o { ok: false, error }
import Anthropic from 'npm:@anthropic-ai/sdk@1.17.0';
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { costo, limpiarNota, mensajeUsuario, MODELO, SISTEMA, type ItemRevision } from './nota.ts';

// deno-lint-ignore no-explicit-any
type Cliente = any;

Deno.serve(async (req) => {
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });
  if (!(await autorizado(req, supabase, url, clave))) return json({ ok: false, error: 'No autorizado.' }, 401);

  const { data: lote, error: eTomar } = await supabase.rpc('revision_turno_tomar', { p_limite: 5 });
  if (eTomar) return json({ ok: false, error: `No se pudo leer lo pendiente: ${eTomar.message}` }, 500);
  const items = (lote ?? []) as ItemRevision[];
  if (items.length === 0) return json({ ok: true, redactadas: 0, errores: 0 });

  const claveIA = Deno.env.get('ANTHROPIC_API_KEY');
  if (!claveIA) {
    await Promise.all(items.map((it) => anotarError(supabase, it, 'Falta la clave ANTHROPIC_API_KEY en los secretos de Supabase.')));
    return json({ ok: false, error: 'Falta ANTHROPIC_API_KEY.' }, 500);
  }
  const ia = new Anthropic({ apiKey: claveIA, timeout: 90_000, maxRetries: 2 });
  let redactadas = 0;
  let errores = 0;
  for (const it of items) {
    if (await redactar(ia, supabase, it)) redactadas++; else errores++;
  }
  return json({ ok: true, redactadas, errores });
});

async function redactar(ia: Anthropic, supabase: Cliente, it: ItemRevision): Promise<boolean> {
  let respuesta;
  try {
    // Si el modelo rechaza la consulta, la API reintenta sola con otro modelo (fallbacks: 'default').
    respuesta = await ia.beta.messages.create({
      model: MODELO,
      max_tokens: 2000,
      betas: ['server-side-fallback-2026-07-01'],
      fallbacks: 'default',
      output_config: { effort: 'low' },
      system: SISTEMA,
      messages: [{ role: 'user', content: mensajeUsuario(it) }],
    // deno-lint-ignore no-explicit-any
    } as any);
  } catch (e) {
    if (e instanceof Anthropic.AuthenticationError) return await anotarError(supabase, it, 'La clave ANTHROPIC_API_KEY no es válida.');
    if (e instanceof Anthropic.RateLimitError) return await anotarError(supabase, it, 'La IA está saturada o se alcanzó el límite de la cuenta; se reintenta.');
    if (e instanceof Anthropic.APIError) return await anotarError(supabase, it, `La IA respondió con error ${e.status}: ${e.message}`);
    return await anotarError(supabase, it, `No se pudo consultar a la IA: ${mensaje(e)}`);
  }
  if (respuesta.stop_reason === 'refusal') return await anotarError(supabase, it, 'La IA no quiso redactar la nota.');
  if (respuesta.stop_reason === 'max_tokens') return await anotarError(supabase, it, 'La nota de la IA quedó cortada.');
  // deno-lint-ignore no-explicit-any
  const texto = respuesta.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('\n');
  let nota: string;
  try {
    nota = limpiarNota(texto);
  } catch (e) {
    return await anotarError(supabase, it, mensaje(e));
  }
  // El costo va al precio del modelo que respondió (puede ser el de respaldo).
  const usado = typeof respuesta.model === 'string' ? respuesta.model : MODELO;
  const entrada = respuesta.usage?.input_tokens ?? 0;
  const salida = respuesta.usage?.output_tokens ?? 0;
  const { error } = await supabase.rpc('revision_turno_guardar', {
    p_turno: it.turno_id, p_nota: nota, p_modelo: usado,
    p_tokens_entrada: entrada, p_tokens_salida: salida, p_costo: costo(usado, entrada, salida),
  });
  if (error) return await anotarError(supabase, it, `No se pudo guardar: ${error.message}`);
  return true;
}

async function anotarError(supabase: Cliente, it: ItemRevision, error: string): Promise<false> {
  await supabase.rpc('revision_turno_error', { p_turno: it.turno_id, p_error: error });
  return false;
}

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
