// Ayudas SOLO para las pruebas de las funciones del servidor (no se publica: la carpeta empieza con «_»).
// Imitan lo mínimo del cliente de Supabase y de la red para probar el control de acceso sin conexión.

export type Llamada = { fn: string; args?: Record<string, unknown> };
type Resultado = { data?: unknown; error?: { message: string; code?: string } | null };
type Respuesta = Resultado | ((args?: Record<string, unknown>) => Resultado);

/** Cliente de Supabase falso: anota cada rpc, cada uso del almacenamiento y de las tablas. */
export function clienteFalso(rpc: Record<string, Respuesta> = {}, extra: {
  usuario?: { id: string } | null;
  tablas?: Record<string, unknown>;
  almacenamiento?: { remove?: Resultado; upload?: Resultado; createSignedUrl?: Resultado };
} = {}) {
  const llamadas: Llamada[] = [];
  const almacen: { accion: string; cubo: string; args: unknown[] }[] = [];
  const responder = (r: Respuesta | undefined, args?: Record<string, unknown>) => {
    const v = typeof r === 'function' ? r(args) : r;
    return { data: v?.data ?? null, error: v?.error ?? null };
  };
  return {
    llamadas,
    almacen,
    async rpc(fn: string, args?: Record<string, unknown>) {
      llamadas.push({ fn, args });
      return responder(rpc[fn], args);
    },
    storage: {
      from(cubo: string) {
        const anotar = (accion: string) => async (...args: unknown[]) => {
          almacen.push({ accion, cubo, args });
          return responder(extra.almacenamiento?.[accion as 'remove']);
        };
        return { remove: anotar('remove'), upload: anotar('upload'), createSignedUrl: anotar('createSignedUrl') };
      },
    },
    from(tabla: string) {
      llamadas.push({ fn: `tabla:${tabla}` });
      const fila = extra.tablas?.[tabla] ?? null;
      const consulta = {
        select: () => consulta, eq: () => consulta, in: () => consulta,
        maybeSingle: async () => ({ data: fila, error: null }),
        then: (ok: (v: unknown) => unknown) => ok({ data: Array.isArray(fila) ? fila : fila ? [fila] : [], error: null }),
      };
      return consulta;
    },
    auth: {
      async getUser(_jwt?: string) {
        return extra.usuario ? { data: { user: extra.usuario }, error: null } : { data: { user: null }, error: { message: 'sin sesión' } };
      },
    },
  };
}

export type ClienteFalso = ReturnType<typeof clienteFalso>;

/** Dependencias para manejar(): variables de entorno y un cliente por clave (servicio o pública). */
export function dependencias(env: Record<string, string>, clientes: { servicio: ClienteFalso; usuario?: ClienteFalso }) {
  const creados: { url: string; clave: string; opciones?: Record<string, unknown> }[] = [];
  return {
    creados,
    env: (k: string) => env[k],
    crearCliente: (url: string, clave: string, opciones?: Record<string, unknown>) => {
      creados.push({ url, clave, opciones });
      return clave === env.SUPABASE_SERVICE_ROLE_KEY ? clientes.servicio : (clientes.usuario ?? clienteFalso());
    },
  };
}

/** Reemplaza fetch mientras corre «prueba» y devuelve las direcciones pedidas. */
export async function conFetch<T>(
  responder: (url: string, init?: RequestInit) => Response | Promise<Response>,
  prueba: (pedidos: { url: string; init?: RequestInit }[]) => Promise<T>,
): Promise<T> {
  const original = globalThis.fetch;
  const pedidos: { url: string; init?: RequestInit }[] = [];
  globalThis.fetch = (async (entrada: string | URL | Request, init?: RequestInit) => {
    const url = typeof entrada === 'string' ? entrada : entrada instanceof URL ? entrada.href : entrada.url;
    pedidos.push({ url, init });
    return responder(url, init);
  }) as typeof fetch;
  try {
    return await prueba(pedidos);
  } finally {
    globalThis.fetch = original;
  }
}

/** Fetch que falla si alguien lo usa (para comprobar que sin permiso no se llama a servicios externos). */
export const fetchProhibido = (url: string): Response => {
  throw new Error(`No debía llamar a ${url}`);
};

export const CLAVE_TAREA = 'c'.repeat(64);
export const ENV_BASE = { SUPABASE_URL: 'https://ejemplo.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'clave-servicio', SUPABASE_ANON_KEY: 'clave-publica' };

/** Respuesta de clave_tarea_valida igual a la base: verdadero solo con la clave correcta. */
export const claveTarea = (args?: Record<string, unknown>) => ({ data: args?.p_clave === CLAVE_TAREA });

export async function leer(r: Response): Promise<Record<string, unknown>> {
  return JSON.parse(await r.text());
}
