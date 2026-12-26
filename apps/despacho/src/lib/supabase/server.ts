import 'server-only';
import { AsyncLocalStorage } from 'node:async_hooks';
import { cache } from 'react';
import { cookies } from 'next/headers';
import { createServerClient } from '@supabase/ssr';
import { descargaControlada, puedeAbrir } from '@/lib/accesoPantallas';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { FUERA, fetchFicticio, usuarioFicticio } from './ficticio';
import { nuevasLecturas, vigilarLecturas, type Lecturas } from '@/lib/lecturas';

/** Lecturas fallidas de la página que se está armando (una por petición). La lee componentes/AvisoLectura. */
export const lecturasDeLaPagina = cache(nuevasLecturas);
/** ¿Falló alguna lectura de esta página? Para no afirmar «nada pendiente» o «al día» con datos incompletos. */
export const hayLecturasFallidas = () => lecturasDeLaPagina().codigos.length > 0;

const deLaDescarga = new AsyncLocalStorage<Lecturas>();

/**
 * Envuelve una descarga (Excel o PDF): si alguna de sus consultas no se pudo completar, no se entrega el archivo. Un
 * reporte al que le faltan filas por un corte se leería como «no hay saldos».
 * Antes de generarlo comprueba el permiso de su pantalla (lib/accesoPantallas): sin él responde 403, sin archivo.
 */
export function descarga<A extends unknown[]>(generar: (...args: A) => Promise<Response>): (...args: A) => Promise<Response> {
  return (...args) => {
    const lecturas = nuevasLecturas();
    return deLaDescarga.run(lecturas, async () => {
      const r = (await sinPermiso(args[0])) ?? (await generar(...args));
      if (lecturas.codigos.length === 0 || (!r.ok && r.status !== 403)) return r;
      return new Response(`No se generó el archivo porque parte de la información no se pudo leer. Vuelva a intentarlo; si se repite, avise al administrador con el código ${lecturas.codigos[0]}.`,
        { status: 503, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
    });
  };
}

async function sinPermiso(peticion: unknown): Promise<Response | null> {
  const ruta = peticion instanceof Request ? new URL(peticion.url).pathname : '';
  if (!descargaControlada(ruta)) return null;
  const { data: permisos } = await consultarPermisosYModulos();
  if (puedeAbrir(ruta, permisos)) return null;
  return new Response('No tiene permiso para descargar este archivo.', { status: 403, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
}

/** Cliente de Supabase para componentes de servidor y acciones (usa la sesión del usuario: aplica RLS). */
export async function crearClienteServidor() {
  const almacen = await cookies();
  const lecturas = deLaDescarga.getStore() ?? lecturasDeLaPagina();
  const cliente = createServerClient(
    'https://ficticio.invalid',
    'ficticio',
    {
      global: { fetch: vigilarLecturas(lecturas, fetchFicticio(almacen.get('modo')?.value)) },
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
  // Rama de prueba visual: sesión y base inventadas. «fuera» es un usuario que no está en el piloto.
  const yo = almacen.get('modo')?.value === 'fuera' ? FUERA : usuarioFicticio.claims.sub;
  cliente.auth.getClaims = (async () => ({ data: { claims: { ...usuarioFicticio.claims, sub: yo } }, error: null })) as never;
  cliente.auth.getUser = (async () => ({ data: { user: { id: yo, email: usuarioFicticio.claims.email } }, error: null })) as never;
  return cliente;
}
