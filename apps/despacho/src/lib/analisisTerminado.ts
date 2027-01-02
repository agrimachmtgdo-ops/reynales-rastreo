import 'server-only';
import type { AptitudPedido, Liberacion, LimiteMuestra, MotivoRevision, MuestraLab, RequisitoLote } from '@/lib/analisis';
import { contextoAnalisis, nombresAnalisis } from '@/lib/analisisServidor';
import type { FichaLoteCalidad } from '@/lib/calidadOperativa';
import { cargarLoteParaEvaluar, type AnalisisVersion } from '@/lib/calidadOperativaServidor';
import { vigentes } from '@/lib/calidadOperativa';
import type { Parametro } from '@/lib/calidad';

export interface LoteLista { id: string; codigo: string; estado: string; producto: string; clase: string | null; plantilla_id: string; base: string; linea: 'harina' | 'leche'; fecha: string; kg: number; saldo: number; ubicacion: string | null; situacion: string; faltan: string[]; abiertas: number; operativas?: number }
export interface Fraccion { id: string; nombre: string; kg: number; ubicacion: string; acta: string; motivo: string; archivos: string[]; estado: string; creado_en?: string; falta: string[]; dictamen: { decision: string; motivo: string; usuario: string | null; en: string } | null }
export interface Evidencia { ficha: string | null; resultados: { nombre: string; etapa: string | null; momento: string; unidad: string | null; valor: number | boolean; minimo: number | null; maximo: number | null; aceptado: boolean | null; dictamen: string }[]; informes: string[]; pendientes: string[] }
export interface Dictamen { id: string; decision: string; motivo: string; version: string; kg: number; saldo_kg: number; usuario: string | null; en: string; fraccion: string | null; evidencia: Evidencia }
export interface Medicion { analisis_id: string | null; seleccion_id: string | null; referencia: string; temperatura_c: number | null; pesos: Record<string, number> | null; clase_declarada: string | null; clase_calculada: string | null; fundamento: string | null }
export interface FichaLote extends FichaLoteCalidad {
  huella: string; estado: string; saldo_kg: number; situacion: string; revision?: MotivoRevision[]; liberacion?: Liberacion | null; revision_impide?: boolean; requisitos: RequisitoLote[]; aptitud: AptitudPedido[]; planta: boolean; retencion: { motivo: string | null; en: string; usuario: string | null; automatico: boolean } | null; muestras: MuestraLab[]; fracciones: Fraccion[]; dictamenes: Dictamen[]; mediciones: Medicion[];
  certificado: { estado: string; falta: string[]; numero: string | null; vigente: string | null };
}
export interface Origen { id: string; codigo: string; clase: string; estado: string; producto: string; kg: number; recepcion_id: string | null; ticket: string | null; proveedor: string | null }
export interface DetalleLote {
  lote: LoteLista; presentacion: string; f: FichaLote; parametros: Parametro[]; etapas: boolean; planta: AnalisisVersion | null; versiones: AnalisisVersion[]; sueltas: { id: string; texto: string }[]; /** Sin control de proceso que se pueda comprobar: no hay muestra, o le falta turno, extrusora u hora de toma. */ proceso: string | null; origen: Origen[]; salidas: number | null; ficha: string | null;
}
export interface FilaDictamen { id: string; loteId: string; codigo: string; linea: string; titulo: string; motivo: string; en: string; usuario: string | null; automatico: boolean; kg: number | null; saldo: number | null; version: string | null; fraccion: string | null; evidencia: Evidencia | null; historico: boolean }
export interface DatosTerminado { lotes: LoteLista[]; detalle: DetalleLote | null; historial: FilaDictamen[] | null; nombres: Record<string, string>; noExiste: boolean }

const ESTADO: Record<string, string> = { en_produccion: 'En producción', en_analisis: 'En análisis', liberado: 'Liberado', retenido: 'Retenido', rechazado: 'Rechazado', en_reproceso: 'Reproceso' };
export const SITUACION = ESTADO;

export async function cargarTerminado(pedido: string | null, vista: string): Promise<DatosTerminado & { vista: string }> {
  const { supabase } = await contextoAnalisis();
  const [r, nombres] = await Promise.all([supabase.rpc('ana_lotes_terminado'), nombresAnalisis()]);
  // Un lote agotado no espera trabajo aquí: su pendiente documental sigue en Historial y en el expediente.
  const lotes = ((r.data ?? []) as LoteLista[]).filter((l) => l.saldo > 0 || l.id === pedido);
  const de = pedido ? lotes.find((l) => l.id === pedido) : undefined;
  const v = de && vista !== 'retenidos' ? de.linea : ['harina', 'leche', 'retenidos', 'historial'].includes(vista) ? vista : 'harina';
  if (v === 'historial' && !pedido) return { lotes, detalle: null, historial: await cargarDictamenes(), nombres, noExiste: false, vista: v };
  const enVista = lotes.filter((l) => (v === 'retenidos' ? l.estado === 'retenido' || l.abiertas > 0 : l.linea === v));
  const id = pedido ?? enVista[0]?.id ?? null;
  const detalle = id ? await cargarDetalle(id, de ?? lotes.find((l) => l.id === id) ?? null) : null;
  return { lotes, detalle, historial: null, nombres, noExiste: !!pedido && !detalle, vista: detalle && !de && pedido ? detalle.lote.linea : v };
}

function sinComprobar(harina: boolean, rojo: { turno_id: string | null; equipo_id: string | null; tomada_en: string | null }[], seleccion: number, silo: boolean): string | null {
  const malas = rojo.filter((r) => !r.turno_id || !r.equipo_id || !r.tomada_en).length;
  if (malas) return `${malas === 1 ? 'Una prueba' : `${malas} pruebas`} de rojo fenol sin turno, extrusora u hora de toma: no se puede comprobar`;
  return (harina ? rojo.length : seleccion) || silo ? null : 'No consta una muestra de proceso vinculada a este lote';
}

async function cargarDetalle(id: string, fila: LoteLista | null): Promise<DetalleLote | null> {
  const { supabase } = await contextoAnalisis();
  const [x, f, e, k] = await Promise.all([cargarLoteParaEvaluar(supabase, id), supabase.rpc('ana_lote', { p_lote: id }), supabase.rpc('ana_expediente', { p_lote: id }), supabase.from('lotes_producidos').select('saldo_kg, silo:silos(codigo)').eq('id', id).maybeSingle()]);
  if (!x || x === 'sin_modulo' || !f.data) return null;
  const ficha = f.data as FichaLote; const silo = (k.data as unknown as { silo: { codigo: string } | null } | null)?.silo?.codigo ?? null;
  const { data: v } = await supabase.from('ana_fichas').select('version').eq('producto_id', x.plantilla.id).eq('estado', 'vigente').maybeSingle();
  const lote: LoteLista = fila ?? { id, codigo: x.lote.codigo, estado: x.lote.estado, producto: x.lote.producto!.nombre, clase: x.lote.producto!.clase_tamano, plantilla_id: x.plantilla.id, base: x.plantilla.nombre, linea: x.plantilla.control_rojo_fenol ? 'harina' : 'leche', fecha: x.lote.fecha_produccion, kg: Number(x.lote.kg_producidos), saldo: Number(ficha.saldo_kg), ubicacion: silo ?? x.lote.nave, situacion: ficha.situacion, faltan: [], abiertas: ficha.abiertas };
  const mov = (e.data as { movimientos?: { tipo: string; kg: number }[]; origen?: Origen[] } | null) ?? {};
  return { lote, presentacion: x.lote.presentacion, f: ficha, parametros: x.parametros.filter((p) => p.activo), etapas: x.plantilla.muestreo_tres_etapas, planta: vigentes(x.analisis).find((a) => a.tipo === 'planta') ?? null, versiones: x.analisis, sueltas: x.sinVincular, proceso: sinComprobar(x.plantilla.control_rojo_fenol, vigentes(x.rojo), x.seleccion.length, ficha.origenes.length > 0), origen: mov.origen ?? [],
    salidas: mov.movimientos ? mov.movimientos.filter((m) => Number(m.kg) < 0 && !/^anulacion/.test(m.tipo)).reduce((s, m) => s - Number(m.kg), 0) : null, ficha: v ? `v${(v as { version: number }).version}` : null };
}

/** Decisiones de Calidad registradas, del más reciente al más antiguo, y lotes agotados que quedaron sin dictamen. */
async function cargarDictamenes(): Promise<FilaDictamen[]> {
  const { supabase } = await contextoAnalisis();
  const L = 'lote:lotes_producidos!inner(codigo, clase, kg_producidos, saldo_kg)';
  const [c, d, h] = await Promise.all([
    supabase.from('cambios_estado_lote').select(`id, lote_id, estado_nuevo, motivo, automatico, registrado_por, creado_en, ${L}`).eq('tipo', 'estado').eq('lote.clase', 'terminado').in('estado_nuevo', ['liberado', 'retenido', 'rechazado', 'en_reproceso', 'en_analisis']).order('creado_en', { ascending: false }).limit(300),
    supabase.from('ana_dictamenes').select(`id, lote_id, decision, motivo, version_lote, kg, saldo_kg, evidencia, cambio_id, registrado_por, creado_en, fraccion:ana_fracciones(nombre), ${L}`).order('creado_en', { ascending: false }).limit(300),
    supabase.rpc('ana_buscar_lotes', { p: { saldo: 'agotado', calidad: 'documental' } }),
  ]);
  type Lo = { codigo: string; kg_producidos: number; saldo_kg: number };
  const dic = (d.data ?? []) as unknown as { id: string; lote_id: string; decision: string; motivo: string; version_lote: string; kg: number; saldo_kg: number; evidencia: Evidencia; cambio_id: string | null; registrado_por: string | null; creado_en: string; fraccion: { nombre: string } | null; lote: Lo }[];
  const con = new Set(dic.map((x) => x.cambio_id).filter(Boolean));
  const { NOMBRE_DICTAMEN } = await import('@/lib/analisis');
  const cam = ((c.data ?? []) as unknown as { id: string; lote_id: string; estado_nuevo: string; motivo: string | null; automatico: boolean; registrado_por: string | null; creado_en: string; lote: Lo }[]).filter((x) => !con.has(x.id));
  return [
    ...dic.map((x): FilaDictamen => ({ id: x.id, loteId: x.lote_id, codigo: x.lote.codigo, linea: '', titulo: NOMBRE_DICTAMEN[x.decision] ?? x.decision, motivo: x.motivo, en: x.creado_en, usuario: x.registrado_por, automatico: false, kg: x.kg, saldo: x.saldo_kg, version: x.version_lote, fraccion: x.fraccion?.nombre ?? null, evidencia: x.evidencia, historico: false })),
    ...cam.map((x): FilaDictamen => ({ id: x.id, loteId: x.lote_id, codigo: x.lote.codigo, linea: '', titulo: ESTADO[x.estado_nuevo] ?? x.estado_nuevo, motivo: x.motivo ?? 'Sin motivo registrado', en: x.creado_en, usuario: x.registrado_por, automatico: x.automatico, kg: null, saldo: null, version: null, fraccion: null, evidencia: null, historico: false })),
    ...(((h.data as { lotes?: { id: string; codigo: string; fecha: string; kg: number; saldo: number; operativas?: number }[] } | null)?.lotes ?? []).map((x): FilaDictamen => ({ id: `h${x.id}`, loteId: x.id, codigo: x.codigo, linea: '', titulo: 'Pendiente documental histórico', motivo: `Saldo agotado con el dictamen abierto. Sin dictamen retroactivo.${x.operativas ? ` ${x.operativas === 1 ? 'Tiene 1 incidencia de despacho abierta' : `Tiene ${x.operativas} incidencias de despacho abiertas`}.` : ''}`, en: x.fecha, usuario: null, automatico: false, kg: x.kg, saldo: x.saldo, version: null, fraccion: null, evidencia: null, historico: true }))),
  ].sort((a, b) => b.en.localeCompare(a.en));
}
export type { LimiteMuestra };
