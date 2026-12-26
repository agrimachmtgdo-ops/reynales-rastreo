import 'server-only';
import { nombreAutor } from '@/lib/despachosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { crearClienteServidor } from '@/lib/supabase/server';
import { capitulos, capitulosDe, encabezado, partesDe, type Capitulo } from './informe';
import { accesoPanel, leerPanel } from './panelServidor';
import { leerPeriodo } from './periodo';
import { decisionesDe } from './vistas';

/** Lo que usan el Excel y el PDF: el mismo permiso, el mismo período y las mismas lecturas que la pantalla. */
export async function datosInforme(url: string): Promise<{ ok: false; respuesta: Response } | { ok: true; capitulos: Capitulo[]; cabecera: string[]; autor: string; emitido: string; archivo: string }> {
  const q = new URL(url).searchParams, supabase = await crearClienteServidor(), { data: permisos } = await consultarPermisosYModulos(supabase);
  const acceso = await accesoPanel(supabase, permisos);
  if (!acceso) return { ok: false, respuesta: new Response('Sin acceso al panel gerencial.', { status: 403, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } }) };
  const hoy = hoyBolivia(), de = (k: string) => q.get(k) ?? undefined, p = leerPeriodo({ periodo: de('periodo'), desde: de('desde'), hasta: de('hasta'), comparar: de('comparar') }, hoy), vs = capitulosDe(q.get('vista') ?? 'todo');
  const [d, autor, { data: empresa }] = await Promise.all([leerPanel(supabase, acceso, p, hoy, partesDe(vs)), nombreAutor(supabase), supabase.from('empresa').select('ciudad').maybeSingle()]);
  const planta = (empresa as { ciudad: string | null } | null)?.ciudad?.split(',')[0]?.trim() || 'Planta', emitido = fechaHoraBo(d.leido);
  return { ok: true, capitulos: capitulos(vs, d, decisionesDe(d).slice(0, 20)), cabecera: encabezado(planta, p, emitido, autor), autor, emitido, archivo: `panel-${vs.length === 1 ? vs[0] : 'completo'}-${p.desde}-al-${p.hasta}` };
}
