// Función de Supabase «mercado-analisis» (Precios → Mercado, M2b; versión 2 del análisis desde M4b; versión 3 desde C0).
//
// Una vez por semana (martes 19:00 de La Paz, después de la lectura de la SUNAT) arma el resumen del
// mercado con mercado_resumen() (soya en Desaguadero) y mercado_resumen_productos() (cada producto de las dos
// plantas en todas las aduanas, con la misma fecha final), se lo pasa a la IA (Claude) en DOS consultas que van
// a la vez: la de soya y la de las secciones por producto. Guarda la respuesta como BORRADOR en mercado_analisis,
// con el costo estimado en USD. Si la consulta de productos falla, la parte de soya se guarda igual y cada
// producto se muestra solo con sus cifras. La IA solo sugiere: una persona lo revisa y decide; nada cambia precios.
//
// Tiempos: una función de Supabase (plan Pro) puede correr hasta 400 s. Las consultas a la IA van por streaming
// (finalMessage) y tienen un plazo total de PLAZO_IA_MS desde que empieza la función; si se pasa, se cortan y se
// guarda el error. Quien llama por HTTP puede recibir un 504 a los 150 s aunque la función siga y guarde el
// resultado (pg_cron no espera la respuesta).
//
// Necesita el secreto ANTHROPIC_API_KEY (lo guarda Ronald en Supabase → Edge Functions → Secrets).
// Sin la clave, anota el error en el borrador de la semana para que se vea en el panel.
//
// La llaman pg_cron (cabecera x-clave-tarea), un administrador con su sesión o la clave de servicio.
// Cuerpo opcional (solo un administrador o la clave de servicio; la tarea programada no manda nada):
//   { "semana_hasta": "AAAA-MM-DD" }  ventana fija y repetible: usa solo los datos hasta esa fecha (la soya
//       termina en la última fecha con datos de Desaguadero hasta ese día; los productos, en esa misma fecha).
//   { "prueba": true }  guarda el análisis aparte (estado «prueba»), sin reemplazar el vigente.
//   { "prueba": true, "modelo_alternativo": "claude-sonnet-5-5" | "claude-haiku-5-5" }
//       compara modelos: consulta el modelo actual y el alternativo con los mismos datos y guarda los dos
//       resultados como «prueba» con el mismo «prueba_grupo». Solo modelos de la lista cerrada
//       MODELOS_COMPARACION (con sus precios en el código) y como máximo COMPARACIONES_POR_DIA por día.
// Salida (JSON): { ok, semana_hasta, id, modelo, tokens, costo_usd, costo_completo, prueba } o, al comparar,
//   { ok, semana_hasta, prueba: true, prueba_grupo, resultados: [{ modelo, id, ok, error, tokens, costo_usd, costo_completo }] }
//   o { ok: false, error }
import Anthropic from 'npm:@anthropic-ai/sdk@1.17.0';
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import {
  type Analisis, COMPARACIONES_POR_DIA, type Costo, costoEstimado, type DatosProducto, ESQUEMA, ESQUEMA_PRODUCTOS, fechaValida,
  mensajeProductos, mensajeUsuario, MODELO, MODELOS_COMPARACION, type Precios, revisarAnalisis, revisarProductos, SISTEMA,
  SISTEMA_PRODUCTOS, sistemaPara, sumarCostos, tokensDe, type Uso, VERSION_ANALISIS, type VentanaProductos,
} from './analisis.ts';

// deno-lint-ignore no-explicit-any
type Cliente = any;

/** Plazo para las consultas a la IA, desde que empieza la función (límite de Supabase: 400 s; queda margen para guardar). */
const PLAZO_IA_MS = 300_000;
/** Tope de tokens de salida de cada consulta (streaming: no hay corte por tiempo de la petición). */
const MAX_TOKENS = 32_000;

type Respuesta =
  | { ok: true; modelo: string; crudo: unknown; costo: Costo }
  | { ok: false; modelo: string; error: string; costo?: Costo };

type Resultado =
  | { ok: true; modelo: string; analisis: Analisis & { productos: unknown[] }; costo: Costo }
  | { ok: false; modelo: string; error: string; costo?: Costo };

Deno.serve(async (req) => {
  const inicio = Date.now();
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });
  const quien = await autorizado(req, supabase, url, clave);
  if (!quien) return json({ ok: false, error: 'No autorizado.' }, 401);

  const cuerpo = await leerCuerpo(req);
  const prueba = cuerpo.prueba === true;
  const alternativo = cuerpo.modelo_alternativo;
  const hastaPedido = cuerpo.semana_hasta;
  if (quien === 'tarea' && (alternativo !== undefined || hastaPedido !== undefined || prueba)) {
    return json({ ok: false, error: 'La tarea programada solo hace el análisis de la semana.' }, 403);
  }
  if (hastaPedido !== undefined && !fechaValida(hastaPedido)) {
    return json({ ok: false, error: 'semana_hasta debe ser una fecha AAAA-MM-DD.' }, 400);
  }
  if (alternativo !== undefined) {
    if (!prueba) return json({ ok: false, error: 'El modelo alternativo solo se usa en modo prueba ("prueba": true).' }, 400);
    if (typeof alternativo !== 'string' || !Object.hasOwn(MODELOS_COMPARACION, alternativo)) {
      return json({ ok: false, error: `Modelo no permitido para comparar. Se puede usar: ${Object.keys(MODELOS_COMPARACION).join(', ')}.` }, 400);
    }
  }
  const base = { version: VERSION_ANALISIS, prueba };

  const { data: resumen, error: eRes } = await supabase.rpc('mercado_resumen',
    hastaPedido ? { p_semanas: 8, p_hasta: hastaPedido } : { p_semanas: 8 });
  if (eRes) return json({ ok: false, error: `No se pudo armar el resumen: ${eRes.message}` }, 500);
  if (!resumen?.hay_datos) return json({ ok: false, error: 'Todavía no hay datos de la SUNAT.' }, 409);
  const semana_hasta = resumen.hasta as string;

  // Cada producto en todas las aduanas, con la MISMA fecha final que la soya. Si falla, el análisis sigue con soya.
  const avisos: string[] = [];
  const { data: rp, error: eProd } = await supabase.rpc('mercado_resumen_productos', { p_semanas: 4, p_hasta: semana_hasta });
  if (eProd) avisos.push(`No se pudo armar el resumen por producto: ${eProd.message}`);
  const datosProductos: DatosProducto[] = rp?.hay_datos ? rp.productos : [];
  const ventana: VentanaProductos & { nota?: string } = rp?.hay_datos
    ? { semanas: rp.semanas, desde: rp.desde, hasta: rp.hasta, nota: rp.nota } : {};
  resumen.productos = datosProductos;
  if (rp?.hay_datos) resumen.productos_ventana = ventana;

  const guardar = async (r: Resultado, extra: Record<string, unknown> = {}) => {
    const tokens = r.costo ? tokensDe(r.costo) : null;
    const comun = {
      ...base, ...extra, semana_hasta, modelo: r.modelo, datos: resumen,
      tokens_entrada: tokens?.entrada ?? null, tokens_salida: tokens?.salida ?? null,
      costo_usd: r.costo?.costo_usd ?? null, costo_completo: r.costo ? r.costo.completo : null, costo_detalle: r.costo ?? null,
    };
    const p = r.ok ? { ...comun, ...r.analisis } : { ...comun, error: r.error };
    return await supabase.rpc('mercado_guardar_analisis', { p });
  };

  const claveIA = Deno.env.get('ANTHROPIC_API_KEY');
  if (!claveIA) {
    await guardar({ ok: false, modelo: MODELO, error: 'Falta la clave ANTHROPIC_API_KEY en los secretos de Supabase.' });
    return json({ ok: false, semana_hasta, error: 'Falta la clave ANTHROPIC_API_KEY en los secretos de Supabase.' }, 500);
  }
  // timeout: hasta recibir las cabeceras de cada intento; el plazo total lo pone la señal de cada consulta.
  const ia = new Anthropic({ apiKey: claveIA, timeout: 90_000, maxRetries: 1 });
  const plazo = AbortSignal.timeout(Math.max(1_000, PLAZO_IA_MS - (Date.now() - inicio)));

  // Fase 0 B: el nombre de la empresa sale de la tabla empresa (sin nombre, las instrucciones dicen «la empresa»).
  const empresa = await nombreEmpresa(supabase);
  const sistema = sistemaPara(empresa, SISTEMA);
  const sistemaProductos = sistemaPara(empresa, SISTEMA_PRODUCTOS);

  /** Las dos consultas de un modelo, a la vez; arma el análisis con lo que haya llegado. */
  const analizar = async (modelo: string, conRespaldo: boolean): Promise<Resultado> => {
    const extra: Record<string, Precios> = Object.hasOwn(MODELOS_COMPARACION, modelo) ? { [modelo]: MODELOS_COMPARACION[modelo] } : {};
    const [soya, prod] = await Promise.all([
      consultar(ia, plazo, { modelo, conRespaldo, sistema, esquema: ESQUEMA, mensaje: mensajeUsuario(resumen),
        precios: extra, consulta: 'soya' }),
      datosProductos.length > 0
        ? consultar(ia, plazo, { modelo, conRespaldo, sistema: sistemaProductos, esquema: ESQUEMA_PRODUCTOS,
          mensaje: mensajeProductos(datosProductos, ventana), precios: extra, consulta: 'productos' })
        : Promise.resolve(null),
    ]);
    const costo = sumarCostos([soya.costo, prod?.costo]);
    if (!soya.ok) return { ok: false, modelo: soya.modelo, error: soya.error, costo };
    let analisis: Analisis;
    try {
      analisis = revisarAnalisis(soya.crudo, resumen);
    } catch (e) {
      return { ok: false, modelo: soya.modelo, error: `La respuesta de la IA no se pudo usar: ${mensaje(e)}`, costo };
    }
    const avisosProd: string[] = [];
    if (prod && !prod.ok) avisosProd.push(`Secciones por producto sin comentario de la IA: ${prod.error}`);
    const secciones = revisarProductos(prod?.ok ? prod.crudo : null, datosProductos, ventana);
    const resumenTexto = secciones.resumen ? `${analisis.resumen}\n\nOtros productos: ${secciones.resumen}` : analisis.resumen;
    return {
      ok: true,
      modelo: soya.modelo,
      costo,
      analisis: {
        ...analisis,
        resumen: resumenTexto,
        riesgos: [...analisis.riesgos, ...avisos, ...avisosProd, ...secciones.avisos],
        productos: secciones.productos,
      },
    };
  };

  // Comparación de modelos: los dos con los mismos datos, guardados como prueba con el mismo grupo.
  if (typeof alternativo === 'string') {
    const { data: prueba_grupo, error: eReserva } = await supabase.rpc('mercado_reservar_comparacion',
      { p_modelo: alternativo, p_pedido_por: quien, p_limite: COMPARACIONES_POR_DIA });
    if (eReserva) return json({ ok: false, error: `No se pudo registrar la comparación: ${eReserva.message}` }, 500);
    if (!prueba_grupo) {
      return json({ ok: false, error: `Ya se hicieron las ${COMPARACIONES_POR_DIA} comparaciones de modelos permitidas hoy.` }, 429);
    }
    const pares = await Promise.all([analizar(MODELO, true), analizar(alternativo, false)]);
    const resultados = [];
    for (const r of pares) {
      const { data: id, error } = await guardar(r, { prueba_grupo });
      resultados.push({
        modelo: r.modelo, id: id ?? null, ok: r.ok && !error, error: r.ok ? (error?.message ?? null) : r.error,
        tokens: r.costo ? tokensDe(r.costo) : null, costo_usd: r.costo?.costo_usd ?? null, costo_completo: r.costo?.completo ?? null,
      });
    }
    return json({ ok: true, semana_hasta, prueba: true, prueba_grupo, resultados });
  }

  const r = await analizar(MODELO, true);
  const { data: id, error: eGuardar } = await guardar(r);
  if (!r.ok) return json({ ok: false, semana_hasta, error: r.error }, 500);
  if (eGuardar) return json({ ok: false, error: `No se pudo guardar el análisis: ${eGuardar.message}` }, 500);
  return json({
    ok: true, semana_hasta, id, modelo: r.modelo, tokens: tokensDe(r.costo), costo_usd: r.costo.costo_usd,
    costo_completo: r.costo.completo, prueba,
  });
});

/**
 * Una consulta a la IA por streaming (finalMessage), con el plazo total de la función. El modelo de producción
 * va con respaldo automático (si se niega, la API reintenta sola con otro modelo: fallbacks «default»); el
 * modelo de prueba va solo, para comparar lo que él responde.
 */
async function consultar(ia: Anthropic, plazo: AbortSignal, o: {
  modelo: string; conRespaldo: boolean; sistema: string; esquema: unknown; mensaje: string; precios: Record<string, Precios>;
  consulta: string;
}): Promise<Respuesta> {
  const { modelo, consulta } = o;
  const de = consulta === 'soya' ? '' : ` (${consulta})`;
  const pedido = {
    model: modelo,
    max_tokens: MAX_TOKENS,
    output_config: { effort: 'medium', format: { type: 'json_schema', schema: o.esquema } },
    system: o.sistema,
    messages: [{ role: 'user', content: o.mensaje }],
  };
  // deno-lint-ignore no-explicit-any
  let respuesta: any;
  try {
    respuesta = o.conRespaldo
      ? await ia.beta.messages.stream(
        // deno-lint-ignore no-explicit-any
        { ...pedido, betas: ['server-side-fallback-2026-07-01'], fallbacks: 'default' } as any, { signal: plazo },
      ).finalMessage()
      // deno-lint-ignore no-explicit-any
      : await ia.messages.stream(pedido as any, { signal: plazo }).finalMessage();
  } catch (e) {
    if (plazo.aborted || e instanceof Anthropic.APIUserAbortError) {
      return { ok: false, modelo, error: `La IA no terminó a tiempo${de}: se cortó a los ${Math.round(PLAZO_IA_MS / 1000)} s.` };
    }
    if (e instanceof Anthropic.APIConnectionTimeoutError) return { ok: false, modelo, error: `La IA no respondió a tiempo${de}.` };
    if (e instanceof Anthropic.AuthenticationError) return { ok: false, modelo, error: 'La clave ANTHROPIC_API_KEY no es válida.' };
    if (e instanceof Anthropic.RateLimitError) {
      return { ok: false, modelo, error: `La IA está saturada o se alcanzó el límite de gasto${de}; se reintentará la próxima semana.` };
    }
    if (e instanceof Anthropic.APIError) return { ok: false, modelo, error: `La IA respondió con error ${e.status}${de}: ${e.message}` };
    return { ok: false, modelo, error: `No se pudo consultar a la IA${de}: ${mensaje(e)}` };
  }

  const usado = String(respuesta.model ?? modelo);
  const costo = costoEstimado(respuesta.usage as Uso, modelo, usado, o.precios, consulta);
  if (respuesta.stop_reason === 'refusal') return { ok: false, modelo: usado, error: `La IA no quiso responder esta consulta${de}.`, costo };
  if (respuesta.stop_reason === 'max_tokens') return { ok: false, modelo: usado, error: `La respuesta de la IA quedó cortada${de}.`, costo };
  // deno-lint-ignore no-explicit-any
  const texto = respuesta.content.filter((b: any) => b.type === 'text').map((b: any) => b.text).join('');
  try {
    return { ok: true, modelo: usado, crudo: JSON.parse(texto), costo };
  } catch (e) {
    return { ok: false, modelo: usado, error: `La respuesta de la IA no es JSON válido${de}: ${mensaje(e)}`, costo };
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

/** Nombre corto de la empresa (tabla empresa, Fase 0 B). Si no se puede leer, las instrucciones dicen «la empresa». */
async function nombreEmpresa(supabase: Cliente): Promise<string | null> {
  const { data } = await supabase.from('empresa').select('nombre_corto').maybeSingle();
  return typeof data?.nombre_corto === 'string' ? data.nombre_corto : null;
}
