import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';
import { empresaPublica } from '@/lib/empresa';
import { hojasCierre, type MesCierre } from '@/lib/erpCierre';

export const dynamic = 'force-dynamic';

/** ERP › Cierre mensual: paquete de la contadora en Excel. Antes de la segunda firma sale marcado como borrador. */
async function generar(peticion: Request) {
  const mes = new URL(peticion.url).searchParams.get('mes') ?? '';
  if (!/^\d{4}-\d{2}-01$/.test(mes)) return new Response('Elija el mes.', { status: 400 });
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('erp_cierre_ver', { p_mes: mes });
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: 403 });
  const m = data as MesCierre;
  if (!m.paquete) return new Response('Ese mes no tiene paquete.', { status: 404 });
  const cerrado = m.estado === 'cerrado';
  return new Response(new Uint8Array(libroXlsx(hojasCierre(m.paquete, (await empresaPublica()).nombre_corto, cerrado))), {
    headers: {
      'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'Content-Disposition': `attachment; filename="cierre-${mes.slice(0, 7)}${cerrado ? '' : '-borrador'}.xlsx"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
