import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { csvDatosCosto, respuestaCsv, type DatosCosto } from '@/lib/datosCosto';

export const dynamic = 'force-dynamic';

/** Etapa 2: CSV «Datos para el costo» de un turno. La base exige puede_ver_costo_planta (administración y gerencia). */
async function generar(_req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('turno_datos_costo', { p_turno: id });
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: error.code === '42501' ? 403 : 500 });
  const d = data as DatosCosto;
  const t = d.turnos[0];
  const titulo = t ? `${t.linea} · ${t.turno ?? ''} · ${t.fecha}` : 'Turno';
  return respuestaCsv(csvDatosCosto(d, titulo), `datos-costo-turno-${t?.fecha ?? id}.csv`);
}

export const GET = descarga(generar);
