import 'server-only';
import { faltanCriterios, type DefinicionFicha } from '@/lib/analisis';
import { contextoAnalisis, nombresAnalisis } from '@/lib/analisisServidor';

export interface VersionFicha { id: string; version: number; estado: 'borrador' | 'en_revision' | 'vigente' | 'historica'; origen: string; definicion: DefinicionFicha; revision: number; simulada_revision: number | null; simulacion: { en: string; resultado: { resultado: string }[] } | null; fuente: string | null; motivo: string | null; validada_por: string | null; validada_en: string | null; aprobada_por: string | null; aprobada_en: string | null; vigente_desde: string | null; vigente_hasta: string | null; creada_en: string }
export interface EventoFicha { ficha_id: string; accion: string; detalle: string | null; usuario_id: string | null; creado_en: string }
export interface ProductoFicha { id: string; nombre: string; codigo: string | null; terminado: boolean; clases: boolean; estado: string; /** Criterios que le faltan a la versión vigente. */ falta: number }
export interface Referencia { id: string; codigo: string; fecha: string; estado: string; valores: Record<string, number | boolean> }
export interface DatosFichas { productos: ProductoFicha[]; producto: ProductoFicha | null; versiones: VersionFicha[]; eventos: EventoFicha[]; referencia: Referencia | null; nombres: Record<string, string> }

/** Productos con ficha, la elegida con sus versiones y, como referencia para simular, el último lote dictaminado. */
export async function cargarFichas(pedido: string | null): Promise<DatosFichas> {
  const { supabase } = await contextoAnalisis();
  const [pr, fi, cl, nombres] = await Promise.all([
    supabase.from('productos').select('id, nombre, codigo, tipo_material').eq('activo', true).is('producto_base_id', null).in('tipo_material', ['terminado', 'materia_prima', 'aditivo']).order('nombre'),
    supabase.from('ana_fichas').select('producto_id, version, estado, definicion').in('estado', ['vigente', 'borrador', 'en_revision']), supabase.from('parametros_analisis').select('producto_id').eq('activo', true).not('clase_tamano', 'is', null), nombresAnalisis(),
  ]);
  const fichas = (fi.data ?? []) as { producto_id: string; version: number; estado: string; definicion: DefinicionFicha }[]; const clases = new Set(((cl.data ?? []) as { producto_id: string }[]).map((x) => x.producto_id));
  const productos = ((pr.data ?? []) as { id: string; nombre: string; codigo: string | null; tipo_material: string }[]).map((p): ProductoFicha => { const f = fichas.filter((x) => x.producto_id === p.id); const b = f.find((x) => x.estado !== 'vigente'); const v = f.find((x) => x.estado === 'vigente');
    return { id: p.id, nombre: p.nombre, codigo: p.codigo, terminado: p.tipo_material === 'terminado', clases: clases.has(p.id), estado: b ? (b.estado === 'borrador' ? 'Borrador' : 'En revisión') : v ? `v${v.version}` : 'Sin ficha', falta: v ? faltanCriterios(v.definicion).length : 0 }; })
    // Un terminado sin parámetros ni ficha no tiene nada que controlar todavía: queda al final.
    .sort((a, b) => Number(b.terminado) - Number(a.terminado) || Number(a.estado === 'Sin ficha') - Number(b.estado === 'Sin ficha'));
  const producto = productos.find((p) => p.id === pedido) ?? productos[0] ?? null;
  if (!producto) return { productos, producto, versiones: [], eventos: [], referencia: null, nombres };
  const v = ((await supabase.from('ana_fichas').select('*').eq('producto_id', producto.id).order('version', { ascending: false })).data ?? []) as VersionFicha[];
  const [ev, lo] = await Promise.all([v.length ? supabase.from('ana_fichas_eventos').select('ficha_id, accion, detalle, usuario_id, creado_en').in('ficha_id', v.map((x) => x.id)).order('creado_en', { ascending: false }).limit(200) : Promise.resolve({ data: [] }),
    producto.terminado ? supabase.from('lotes_producidos').select('id, codigo, fecha_produccion, estado, producto:productos!inner(id, producto_base_id), analisis:analisis_lote!inner(id)').or(`id.eq.${producto.id},producto_base_id.eq.${producto.id}`, { referencedTable: 'productos' }).eq('estado', 'liberado').order('fecha_produccion', { ascending: false }).limit(1) : Promise.resolve({ data: [] })]);
  const l = ((lo.data ?? []) as unknown as { id: string; codigo: string; fecha_produccion: string; estado: string }[])[0]; let ref: Referencia | null = null;
  if (l) { const { data } = await supabase.rpc('ana_certificado_ver', { p_lote: l.id }); const e = (data as { evaluacion?: { parametro_id: string; momento: string; valor: number | boolean | null }[] } | null)?.evaluacion ?? []; ref = { id: l.id, codigo: l.codigo, fecha: l.fecha_produccion, estado: l.estado, valores: Object.fromEntries(e.filter((x) => x.valor !== null).map((x) => [`${x.momento}:${x.parametro_id}`, x.valor!])) }; }
  return { productos, producto, versiones: v, eventos: (ev.data ?? []) as EventoFicha[], referencia: ref, nombres };
}
