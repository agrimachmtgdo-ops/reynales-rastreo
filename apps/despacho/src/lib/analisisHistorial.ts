import 'server-only';
import type { CategoriaIncidencia, METODO_CONSUMO, MuestraLab } from '@/lib/analisis';
import type { PeriodoFormula } from '@/lib/lineaContinua';
import { contextoAnalisis, nombresAnalisis } from '@/lib/analisisServidor';
import type { FichaLote } from '@/lib/analisisTerminado';
import { cargarCertificados, cargarLoteParaEvaluar, type AnalisisVersion, type LoteParaEvaluar } from '@/lib/calidadOperativaServidor';

export interface LoteExpediente { id: string; codigo: string; estado: string; producto: string; fecha: string; kg: number; saldo: number; ubicacion: string | null; observaciones?: number; operativas?: number }
/** Qué se decidió al ingresar una compra, dónde quedó registrado y quién lo decidió. La misma lectura de Recepción. */
export interface Ingreso { recepcion_id: string; texto: string; registrado: string; fuente: string | null; en: string | null; usuario: string | null; motivo: string | null; revisar: string | null; evidencias: { fuente: string; texto: string; en: string; usuario: string | null; motivo: string | null }[] }
/** Turno que generó un subproducto propio y el control que Calidad le hizo. */
export interface Generador { vinculo: boolean; linea: string | null; fecha: string | null; turno: string | null; generado_kg: number; saldo_kg: number; reutilizado_kg: number; lotes: { id: string; codigo: string }[]; control: { decision: 'apto' | 'no_apto'; nota: string | null; en: string; usuario: string | null } | null }
export type TipoOrigen = 'externo' | 'silo' | 'subproducto' | 'reproceso' | 'inventario' | 'sin_vinculo';
export interface OrigenLote { id: string; codigo: string; clase: string; estado: string; producto: string; kg: number; recepcion_id: string | null; fecha: string | null; guia: string | null; placa: string | null; ticket: string | null; proveedor: string | null; decision: string | null; tipo: TipoOrigen; recepciones: number | null; ingreso: Ingreso | null; generador: Generador | null }
export interface Consumo { producto: string; kg: number; metodo: keyof typeof METODO_CONSUMO; fuente: string; fundamento: string | null; ocurrido_en: string | null; registrado_en: string; registrado_por: string | null; lotes: { id: string; codigo: string; kg: number }[] }
/** Una jornada o un turno: el consumo es de todos sus productos y aparece una sola vez. */
export interface Jornada { jornada: boolean; estado: string | null; turnos: { id: string; nombre: string | null; linea: string; fecha: string; estado: string }[]; consumo_kg: number; producto_kg: number; subproducto_kg: number; no_explicada_kg: number | null; consumos: Consumo[]; productos: { id: string; codigo: string; producto: string; kg: number; estimado: boolean; en: string | null }[]; subproductos: { motivo: string; destino: string | null; clasificacion: string | null; id: string | null; codigo: string | null; kg: number }[]; formulas: PeriodoFormula[] }
/** Un despacho con cada hecho por separado: descuento, cierre de carga, puerta, viaje y entrega. */
export interface Destino { clave: string; asignacion_id: string | null; nota_venta_id: string | null; cliente: string | null; placa: string | null; documento: string; kg: number; unidades: number | null; cargado_kg: number; devuelto_kg: number; movimientos: number; primera: string; ultima: string | null; cierre_carga: string | null; salida: string | null; autorizada: boolean | null; irregular: number | null; irregular_estado: string | null; efectiva: string | null; fuente: string | null; registrada_en: string | null; /** Lo que Portería tiene por marcar; «anterior» terminó antes de que Portería marcara salidas. */ pendiente: 'puerta' | 'nota' | 'anterior' | null; viaje: boolean; viaje_desde: string | null; entregado: string | null; estado_al_cargar: string; estado_al_salir: string | null; liberado_despues: string | null }
export interface Movimiento { id: string; tipo: string; motivo_tipo: string | null; kg: number; unidades: number | null; motivo: string | null; usuario: string | null; en: string }
/** Dos envasados del mismo silo que coinciden en horario. No prueba un duplicado. */
export interface Cruce { silo: string; desde: string; hasta: string; registrado_en: string; unidades: number | null; responsable: string | null; otro_desde: string; otro_hasta: string; otro_registrado_en: string; otro_unidades: number | null; otro_tipo: 'registrado' | 'abierto' | 'terminado_sin_registrar'; mismo_responsable: boolean; solo_registro: boolean; mismos_datos: boolean; lotes: string[] }
export interface Incidencia { clave: string; titulo: string; area: string; bloque: number; categoria?: CategoriaIncidencia; detalle?: string | null; placa?: string | null; kg?: number; en?: string; despues?: string | null; tipo: string; id?: string; lote_id?: string; lote?: string; cruce?: Cruce; accion: string }
export interface Antecedente { titulo: string; detalle: string | null; en: string; usuario: string | null }
export interface Evento { en: string; usuario: string | null; que: string; detalle: string | null; bloque: number; kg: number | null }
export interface NotaLote { id: string; objeto: string; objeto_id: string; texto: string; usuario: string | null; en: string }
export interface Expediente { lote: LoteExpediente; origen: OrigenLote[]; silo: { id: string; codigo: string; estado: string; kg: number; saldo: number }[]; hermanos: { id: string; codigo: string; producto: string; kg: number }[]; jornadas: Jornada[]; situacion: { situacion: string; faltan: string[] } | null; antecedentes: Antecedente[]; movimientos: Movimiento[]; destinos: Destino[]; incidencias: Incidencia[]; notas: NotaLote[]; eventos: Evento[];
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
  const d = e.data as Omit<Expediente, 'lote' | 'calidad' | 'certificados'>;
  return { ...d, jornadas: d.jornadas ?? [], antecedentes: d.antecedentes ?? [], situacion: d.situacion ?? null, lote, certificados: c, calidad: ficha && x && x !== 'sin_modulo' ? { ficha, rojo: x.rojo, seleccion: x.seleccion, analisis: x.analisis, muestras: ficha.muestras } : null };
}
