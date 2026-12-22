import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { libroXlsx } from '@/lib/xlsx';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { plantilla, type AperturaVista, type FilaSistema } from '@/lib/apertura';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/** F2 · Plantilla de saldos iniciales de una apertura, con lo que el sistema ya tiene al corte. */
async function generar(peticion: Request) {
  const id = new URL(peticion.url).searchParams.get('id') ?? '';
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('Elija la apertura.', { status: 400 });
  const supabase = await crearClienteServidor();
  const [ver, filas] = await Promise.all([supabase.rpc('fin_apertura_ver', { p_id: id }), supabase.rpc('fin_apertura_plantilla', { p_id: id })]);
  const error = ver.error ?? filas.error;
  if (error) return new Response(mensajeError(error), { status: error.code === '42501' ? 403 : 400 });
  const a = ver.data as AperturaVista;
  const libro = libroXlsx(plantilla((filas.data ?? []) as FilaSistema[], { planta: a.unidad, corte: a.corte }));
  return respuestaXlsx(libro, `apertura-financiera-${a.corte}.xlsx`);
}
export const GET = descarga(generar);
