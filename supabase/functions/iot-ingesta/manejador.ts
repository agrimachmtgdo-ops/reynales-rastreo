// Lógica de «iot-ingesta» sin dependencias de Deno ni de npm, para poder probarla con Node
// (manejador.test.ts). index.ts solo la conecta con Deno.serve y el cliente de Supabase.

export type Dependencias = {
  env: (clave: string) => string | undefined;
  // deno-lint-ignore no-explicit-any
  crearCliente: (url: string, clave: string, opciones?: any) => any;
};

/** Tamaño máximo del cuerpo: 50 muestras caben de sobra en 64 KB. */
export const MAX_BYTES = 64 * 1024;

/**
 * Respuesta JSON. Toda respuesta lleva server_time (hora del servidor, ISO UTC) para que el ESP32 compare su reloj
 * (DS3231) y lo corrija: una muestra con más de 5 min de adelanto se rechaza como pasajera.
 */
function json(cuerpo: Record<string, unknown>, estado = 200): Response {
  return new Response(JSON.stringify({ ...cuerpo, server_time: new Date().toISOString() }),
    { status: estado, headers: { 'Content-Type': 'application/json' } });
}

/** Errores de la base → código HTTP. clave: 401 · inactivo: 403 · formato: 400 · frecuencia: 429 (más de 30 lotes por minuto). */
const ESTADO: Record<string, number> = { clave: 401, inactivo: 403, formato: 400, frecuencia: 429 };

export async function manejar(req: Request, deps: Dependencias): Promise<Response> {
  if (req.method !== 'POST') return json({ error: 'Use POST.' }, 405);
  const url = deps.env('SUPABASE_URL');
  const claveServicio = deps.env('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !claveServicio) return json({ error: 'Falta la configuración del servidor.' }, 500);

  const clave = req.headers.get('x-device-key') ?? '';
  if (clave.length < 16 || clave.length > 128) return json({ error: 'No autorizado.' }, 401);

  // El tamaño declarado se revisa antes de leer el cuerpo; el leído se mide en bytes, no en caracteres (auditoría 20-dic).
  const declarado = Number(req.headers.get('content-length') ?? 0);
  if (declarado > MAX_BYTES) return json({ error: 'Lote demasiado grande.' }, 413);
  const texto = await req.text();
  if (new TextEncoder().encode(texto).length > MAX_BYTES) return json({ error: 'Lote demasiado grande.' }, 413);
  let lote: unknown;
  try {
    lote = JSON.parse(texto);
  } catch {
    return json({ error: 'El cuerpo no es JSON.' }, 400);
  }
  const device = typeof (lote as { device?: unknown })?.device === 'string' ? (lote as { device: string }).device : '';
  if (!device) return json({ error: 'Falta device.' }, 400);

  const servicio = deps.crearCliente(url, claveServicio, { auth: { persistSession: false } });
  const { data, error } = await servicio.rpc('iot_recibir_lote', { p_codigo: device, p_clave: clave, p_lote: lote });
  if (error) return json({ error: 'No se pudo guardar el lote.' }, 500);
  const r = (data ?? {}) as { error?: string; mensaje?: string };
  if (r.error) return json({ error: r.mensaje ?? r.error }, ESTADO[r.error] ?? 400);
  // El ESP32 borra de su respaldo los message_id de «aceptados» y «repetidos»; reintenta solo los demás.
  return json(r, 200);
}
