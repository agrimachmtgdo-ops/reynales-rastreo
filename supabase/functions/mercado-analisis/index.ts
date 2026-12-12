// Función de Supabase «mercado-analisis» (Precios → Mercado, M2b; versión 2 del análisis desde M4b; versión 3 desde C0).
//
// Una vez por semana (martes 19:00 de La Paz, después de la lectura de la SUNAT) arma el resumen del
// mercado con mercado_resumen() (soya en Desaguadero) y mercado_resumen_productos() (cada producto de las dos
// plantas en todas las aduanas), se lo pasa a la IA (Claude) y guarda la respuesta como BORRADOR en
// mercado_analisis, con el costo estimado de la consulta en USD. La IA solo sugiere: una persona lo revisa y
// decide; nada cambia precios.
//
// Necesita el secreto ANTHROPIC_API_KEY (lo guarda Ronald en Supabase → Edge Functions → Secrets).
// Sin la clave, anota el error en el borrador de la semana para que se vea en el panel.
//
// La llaman pg_cron (cabecera x-clave-tarea), un administrador con su sesión o la clave de servicio.
// Cuerpo opcional:
//   { "prueba": true }  guarda el análisis aparte (estado «prueba»), sin reemplazar el vigente.
//   { "prueba": true, "modelo_alternativo": "<modelo>", "precios_alternativo": { "entrada": 1, "salida": 5 } }
//       compara modelos: consulta el modelo actual y el alternativo con los mismos datos y guarda los dos
//       resultados como «prueba» con el mismo «prueba_grupo». Los precios (USD por millón de tokens) son
//       opcionales; sin ellos el costo del alternativo queda vacío. Solo un administrador o la clave de servicio.
// Salida (JSON): { ok, semana_hasta, id, modelo, tokens, costo_usd, prueba } o, al comparar,
//   { ok, semana_hasta, prueba: true, prueba_grupo, resultados: [{ modelo, id, ok, error, tokens, costo_usd }] }
//   o { ok: false, error }
import Anthropic from 'npm:@anthropic-ai/sdk@1.17.0';
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import {
  type Costo, costoEstimado, ESQUEMA, leerPrecios, mensajeUsuario, MODELO, modeloValido, type Precios, revisarAnalisis, SISTEMA,
  type Uso, VERSION_ANALISIS,
} from './analisis.ts';

// deno-lint-ignore no-explicit-any
type Cliente = any;
type Resultado =
  | { ok: true; modelo: string; analisis: ReturnType<typeof revisarAnalisis>; tokens: { entrada: number; salida: number }; costo: Costo }
  | { ok: false; modelo: string; error: string; tokens?: { entrada: number; salida: number }; costo?: Costo };

Deno.serve(async (req) => {
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });
  const quien = await autorizado(req, supabase, url, clave);
  if (!quien) return json({ ok: false, error: 'No autorizado.' }, 401);

  const cuerpo = await leerCuerpo(req);
  const prueba = cuerpo.prueba === true;
  const alternativo = cuerpo.modelo_alternativo;
  if (alternativo !== undefined) {
    if (!prueba) return json({ ok: false, error: 'El modelo alternativo solo se usa en modo prueba ("prueba": true).' }, 400);
    if (quien === 'tarea') return json({ ok: false, error: 'La tarea programada no compara modelos.' }, 403);
    if (!modeloValido(alternativo)) return json({ ok: false, error: 'El nombre del modelo alternativo no es válido.' }, 400);
    if (alternativo === MODELO) return json({ ok: false, error: 'El modelo alternativo es el mismo que el actual.' }, 400);
  }
  const preciosExtra: Record<string, Precios> = {};
  const pAlt = leerPrecios(cuerpo.precios_alternativo);
  if (typeof alternativo === 'string' && pAlt) preciosExtra[alternativo] = pAlt;
  const base = { version: VERSION_ANALISIS, prueba };

  const { data: resumen, error: eRes } = await supabase.rpc('mercado_resumen', { p_semanas: 8 });
  if (eRes) return json({ ok: false, error: `No se pudo armar el resumen: ${eRes.message}` }, 500);
  if (!resumen?.hay_datos) return json({ ok: false, error: 'Todavía no hay datos de la SUNAT.' }, 409);
  const semana_hasta = resumen.hasta as string;

  // Cada producto en todas las aduanas. Si la migración de C0 no está aplicada, el análisis sigue solo con soya.
  let avisoProductos: string | null = null;
  const { data: rp, error: eProd } = await supabase.rpc('mercado_resumen_productos', { p_semanas: 4 });
  if (eProd) avisoProductos = `No se pudo armar el resumen por producto: ${eProd.message}`;
  resumen.productos = rp?.hay_datos ? rp.productos : [];
  if (rp?.hay_datos) resumen.productos_ventana = { semanas: rp.semanas, desde: rp.desde, hasta: rp.hasta, nota: rp.nota };

  const guardar = async (r: Resultado, extra: Record<string, unknown> = {}) => {
    const comun = {
      ...base, ...extra, semana_hasta, modelo: r.modelo, datos: resumen,
      tokens_entrada: r.tokens?.entrada ?? null, tokens_salida: r.tokens?.salida ?? null,
      costo_usd: r.costo?.costo_usd ?? null, costo_detalle: r.costo ?? null,
    };
    const p = r.ok
      ? { ...comun, ...r.analisis, riesgos: avisoProductos ? [...r.analisis.riesgos, avisoProductos] : r.analisis.riesgos }
      : { ...comun, error: r.error };
    return await supabase.rpc('mercado_guardar_analisis', { p });
  };

  const claveIA = Deno.env.get('ANTHROPIC_API_KEY');
  if (!claveIA) {
    await guardar({ ok: false, modelo: MODELO, error: 'Falta la clave ANTHROPIC_API_KEY en los secretos de Supabase.' });
    return json({ ok: false, semana_hasta, error: 'Falta la clave ANTHROPIC_API_KEY en los secretos de Supabase.' }, 500);
  }
  const ia = new Anthropic({ apiKey: claveIA, timeout: 120_000 });

  // Comparación de modelos: los dos con los mismos datos, guardados como prueba con el mismo grupo.
  if (typeof alternativo === 'string') {
    const prueba_grupo = crypto.randomUUID();
    const pares = await Promise.all([
      consultar(ia, MODELO, true, resumen, preciosExtra),
      consultar(ia, alternativo, false, resumen, preciosExtra),
    ]);
    const resultados = [];
    for (const r of pares) {
      const { data: id, error } = await guardar(r, { prueba_grupo });
      resultados.push({
        modelo: r.modelo, id: id ?? null, ok: r.ok && !error, error: r.ok ? (error?.message ?? null) : r.error,
        tokens: r.tokens ?? null, costo_usd: r.costo?.costo_usd ?? null, costo_completo: r.costo?.completo ?? null,
      });
    }
    return json({ ok: true, semana_hasta, prueba: true, prueba_grupo, resultados });
  }

  const r = await consultar(ia, MODELO, true, resumen, preciosExtra);
  const { data: id, error: eGuardar } = await guardar(r);
  if (!r.ok) return json({ ok: false, semana_hasta, error: r.error }, 500);
  if (eGuardar) return json({ ok: false, error: `No se pudo guardar el análisis: ${eGuardar.message}` }, 500);
  return json({ ok: true, semana_hasta, id, modelo: r.modelo, tokens: r.tokens, costo_usd: r.costo.costo_usd, prueba });
});

/**
 * Una consulta a la IA. El modelo actual va con respaldo automático (si se niega, la API reintenta sola con
 * otro modelo: fallbacks «default»); el modelo de prueba va solo, para comparar lo que él responde.
 */
async function consultar(ia: Anthropic, modelo: string, conRespaldo: boolean, resumen: Record<string, unknown>,
  preciosExtra: Record<string, Precios>): Promise<Resultado> {
  const pedido = {
    model: modelo,
    max_tokens: 16000,
    output_config: { effort: 'medium', format: { type: 'json_schema', schema: ESQUEMA } },
    system: SISTEMA,
    messages: [{ role: 'user', content: mensajeUsuario(resumen) }],
  };
  // deno-lint-ignore no-explicit-any
  let respuesta: any;
  try {
    respuesta = conRespaldo
      // deno-lint-ignore no-explicit-any
      ? await ia.beta.messages.create({ ...pedido, betas: ['server-side-fallback-2026-07-01'], fallbacks: 'default' } as any)
      // deno-lint-ignore no-explicit-any
      : await ia.messages.create(pedido as any);
  } catch (e) {
    if (e instanceof Anthropic.AuthenticationError) return { ok: false, modelo, error: 'La clave ANTHROPIC_API_KEY no es válida.' };
    if (e instanceof Anthropic.RateLimitError) {
      return { ok: false, modelo, error: 'La IA está saturada o se alcanzó el límite de gasto; se reintentará la próxima semana.' };
    }
    if (e instanceof Anthropic.APIError) return { ok: false, modelo, error: `La IA respondió con error ${e.status}: ${e.message}` };
    return { ok: false, modelo, error: `No se pudo consultar a la IA: ${mensaje(e)}` };
  }

  const usado = String(respuesta.model ?? modelo);
  const costo = costoEstimado(respuesta.usage as Uso, modelo, usado, preciosExtra);
  const tokens = { entrada: respuesta.usage?.input_tokens ?? 0, salida: respuesta.usage?.output_tokens ?? 0 };
  if (respuesta.stop_reason === 'refusal') return { ok: false, modelo: usado, error: 'La IA no quiso responder esta consulta.', tokens, costo };
  if (respuesta.stop_reason === 'max_tokens') return { ok: false, modelo: usado, error: 'La respuesta de la IA quedó cortada.', tokens, costo };
  // deno-lint-ignore no-explicit-any
  const textoIA = respuesta.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('');
  try {
    return { ok: true, modelo: usado, analisis: revisarAnalisis(JSON.parse(textoIA), resumen), tokens, costo };
  } catch (e) {
    return { ok: false, modelo: usado, error: `La respuesta de la IA no se pudo usar: ${mensaje(e)}`, tokens, costo };
  }
}

// La tarea programada (clave de Vault), la clave de servicio o un administrador con sesión.
async function autorizado(req: Request, supabase: Cliente, url: string, claveServicio: string): Promise<'tarea' | 'servicio' | 'administrador' | null> {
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

async function leerCuerpo(req: Request): Promise<Record<string, unknown>> {
  try {
    const cuerpo = await req.json();
    return cuerpo && typeof cuerpo === 'object' && !Array.isArray(cuerpo) ? cuerpo : {};
  } catch {
    return {};
  }
}

function mensaje(e: unknown) {
  return e instanceof Error ? e.message : String(e);
}

function json(cuerpo: unknown, estado = 200) {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
