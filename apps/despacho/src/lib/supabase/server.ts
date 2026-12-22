import 'server-only';
import { AsyncLocalStorage } from 'node:async_hooks';
import { cache } from 'react';
import { cookies } from 'next/headers';
import { createServerClient } from '@supabase/ssr';
import { nuevasLecturas, vigilarLecturas, type Lecturas } from '@/lib/lecturas';

/** Lecturas fallidas de la página que se está armando (una por petición). La lee componentes/AvisoLectura. */
export const lecturasDeLaPagina = cache(nuevasLecturas);
/** ¿Falló alguna lectura de esta página? Para no afirmar «nada pendiente» o «al día» con datos incompletos. */
export const hayLecturasFallidas = () => lecturasDeLaPagina().codigos.length > 0;

const deLaDescarga = new AsyncLocalStorage<Lecturas>();

/**
 * Envuelve una descarga (Excel o PDF): si alguna de sus consultas no se pudo completar, no se entrega el archivo. Un
 * reporte al que le faltan filas por un corte se leería como «no hay saldos».
 */
export function descarga<A extends unknown[]>(generar: (...args: A) => Promise<Response>): (...args: A) => Promise<Response> {
  return (...args) => {
    const lecturas = nuevasLecturas();
    return deLaDescarga.run(lecturas, async () => {
      const r = await generar(...args);
      if (!r.ok || lecturas.codigos.length === 0) return r;
      return new Response(`No se generó el archivo porque parte de la información no se pudo leer. Vuelva a intentarlo; si se repite, avise al administrador con el código ${lecturas.codigos[0]}.`,
        { status: 503, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
    });
  };
}

/** Cliente de Supabase para componentes de servidor y acciones (usa la sesión del usuario: aplica RLS). */
export async function crearClienteServidor() {
  const almacen = await cookies();
  const lecturas = deLaDescarga.getStore() ?? lecturasDeLaPagina();
  return createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      global: { fetch: vigilarLecturas(lecturas) },
      cookies: {
        getAll: () => almacen.getAll(),
        setAll: (lista) => {
          try {
            lista.forEach(({ name, value, options }) => almacen.set(name, value, options));
          } catch {
            // En componentes de servidor no se pueden escribir cookies; el proxy las renueva.
          }
        },
      },
    },
  );
}
