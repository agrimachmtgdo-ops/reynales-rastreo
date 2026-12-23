import { detalleError } from '@/lib/errores';
import { empresaPublica } from '@/lib/empresa';
import { corteCampo, hojasInventario, leerCorte, type InventarioCorte } from '@/lib/inventarioCorte';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';

export const dynamic = 'force-dynamic';

/** Conciliación de inventario en Excel, con corte por fecha y hora. Solo lectura. */
async function generar(peticion: Request) {
  const pedido = new URL(peticion.url).searchParams.get('corte');
  const elegido = leerCorte(pedido);
  if (pedido && !elegido) return new Response('Revise la fecha y la hora del corte.', { status: 400 });
  const ahora = new Date();
  // El minuto elegido entra completo; el minuto en curso, hasta este momento.
  const corte = elegido ? new Date(Math.min(elegido.getTime() + 59_999, Math.max(ahora.getTime(), elegido.getTime()))) : ahora;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('inventario_al_corte', { p_corte: corte.toISOString() });
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: error.code === '42501' ? 403 : 500 });
  const libro = libroXlsx(hojasInventario(data as InventarioCorte, (await empresaPublica()).nombre_corto));
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="conciliacion-inventario-${corteCampo(corte).replace('T', '-').replace(':', '')}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}
export const GET = descarga(generar);
