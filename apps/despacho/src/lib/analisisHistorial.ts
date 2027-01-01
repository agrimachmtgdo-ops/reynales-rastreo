import 'server-only';
import type { MuestraLab } from '@/lib/analisis';
import { contextoAnalisis, nombresAnalisis } from '@/lib/analisisServidor';
import type { FichaLote } from '@/lib/analisisTerminado';
import { cargarCertificados, cargarLoteParaEvaluar, type AnalisisVersion, type LoteParaEvaluar } from '@/lib/calidadOperativaServidor';

export interface LoteExpediente { id: string; codigo: string; estado: string; producto: string; fecha: string; kg: number; saldo: number; ubicacion: string | null; observaciones?: number }
export interface OrigenLote { id: string; codigo: string; clase: string; estado: string; producto: string; kg: number; recepcion_id: string | null; fecha: string | null; guia: string | null; placa: string | null; ticket: string | null; proveedor: string | null; decision: string | null }
export interface Destino { cliente: string | null; placa: string | null; documento: string; kg: number; unidades: number | null; primera: string; salida: string | null; viaje: boolean; estado_al_salir: string }
export interface Movimiento { id: string; tipo: string; motivo_tipo: string | null; kg: number; unidades: number | null; motivo: string | null; usuario: string | null; en: string }
export interface Incidencia { clave: string; titulo: string; area: string; bloque: number; detalle?: string | null; placa?: string | null; kg?: number; en?: string; tipo: string; id?: string; accion: string }
export interface Evento { en: string; usuario: string | null; que: string; detalle: string | null; bloque: number; kg: number | null }
export interface NotaLote { id: string; objeto: string; objeto_id: string; texto: string; usuario: string | null; en: string }
export interface Expediente { lote: LoteExpediente; origen: OrigenLote[]; silo: { id: string; codigo: string; estado: string; kg: number; saldo: number }[]; hermanos: { id: string; codigo: string; producto: string; kg: number }[]; movimientos: Movimiento[]; destinos: Destino[]; incidencias: Incidencia[]; notas: NotaLote[]; eventos: Evento[];
  calidad: { ficha: FichaLote; rojo: LoteParaEvaluar['rojo']; seleccion: LoteParaEvaluar['seleccion']; analisis: AnalisisVersion[]; muestras: MuestraLab[] } | null; certificados: Awaited<ReturnType<typeof cargarCertificados>> }
export interface FiltrosHistorial { q: string; producto: string; saldo: string; calidad: string; desde: string; hasta: string }
export interface DatosHistorial { lotes: LoteExpediente[]; mas: boolean; x: Expediente | null; productos: { id: string; nombre: string }[]; nombres: Record<string, string>; f: FiltrosHistorial; error: boolean }

/** Expedientes según los filtros y el elegido. Un lote de materia prima muestra los productos terminados que lo usaron. */
export async function cargarHistorialAnalisis(pedido: string | null, f: FiltrosHistorial): Promise<DatosHistorial> {
  const { supabase } = await contextoAnalisis();
  let q = f.q; let id = pedido; let directo: LoteExpediente | null = null;
  if (pedido) {
    const { data } = await supabase.from('lotes_producidos').select('id, codigo, clase, estado, fecha_produccion, kg_producidos, saldo_kg, nave, producto:productos(nombre), silo:silos(codigo)').eq('id', pedido).maybeSingle();
    const l = data as unknown as { id: string; codigo: string; clase: string; estado: string; fecha_produccion: string; kg_producidos: number; saldo_kg: number; nave: string | null; producto: { nombre: string } | null; silo: { codigo: string } | null } | null;
    if (l?.clase === 'terminado') directo = { id: l.id, codigo: l.codigo, estado: l.estado, producto: l.producto?.nombre ?? '', fecha: l.fecha_produccion, kg: Number(l.kg_producidos), saldo: Number(l.saldo_kg), ubicacion: l.silo?.codigo ?? l.nave };
    else { if (l) q = l.codigo; id = null; }
  }
  const [b, p, nombres] = await Promise.all([supabase.rpc('ana_buscar_lotes', { p: { ...f, q } }), supabase.from('productos').select('id, nombre').eq('activo', true).eq('tipo_material', 'terminado').is('producto_base_id', null).order('nombre'), nombresAnalisis()]);
  const r = (b.data ?? { mas: false, lotes: [] }) as { mas: boolean; lotes: LoteExpediente[] };
  const lote = directo ?? r.lotes[0] ?? null;
  const lotes = lote && !r.lotes.some((y) => y.id === lote.id) ? [lote, ...r.lotes] : r.lotes;
  return { lotes, mas: r.mas, x: lote ? await expediente(id && directo ? directo : lote) : null, productos: (p.data ?? []) as { id: string; nombre: string }[], nombres, f: { ...f, q }, error: !!b.error };
}

async function expediente(lote: LoteExpediente): Promise<Expediente | null> {
  const { supabase } = await contextoAnalisis();
  const [e, x, f, c] = await Promise.all([supabase.rpc('ana_expediente', { p_lote: lote.id }), cargarLoteParaEvaluar(supabase, lote.id), supabase.rpc('ana_lote', { p_lote: lote.id }), cargarCertificados(supabase, lote.id)]);
  if (!e.data) return null;
  const ficha = f.data as FichaLote | null;
  return { ...(e.data as Omit<Expediente, 'lote' | 'calidad' | 'certificados'>), lote, certificados: c, calidad: ficha && x && x !== 'sin_modulo' ? { ficha, rojo: x.rojo, seleccion: x.seleccion, analisis: x.analisis, muestras: ficha.muestras } : null };
}
