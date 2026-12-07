// Función de Supabase «tipo-cambio-bcb» (módulo Tipo de cambio, T1).
//
// Lee la página del tipo de cambio oficial (TCO) del BCB y guarda los días nuevos con
// registrar_tipo_cambio_bcb() (migración 20270321000100_tipo_cambio_bcb.sql). Si falla,
// lo anota con registrar_lectura_tc_fallida() para que el panel muestre el aviso.
//
// La llama pg_cron a las 19:00, 22:00 y 07:00 de La Paz con la cabecera x-clave-tarea
// (clave de Vault, como retencion-fotos). El administrador también puede llamarla desde
// el panel con su sesión («Leer ahora»).
//
// Salida (JSON): { ok, valor, vigencia, corte, dias, nuevos, actualizados, revision, manuales_distintos } o { ok:false, error }
import { createClient } from 'npm:@supabase/supabase-js@2.49.4';
import { decodificar, leerPagina, URL_TCO } from './lector.ts';

Deno.serve(async (req) => {
  const url = Deno.env.get('SUPABASE_URL');
  const clave = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ ok: false, error: 'Falta la configuración del servidor.' }, 500);
  const supabase = createClient(url, clave, { auth: { persistSession: false } });

  if (!(await autorizado(req, supabase, url))) return json({ ok: false, error: 'No autorizado.' }, 401);

  let html: string;
  try {
    const r = await fetch(URL_TCO, {
      headers: { 'User-Agent': 'Mozilla/5.0 (compatible; reynales-tipo-cambio/1.0)' },
      signal: AbortSignal.timeout(30000),
    });
    if (!r.ok) throw new Error(`La web del BCB respondió ${r.status}.`);
    html = decodificar(new Uint8Array(await r.arrayBuffer()));
  } catch (e) {
    return await fallo(supabase, `No se pudo abrir la web del BCB: ${mensaje(e)}`);
  }

  let lectura;
  try {
    lectura = leerPagina(html);
  } catch (e) {
    return await fallo(supabase, mensaje(e));
  }

  const { data, error } = await supabase.rpc('registrar_tipo_cambio_bcb', {
    p_dias: lectura.dias,
    p_vigencia: lectura.vigencia,
    p_corte: lectura.corte,
    p_valor: lectura.valor,
  });
  if (error) return await fallo(supabase, `No se pudo guardar: ${error.message}`);
  return json({ ok: true, valor: lectura.valor, vigencia: lectura.vigencia, corte: lectura.corte, dias: lectura.dias.length, ...(data as object) });
});

// La tarea programada (clave de Vault) o un administrador con sesión.
// deno-lint-ignore no-explicit-any
async function autorizado(req: Request, supabase: any, url: string): Promise<boolean> {
  const claveTarea = req.headers.get('x-clave-tarea');
  if (claveTarea) {
    const { data } = await supabase.rpc('clave_tarea_valida', { p_clave: claveTarea });
    return data === true;
  }
  const sesion = req.headers.get('Authorization');
  const publica = Deno.env.get('SUPABASE_ANON_KEY');
  if (!sesion || !publica) return false;
  const usuario = createClient(url, publica, { auth: { persistSession: false }, global: { headers: { Authorization: sesion } } });
  const { data } = await usuario.rpc('es_administrador');
  return data === true;
}

// deno-lint-ignore no-explicit-any
async function fallo(supabase: any, texto: string) {
  await supabase.rpc('registrar_lectura_tc_fallida', { p_mensaje: texto });
  return json({ ok: false, error: texto }, 502);
}

function mensaje(e: unknown) {
  return e instanceof Error ? e.message : String(e);
}

function json(cuerpo: unknown, estado = 200) {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
