// Función de Supabase «comprador-ia» (Comercial → Compradores del Perú, F1b).
//
// A pedido, desde la ficha de un comprador: lee la ficha con la sesión de quien la pide
// (mercado_comprador: solo administración, gerencia y comercial), se la pasa a Claude y guarda el borrador
// «Cómo acercarnos» en mercado_comprador_borradores. La IA solo sugiere: una persona decide si contacta y qué ofrece.
//
// Cuerpo: { "ruc": "20600506871", "subpartida": "1208100000" }
// Salida (JSON): { ok, id, modelo, tokens, costo_usd } o { ok: false, error }
// Necesita el secreto ANTHROPIC_API_KEY (ya existe: lo usan mercado-analisis y wa-analizar).
import Anthropic from 'npm:@anthropic-ai/sdk@1.17.0';
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { costoUsd, ESQUEMA, mensajeUsuario, MODELO, revisarBorrador, sistemaPara } from './borrador.ts';

const ESPERA_MS = 2 * 60_000; // el mismo RUC no se vuelve a pedir antes de 2 minutos

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json({ ok: false, error: 'Use POST.' }, 405);
  const url = Deno.env.get('SUPABASE_URL');
  const claveServicio = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const publica = Deno.env.get('SUPABASE_ANON_KEY');
  if (!url || !claveServicio || !publica) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const sesion = req.headers.get('Authorization');
  if (!sesion) return json({ ok: false, error: 'No autorizado.' }, 401);

  const usuario = createClient(url, publica, { auth: { persistSession: false }, global: { headers: { Authorization: sesion } } });
  const { data: u } = await usuario.auth.getUser(sesion.replace(/^Bearer\s+/i, ''));
  if (!u?.user) return json({ ok: false, error: 'No autorizado.' }, 401);
  const { data: puede } = await usuario.rpc('puede_ver_mercado');
  if (puede !== true) return json({ ok: false, error: 'Solo administración, gerencia y comercial.' }, 403);

  let cuerpo: { ruc?: string; subpartida?: string };
  try {
    cuerpo = await req.json();
  } catch {
    return json({ ok: false, error: 'Cuerpo no válido.' }, 400);
  }
  const ruc = String(cuerpo.ruc ?? '').replace(/\D/g, '');
  const subpartida = /^\d{10}$/.test(String(cuerpo.subpartida ?? '')) ? String(cuerpo.subpartida) : '1208100000';
  if (ruc.length < 8) return json({ ok: false, error: 'Indique el RUC.' }, 400);

  const servicio = createClient(url, claveServicio, { auth: { persistSession: false } });
  const { data: ultimo } = await servicio.from('mercado_comprador_borradores').select('id, creado_en')
    .eq('ruc', ruc).eq('subpartida', subpartida).order('creado_en', { ascending: false }).limit(1).maybeSingle();
  if (ultimo && Date.now() - new Date(ultimo.creado_en).getTime() < ESPERA_MS) {
    return json({ ok: true, id: ultimo.id, repetido: true });
  }

  const { data: ficha, error: eFicha } = await usuario.rpc('mercado_comprador', { p_ruc: ruc, p_subpartida: subpartida });
  if (eFicha) return json({ ok: false, error: `No se pudo leer la ficha: ${eFicha.message}` }, 500);
  if (!ficha?.hay_datos) return json({ ok: false, error: 'Este RUC no tiene compras en las semanas leídas de la SUNAT.' }, 409);

  const claveIA = Deno.env.get('ANTHROPIC_API_KEY');
  if (!claveIA) return json({ ok: false, error: 'Falta la clave ANTHROPIC_API_KEY en los secretos de Supabase.' }, 500);
  const ia = new Anthropic({ apiKey: claveIA, timeout: 90_000 });
  let respuesta;
  try {
    // Si el modelo rechaza la consulta, la API reintenta sola con otro modelo (fallbacks: 'default').
    respuesta = await ia.beta.messages.create({
      model: MODELO,
      max_tokens: 16000,
      betas: ['server-side-fallback-2026-07-01'],
      fallbacks: 'default',
      output_config: { effort: 'medium', format: { type: 'json_schema', schema: ESQUEMA } },
      system: sistemaPara(await nombreEmpresa(servicio)),
      messages: [{ role: 'user', content: mensajeUsuario(ficha) }],
    // deno-lint-ignore no-explicit-any
    } as any);
  } catch (e) {
    if (e instanceof Anthropic.AuthenticationError) return json({ ok: false, error: 'La clave ANTHROPIC_API_KEY no es válida.' }, 500);
    if (e instanceof Anthropic.RateLimitError) return json({ ok: false, error: 'La IA está saturada o se alcanzó el límite de gasto. Pruebe más tarde.' }, 429);
    if (e instanceof Anthropic.APIError) return json({ ok: false, error: `La IA respondió con error ${e.status}.` }, 502);
    return json({ ok: false, error: `No se pudo consultar a la IA: ${mensaje(e)}` }, 502);
  }
  if (respuesta.stop_reason === 'refusal') return json({ ok: false, error: 'La IA no quiso responder esta consulta.' }, 422);
  if (respuesta.stop_reason === 'max_tokens') return json({ ok: false, error: 'La respuesta de la IA quedó cortada.' }, 502);

  // deno-lint-ignore no-explicit-any
  const textoIA = respuesta.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('');
  let borrador;
  try {
    borrador = revisarBorrador(JSON.parse(textoIA));
  } catch (e) {
    return json({ ok: false, error: `La respuesta de la IA no se pudo usar: ${mensaje(e)}` }, 502);
  }
  const tokens = { entrada: respuesta.usage.input_tokens, salida: respuesta.usage.output_tokens };
  const costo = costoUsd(tokens.entrada, tokens.salida);
  const { data: fila, error: eGuardar } = await servicio.from('mercado_comprador_borradores').insert({
    ruc, subpartida, contenido: borrador, datos_al: ficha.hasta ?? null, modelo: respuesta.model,
    tokens_entrada: tokens.entrada, tokens_salida: tokens.salida, costo_usd: costo, creado_por: u.user.id,
  }).select('id').single();
  if (eGuardar) return json({ ok: false, error: `No se pudo guardar el borrador: ${eGuardar.message}` }, 500);
  return json({ ok: true, id: fila.id, modelo: respuesta.model, tokens, costo_usd: costo });
});

function mensaje(e: unknown) {
  return e instanceof Error ? e.message : String(e);
}

function json(cuerpo: unknown, estado = 200) {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}

/** Nombre corto de la empresa (tabla empresa, Fase 0 B). Si no se puede leer, las instrucciones dicen «la empresa». */
// deno-lint-ignore no-explicit-any
async function nombreEmpresa(supabase: any): Promise<string | null> {
  const { data } = await supabase.from('empresa').select('nombre_corto').maybeSingle();
  return typeof data?.nombre_corto === 'string' ? data.nombre_corto : null;
}
