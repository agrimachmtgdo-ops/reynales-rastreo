import { detalleError } from '@/lib/errores';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { SELECT_RECEPCION, type Recepcion } from './recepciones';

/** Select de los reportes: la recepción con quién autorizó, anuló y pesó la salida. */
export const SELECT_REPORTE = `${SELECT_RECEPCION}, autorizo:usuarios!recepciones_planta_decision_autoriza_fkey(nombre), anulo:usuarios!recepciones_planta_anulada_por_fkey(nombre), salio:usuarios!recepciones_planta_salida_por_fkey(nombre)`;
import { METAS_RECEPCION_DEFECTO, filtrarEnMemoria, periodoAnterior, sumarDias, type FiltrosRecepcion, type MetasRecepcion } from './recepcionesReportes';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Recepciones del período con los filtros de la URL (anuladas incluidas: el cálculo las separa). */
export async function cargarRecepciones(supabase: Cliente, f: FiltrosRecepcion, rango?: { desde: string; hasta: string }): Promise<{ filas: Recepcion[]; error: string | null }> {
  const { desde, hasta } = rango ?? f;
  let q = supabase.from('recepciones_planta').select(SELECT_REPORTE)
    .gte('fecha', `${desde}T00:00:00-04:00`).lt('fecha', `${sumarDias(hasta, 1)}T00:00:00-04:00`);
  if (f.proveedores.length) q = q.in('proveedor_id', f.proveedores);
  if (f.productos.length) q = q.in('producto_id', f.productos);
  if (f.silo) q = q.eq('silo_id', f.silo);
  if (f.placa) q = q.ilike('placa', `%${f.placa.replace(/[%_,()]/g, '')}%`);
  if (f.guia) q = q.eq('guia', f.guia);
  const { data, error } = await q.order('fecha').limit(10000);
  if (error) return { filas: [], error: detalleError(error) };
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
  /** Guías del período (con los proveedores y productos elegidos), la más reciente primero. */
  guias: { guia: string; detalle: string }[];
}

/** Listas para la barra de filtros: proveedores, productos de recepción (materia prima y aditivos), silos y guías del período. */
export async function opcionesFiltro(supabase: Cliente, f?: FiltrosRecepcion): Promise<OpcionesFiltro> {
  const [{ data: prov }, { data: prod }, { data: silos }, { data: guias }] = await Promise.all([
    supabase.from('proveedores').select('id, nombre, codigo, zona').order('nombre').limit(2000),
    supabase.from('productos').select('id, nombre, tipo_material').in('tipo_material', ['materia_prima', 'aditivo']).order('nombre'),
    supabase.from('silos').select('id, codigo, nombre').order('codigo'),
    f ? guiasDelPeriodo(supabase, f) : Promise.resolve({ data: [] }),
  ]);
  const proveedores = ((prov ?? []) as { id: string; nombre: string; codigo: string; zona: string | null }[]);
  return {
    proveedores,
    productos: ((prod ?? []) as { id: string; nombre: string; tipo_material: string }[])
      .map((p) => ({ id: p.id, nombre: p.nombre, tipo: p.tipo_material === 'aditivo' ? 'aditivo' as const : 'soya' as const })),
    silos: ((silos ?? []) as { id: string; codigo: string; nombre: string | null }[]).map((s) => ({ id: s.id, nombre: s.nombre ? `${s.codigo} · ${s.nombre}` : s.codigo })),
    zonas: [...new Set(proveedores.map((p) => p.zona?.trim()).filter((z): z is string => !!z))].sort((a, b) => a.localeCompare(b, 'es')),
    guias: listaGuias((guias ?? []) as { guia: string; placa: string | null; fecha: string }[]),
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

/** Aditivos que hoy esperan análisis (cuarentena), sin importar el período, y los liberados del período con sus días. */
export async function cuarentenaAditivos(supabase: Cliente, filas: Recepcion[], hoyIso = new Date().toISOString()) {
  const { data } = await supabase.from('recepciones_planta').select(SELECT_RECEPCION)
    .eq('tipo', 'aditivo').is('anulada_en', null).eq('estado', 'cerrada').order('fecha').limit(500);
  const espera = ((data ?? []) as unknown as Recepcion[])
    .filter((r) => r.lote && r.lote.estado !== 'liberado' && r.lote.estado !== 'rechazado')
    .map((r) => ({ r, dias: Math.max(0, Math.floor((Date.parse(hoyIso) - Date.parse(r.fecha)) / 86_400_000)) }));
  const liberados = filas.filter((r) => r.tipo === 'aditivo' && !r.anulada_en && r.lote_id && r.lote?.estado === 'liberado');
  let promedio: number | null = null;
  if (liberados.length) {
    const { data: cambios } = await supabase.from('cambios_estado_lote').select('lote_id, creado_en')
      .in('lote_id', liberados.map((r) => r.lote_id!)).eq('estado_nuevo', 'liberado').order('creado_en');
    const primera = new Map<string, string>();
    for (const c of (cambios ?? []) as { lote_id: string; creado_en: string }[]) if (!primera.has(c.lote_id)) primera.set(c.lote_id, c.creado_en);
    const dias = liberados.flatMap((r) => { const f = primera.get(r.lote_id!); return f ? [(Date.parse(f) - Date.parse(r.fecha)) / 86_400_000] : []; });
    promedio = dias.length ? Math.round((dias.reduce((a, b) => a + b, 0) / dias.length) * 10) / 10 : null;
  }
  const rechazados = filas.filter((r) => r.tipo === 'aditivo' && !r.anulada_en && (r.estado === 'rechazada' || r.lote?.estado === 'rechazado')).length;
  return { espera, liberados: liberados.length, promedioDias: promedio, rechazados };
}

/** Una entrada por guía (una guía puede cubrir varios camiones), con cuántos camiones y el último día. */
function listaGuias(filas: { guia: string; placa: string | null; fecha: string }[]): { guia: string; detalle: string }[] {
  const porGuia = new Map<string, { n: number; fecha: string }>();
  for (const r of filas) {
    const g = r.guia?.trim();
    if (!g) continue;
    const x = porGuia.get(g);
    if (x) x.n += 1; else porGuia.set(g, { n: 1, fecha: r.fecha });
  }
  return [...porGuia].map(([guia, x]) => {
    const dia = new Date(x.fecha).toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: '2-digit', year: 'numeric' });
    return { guia, detalle: `${x.n} ${x.n === 1 ? 'camión' : 'camiones'} · ${dia}` };
  });
}

/** Guías registradas en el período, con los proveedores y productos elegidos (máx. 500, la más reciente primero). */
async function guiasDelPeriodo(supabase: Cliente, f: FiltrosRecepcion) {
  let q = supabase.from('recepciones_planta').select('guia, placa, fecha').not('guia', 'is', null)
    .gte('fecha', `${f.desde}T00:00:00-04:00`).lt('fecha', `${sumarDias(f.hasta, 1)}T00:00:00-04:00`);
  if (f.proveedores.length) q = q.in('proveedor_id', f.proveedores);
  if (f.productos.length) q = q.in('producto_id', f.productos);
  const { data } = await q.order('fecha', { ascending: false }).limit(500);
  return { data: (data ?? []) as unknown as { guia: string; placa: string | null; fecha: string }[] };
}
