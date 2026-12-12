// Lógica de «retencion-fotos» sin dependencias de Deno ni de npm, para poder probarla con Node
// (manejador.test.ts). index.ts solo la conecta con Deno.serve y el cliente de Supabase.

// deno-lint-ignore no-explicit-any
export type Dependencias = { env: (clave: string) => string | undefined; crearCliente: (url: string, clave: string, opciones?: any) => any };

const LOTE = 100;

export async function manejar(req: Request, deps: Dependencias): Promise<Response> {
  const url = deps.env('SUPABASE_URL');
  const clave = deps.env('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !clave) return json({ error: 'Falta la configuración del servidor.' }, 500);
  const supabase = deps.crearCliente(url, clave, { auth: { persistSession: false } });

  // Solo el trabajo programado (con la clave de Vault) puede ejecutarla.
  const { data: valida } = await supabase.rpc('clave_tarea_valida', { p_clave: req.headers.get('x-clave-tarea') ?? '' });
  if (valida !== true) return json({ error: 'No autorizado.' }, 401);

  let pruebas = 0;
  let archivos = 0;
  const errores: string[] = [];

  // Hasta 5 vueltas de 200 entregas por llamada (de sobra para ~50 entregas al mes).
  for (let vuelta = 0; vuelta < 5; vuelta++) {
    const { data, error } = await supabase.rpc('fotos_entrega_vencidas', { p_limite: 200 });
    if (error) {
      errores.push(error.message);
      break;
    }
    const filas = (data ?? []) as { prueba_id: string; ruta: string }[];
    if (filas.length === 0) break;

    // Una prueba se marca solo si TODAS sus fotos se borraron.
    const fallidas = new Set<string>();
    for (let i = 0; i < filas.length; i += LOTE) {
      const grupo = filas.slice(i, i + LOTE);
      const { error: errBorrar } = await supabase.storage.from('documentos').remove(grupo.map((f) => f.ruta));
      if (errBorrar) {
        errores.push(errBorrar.message);
        grupo.forEach((f) => fallidas.add(f.prueba_id));
      } else {
        archivos += grupo.length;
      }
    }
    const listas = [...new Set(filas.map((f) => f.prueba_id))].filter((id) => !fallidas.has(id));
    if (listas.length === 0) break;
    const { data: marcadas, error: errMarcar } = await supabase.rpc('marcar_fotos_borradas', { p_pruebas: listas });
    if (errMarcar) {
      errores.push(errMarcar.message);
      break;
    }
    pruebas += Number(marcadas ?? 0);
    if (fallidas.size > 0) break;
  }

  // Fotos de los avisos de demora: una foto por aviso.
  let demoras = 0;
  for (let vuelta = 0; vuelta < 5; vuelta++) {
    const { data, error } = await supabase.rpc('fotos_demora_vencidas', { p_limite: 200 });
    if (error) {
      if (!/fotos_demora_vencidas|PGRST202|42883/.test(`${error.code} ${error.message}`)) errores.push(error.message);
      break;
    }
    const filas = (data ?? []) as { evento_id: string; ruta: string }[];
    if (filas.length === 0) break;
    const listos: string[] = [];
    for (let i = 0; i < filas.length; i += LOTE) {
      const grupo = filas.slice(i, i + LOTE);
      const { error: errBorrar } = await supabase.storage.from('documentos').remove(grupo.map((f) => f.ruta));
      if (errBorrar) errores.push(errBorrar.message);
      else {
        archivos += grupo.length;
        listos.push(...grupo.map((f) => f.evento_id));
      }
    }
    if (listos.length === 0) break;
    const { data: marcadas, error: errMarcar } = await supabase.rpc('marcar_fotos_demora_borradas', { p_eventos: listos });
    if (errMarcar) {
      errores.push(errMarcar.message);
      break;
    }
    demoras += Number(marcadas ?? 0);
    if (listos.length < filas.length) break;
  }

  return json({ pruebas, demoras, archivos, errores }, errores.length ? 207 : 200);
}

function json(cuerpo: unknown, estado = 200) {
  return new Response(JSON.stringify(cuerpo), { status: estado, headers: { 'Content-Type': 'application/json' } });
}
