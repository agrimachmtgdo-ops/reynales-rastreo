import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_RECEPCION, type Recepcion } from './recepciones';
import { METAS_RECEPCION_DEFECTO, filtrarEnMemoria, periodoAnterior, sumarDias, type FiltrosRecepcion, type MetasRecepcion } from './recepcionesReportes';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Recepciones del período con los filtros de la URL (anuladas incluidas: el cálculo las separa). */
export async function cargarRecepciones(supabase: Cliente, f: FiltrosRecepcion, rango?: { desde: string; hasta: string }): Promise<{ filas: Recepcion[]; error: string | null }> {
  const { desde, hasta } = rango ?? f;
  let q = supabase.from('recepciones_planta').select(SELECT_RECEPCION)
    .gte('fecha', `${desde}T00:00:00-04:00`).lt('fecha', `${sumarDias(hasta, 1)}T00:00:00-04:00`);
  if (f.proveedores.length) q = q.in('proveedor_id', f.proveedores);
  if (f.productos.length) q = q.in('producto_id', f.productos);
  if (f.silo) q = q.eq('silo_id', f.silo);
  if (f.placa) q = q.ilike('placa', `%${f.placa.replace(/[%_,()]/g, '')}%`);
  const { data, error } = await q.order('fecha').limit(10000);
  if (error) return { filas: [], error: error.message };
  return { filas: filtrarEnMemoria((data ?? []) as unknown as Recepcion[], f), error: null };
}

/** Período elegido y el anterior del mismo largo. */
export async function cargarConAnterior(supabase: Cliente, f: FiltrosRecepcion) {
  const [actual, anterior] = await Promise.all([cargarRecepciones(supabase, f), cargarRecepciones(supabase, f, periodoAnterior(f))]);
  return { filas: actual.filas, anteriores: anterior.filas, error: actual.error ?? anterior.error };
}

export interface OpcionesFiltro {
  proveedores: { id: string; nombre: string; codigo: string; zona: string | null }[];
  productos: { id: string; nombre: string; tipo: 'soya' | 'aditivo' }[];
  silos: { id: string; nombre: string }[];
  zonas: string[];
}

/** Listas para la barra de filtros: proveedores, productos de recepción (materia prima y aditivos) y silos. */
export async function opcionesFiltro(supabase: Cliente): Promise<OpcionesFiltro> {
  const [{ data: prov }, { data: prod }, { data: silos }] = await Promise.all([
    supabase.from('proveedores').select('id, nombre, codigo, zona').order('nombre').limit(2000),
    supabase.from('productos').select('id, nombre, tipo_material').in('tipo_material', ['materia_prima', 'aditivo']).order('nombre'),
    supabase.from('silos').select('id, codigo, nombre').order('codigo'),
  ]);
  const proveedores = ((prov ?? []) as { id: string; nombre: string; codigo: string; zona: string | null }[]);
  return {
    proveedores,
    productos: ((prod ?? []) as { id: string; nombre: string; tipo_material: string }[])
      .map((p) => ({ id: p.id, nombre: p.nombre, tipo: p.tipo_material === 'aditivo' ? 'aditivo' as const : 'soya' as const })),
    silos: ((silos ?? []) as { id: string; codigo: string; nombre: string | null }[]).map((s) => ({ id: s.id, nombre: s.nombre ? `${s.codigo} · ${s.nombre}` : s.codigo })),
    zonas: [...new Set(proveedores.map((p) => p.zona?.trim()).filter((z): z is string => !!z))].sort((a, b) => a.localeCompare(b, 'es')),
  };
}

/** Metas de recepción; si la base aún no tiene la función, usa las aprobadas (y lo indica). */
export async function cargarMetasRecepcion(supabase?: Cliente): Promise<{ metas: MetasRecepcion; editables: boolean }> {
  const cliente = supabase ?? (await crearClienteServidor());
  const { data, error } = await cliente.rpc('metas_recepcion');
  if (error || !data) return { metas: METAS_RECEPCION_DEFECTO, editables: false };
  const d = data as Partial<Record<keyof MetasRecepcion, number | string>>;
  const n = (k: keyof MetasRecepcion) => (d[k] == null || !Number.isFinite(Number(d[k])) ? METAS_RECEPCION_DEFECTO[k] : Number(d[k]));
  return { metas: { grado: n('grado'), rechazos_pct: n('rechazos_pct'), condicion_pct: n('condicion_pct'), planta_min: n('planta_min') }, editables: true };
}

/** Nombre del usuario que emite el PDF. */
export async function nombreUsuario(supabase: Cliente): Promise<string> {
  const { data: u } = await supabase.auth.getUser();
  if (!u.user) return '—';
  const { data } = await supabase.from('usuarios').select('nombre').eq('id', u.user.id).maybeSingle();
  return (data as { nombre: string | null } | null)?.nombre || u.user.email || '—';
}
