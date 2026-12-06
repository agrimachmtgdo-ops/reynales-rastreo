// Función de Supabase «wa-analizar» (WhatsApp A1: análisis 24/7).
//
// Cada minuto (cron wa-analizar-1-min, solo si hay mensajes nuevos) toma las ráfagas de mensajes entrantes sin
// analizar (wa_analisis_tomar), le pide a Claude una ficha corta de cada una (resumen, qué quiere, si hace falta
// responder, tipo de contacto sugerido, datos para cotizar) y la guarda (wa_analisis_guardar). La IA nunca escribe
// al cliente. La prioridad urgente la decide la base de datos con una regla fija.
//
// Necesita el secreto ANTHROPIC_API_KEY (ya cargado para el análisis de mercado).
// La llaman pg_cron (cabecera x-clave-tarea), la clave de servicio o un administrador con su sesión.
// Salida (JSON): { ok, analizados, errores } o { ok: false, error }
import Anthropic from 'npm:@anthropic-ai/sdk@1.17.0';
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { ESQUEMA, MODELO, mensajeUsuario, revisarAnalisis, SISTEMA } from './analisis.ts';

// deno-lint-ignore no-explicit-any
type Cliente = any;
const EN_PARALELO = 4;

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

  let analizados = 0;
  let errores = 0;
  const cola = [...items];
  const trabajador = async () => {
    for (let it = cola.shift(); it; it = cola.shift()) {
      const ok = await analizar(ia, supabase, modelo, it);
      if (ok) analizados++; else errores++;
    }
  };
  await Promise.all(Array.from({ length: Math.min(EN_PARALELO, items.length) }, trabajador));
  return json({ ok: true, analizados, errores });
});

async function analizar(ia: Anthropic, supabase: Cliente, modelo: string, it: Record<string, unknown>): Promise<boolean> {
  let respuesta;
  try {
    // Si el modelo rechaza la consulta, la API reintenta sola con otro modelo (fallbacks: 'default').
    respuesta = await ia.beta.messages.create({
      model: modelo,
      max_tokens: 4000,
      betas: ['server-side-fallback-2026-07-01'],
      fallbacks: 'default',
      output_config: { effort: 'low', format: { type: 'json_schema', schema: ESQUEMA } },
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
  const tokens = { entrada: respuesta.usage?.input_tokens ?? 0, salida: respuesta.usage?.output_tokens ?? 0 };
  if (respuesta.stop_reason === 'refusal') return await anotarError(supabase, it, 'La IA no quiso analizar estos mensajes.', tokens);
  if (respuesta.stop_reason === 'max_tokens') return await anotarError(supabase, it, 'La respuesta de la IA quedó cortada.', tokens);
  // deno-lint-ignore no-explicit-any
  const textoIA = respuesta.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('');
  let analisis;
  try {
    analisis = revisarAnalisis(JSON.parse(textoIA));
  } catch (e) {
    return await anotarError(supabase, it, `La respuesta de la IA no se pudo usar: ${mensaje(e)}`, tokens);
  }
  const { error } = await supabase.rpc('wa_analisis_guardar', {
    p_id: it.analisis_id,
    p: { ...analisis, modelo: respuesta.model, tokens_entrada: tokens.entrada, tokens_salida: tokens.salida },
  });
  if (error) return await anotarError(supabase, it, `No se pudo guardar: ${error.message}`, tokens);
  return true;
}

async function anotarError(supabase: Cliente, it: Record<string, unknown>, error: string, tokens = { entrada: 0, salida: 0 }) {
  await supabase.rpc('wa_analisis_error', {
    p_id: it.analisis_id, p_error: error, p_tokens_entrada: tokens.entrada, p_tokens_salida: tokens.salida,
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
