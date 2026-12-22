import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { csvDatosCosto, respuestaCsv, type DatosCosto } from '@/lib/datosCosto';

export const dynamic = 'force-dynamic';

/** Etapa 2: CSV «Datos para el costo» de un lote (suma de los turnos que lo produjeron). La base exige puede_ver_costo_planta (administración y gerencia). */
async function generar(_req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('lote_datos_costo', { p_lote: id });
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: error.code === '42501' ? 403 : 500 });
  const d = data as DatosCosto;
  const codigo = d.lote?.codigo ?? id;
  return respuestaCsv(csvDatosCosto(d, `Lote ${codigo}`), `datos-costo-lote-${codigo.replace(/[^A-Za-z0-9.-]/g, '_')}.csv`);
}

export const GET = descarga(generar);
