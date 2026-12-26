import type { ConteoCorte } from '@/lib/confiabilidad';
import { detalleError } from '@/lib/errores';
import { empresaPublica } from '@/lib/empresa';
import { corteCampo } from '@/lib/inventarioCorte';
import { hojasConteo, type RegistrosConteo } from '@/lib/registrosConteo';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';

export const dynamic = 'force-dynamic';

/** Un conteo físico cerrado en Excel: comparación, registros tardíos, lo que falta contar y anotaciones. Solo lectura. */
async function generar(peticion: Request) {
  const id = new URL(peticion.url).searchParams.get('id') ?? '';
  if (!/^[0-9a-f-]{36}$/i.test(id)) return new Response('Elija el conteo.', { status: 400 });
  const supabase = await crearClienteServidor();
  // La segunda consulta también comprueba el permiso: quien solo cuenta recibe 403.
  const [{ data, error }, { data: registros, error: errorRegistros }] = await Promise.all([supabase.rpc('conteo_corte_ver', { p_conteo: id }), supabase.rpc('conteo_corte_registros', { p_conteo: id })]);
  const falla = error ?? errorRegistros;
  if (falla) return new Response(`No se pudo exportar: ${detalleError(falla)}`, { status: falla.code === '42501' ? 403 : 500 });
  const v = data as ConteoCorte;
  if (v.conteo?.estado !== 'cerrado') return new Response('El Excel se descarga cuando el conteo está cerrado: mientras se cuenta no se muestran los libros.', { status: 409 });
  if (!v.ve_libros) return new Response('No tiene acceso a la comparación.', { status: 403 });
  const libro = libroXlsx(hojasConteo(v, registros as RegistrosConteo, (await empresaPublica()).nombre_corto));
  return new Response(new Uint8Array(libro), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="conteo-fisico-${corteCampo(new Date(v.conteo.corte)).replace('T', '-').replace(':', '')}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}
export const GET = descarga(generar);
