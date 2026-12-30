import { hoyLaPaz } from '@/lib/cotizaciones';
import { leerCotizaciones, listaCotizaciones } from '@/lib/cotizacionesLista';
import { empresaPublica } from '@/lib/empresa';
import { mensajeLectura } from '@/lib/errores';
import { libroCotizaciones } from '@/lib/listasExportar';
import { nombresComerciales } from '@/lib/pedidosServidor';
import { consultarPermisos } from '@/lib/permisosServidor';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** Lista de cotizaciones en Excel: lo que da el filtro de la pantalla, completo. Solo quien ve precios, igual que la pantalla. */
async function generar(peticion: Request) {
  const sp = new URL(peticion.url).searchParams;
  const filtros = { ver: sp.get('ver') ?? undefined, q: sp.get('q') ?? undefined, comercial: sp.get('comercial') ?? undefined };
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) return new Response('Las cotizaciones solo las ven administración, gerencia y comercial.', { status: 403 });
  const [{ filas, error, codigo }, comerciales] = await Promise.all([leerCotizaciones(supabase, true), nombresComerciales()]);
  if (error) return new Response(mensajeLectura('las cotizaciones', { code: codigo, message: error }), { status: 500 });
  const hoy = hoyLaPaz();
  const libro = libroCotizaciones({ empresa: (await empresaPublica()).nombre_corto, emitido: new Date(), hoy, filtros, comerciales, lista: listaCotizaciones(filas, filtros, hoy) });
  return respuestaXlsx(libro, `cotizaciones-${hoy}.xlsx`);
}

export const GET = descarga(generar);
