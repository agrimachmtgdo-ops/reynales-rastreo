import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { csvDatosCosto, respuestaCsv, type DatosCosto } from '@/lib/datosCosto';

export const dynamic = 'force-dynamic';

/** Etapa 2: CSV «Datos para el costo» de un turno. La base exige puede_ver_costo_planta (administración y gerencia). */
async function generar(_req: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: his }] = await Promise.all([supabase.rpc('turno_datos_costo', { p_turno: id }), supabase.rpc('his_ext_por_declarar')]);
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: error.code === '42501' ? 403 : 500 });
  const d = data as DatosCosto;
  const t = d.turnos[0];
  const titulo = t ? `${t.linea} · ${t.turno ?? ''} · ${t.fecha}` : 'Turno';
  const falta = (Array.isArray(his) ? his as { turno_id: string; pendiente_kg: number }[] : []).find((x) => x.turno_id === id);
  return respuestaCsv(csvDatosCosto(d, titulo, Number(falta?.pendiente_kg ?? 0)), `datos-costo-turno-${t?.fecha ?? id}.csv`);
}

export const GET = descarga(generar);
