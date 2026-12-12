// Función de Supabase «mercado-analisis» (Precios → Mercado, M2b; versión 2 del análisis desde M4b).
//
// Una vez por semana (martes 19:00 de La Paz, después de la lectura de la SUNAT) arma el resumen del
// mercado con mercado_resumen(), se lo pasa a la IA (Claude) y guarda la respuesta como BORRADOR en
// mercado_analisis. La IA solo sugiere: una persona lo revisa y decide; nada cambia precios.
//
// Necesita el secreto ANTHROPIC_API_KEY (lo guarda Ronald en Supabase → Edge Functions → Secrets).
// Sin la clave, anota el error en el borrador de la semana para que se vea en el panel.
//
// La llaman pg_cron (cabecera x-clave-tarea), un administrador con su sesión o la clave de servicio.
// Cuerpo opcional { "prueba": true }: guarda el análisis aparte (estado «prueba»), sin reemplazar el vigente.
// Salida (JSON): { ok, semana_hasta, id, modelo, tokens, prueba } o { ok: false, error }
import Anthropic from 'npm:@anthropic-ai/sdk@1.17.0';
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { ESQUEMA, MODELO, mensajeUsuario, revisarAnalisis, sistemaPara, VERSION_ANALISIS } from './analisis.ts';

// deno-lint-ignore no-explicit-any
type Cliente = any;

Deno.serve(async (req) => {
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });
  if (!(await autorizado(req, supabase, url, clave))) return json({ ok: false, error: 'No autorizado.' }, 401);
  const prueba = await esPrueba(req);
  const base = { version: VERSION_ANALISIS, prueba };

  const { data: resumen, error: eRes } = await supabase.rpc('mercado_resumen', { p_semanas: 8 });
  if (eRes) return json({ ok: false, error: `No se pudo armar el resumen: ${eRes.message}` }, 500);
  if (!resumen?.hay_datos) return json({ ok: false, error: 'Todavía no hay datos de la SUNAT.' }, 409);
  const semana_hasta = resumen.hasta as string;

  const anotarError = async (mensaje: string, estado = 500) => {
    await supabase.rpc('mercado_guardar_analisis', { p: { ...base, semana_hasta, modelo: MODELO, error: mensaje, datos: resumen } });
    return json({ ok: false, semana_hasta, error: mensaje }, estado);
  };

  const claveIA = Deno.env.get('ANTHROPIC_API_KEY');
  if (!claveIA) return await anotarError('Falta la clave ANTHROPIC_API_KEY en los secretos de Supabase.');

  const ia = new Anthropic({ apiKey: claveIA, timeout: 120_000 });
  let respuesta;
  try {
    // Si el modelo rechaza la consulta, la API reintenta sola con otro modelo (fallbacks: 'default').
    respuesta = await ia.beta.messages.create({
      model: MODELO,
      max_tokens: 16000,
      betas: ['server-side-fallback-2026-07-01'],
      fallbacks: 'default',
      output_config: { effort: 'medium', format: { type: 'json_schema', schema: ESQUEMA } },
      system: sistemaPara(await nombreEmpresa(supabase)),
      messages: [{ role: 'user', content: mensajeUsuario(resumen) }],
    // deno-lint-ignore no-explicit-any
    } as any);
  } catch (e) {
    if (e instanceof Anthropic.AuthenticationError) return await anotarError('La clave ANTHROPIC_API_KEY no es válida.');
    if (e instanceof Anthropic.RateLimitError) return await anotarError('La IA está saturada o se alcanzó el límite de gasto; se reintentará la próxima semana.');
    if (e instanceof Anthropic.APIError) return await anotarError(`La IA respondió con error ${e.status}: ${e.message}`);
    return await anotarError(`No se pudo consultar a la IA: ${mensaje(e)}`);
  }

  if (respuesta.stop_reason === 'refusal') return await anotarError('La IA no quiso responder esta consulta.');
  if (respuesta.stop_reason === 'max_tokens') return await anotarError('La respuesta de la IA quedó cortada.');
  // deno-lint-ignore no-explicit-any
  const textoIA = respuesta.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('');
  let analisis;
  try {
    analisis = revisarAnalisis(JSON.parse(textoIA), resumen);
  } catch (e) {
    return await anotarError(`La respuesta de la IA no se pudo usar: ${mensaje(e)}`);
  }

  const tokens = { entrada: respuesta.usage.input_tokens, salida: respuesta.usage.output_tokens };
  const { data: id, error: eGuardar } = await supabase.rpc('mercado_guardar_analisis', {
    p: { ...base, semana_hasta, modelo: respuesta.model, datos: resumen, ...analisis, tokens_entrada: tokens.entrada, tokens_salida: tokens.salida },
  });
  if (eGuardar) return json({ ok: false, error: `No se pudo guardar el análisis: ${eGuardar.message}` }, 500);
  return json({ ok: true, semana_hasta, id, modelo: respuesta.model, tokens, prueba });
});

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

async function esPrueba(req: Request): Promise<boolean> {
  try {
    const cuerpo = await req.json();
    return cuerpo?.prueba === true;
  } catch {
    return false;
  }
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
