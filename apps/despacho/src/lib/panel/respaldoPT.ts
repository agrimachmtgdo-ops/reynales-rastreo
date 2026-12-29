import type { OrigenPT } from './almacen.ts';

/** Panel gerencial · Qué respalda despachar un lote (01.03-C). Lee lo que registraron Calidad, Almacenes y Despacho: no libera, no acepta y no bloquea nada. */
export type Respaldo = 'propio' | 'anterior' | 'aceptado' | 'por-aceptar' | 'origen-sin' | 'ninguno' | 'sin-leer';
/** `falta` es lo que impide dar el lote por comprobado. */
export const RESPALDO: Record<Respaldo, { texto: string; falta: string | null }> = {
  propio: { texto: 'Análisis propio, posterior al último ingreso', falta: null },
  anterior: { texto: 'Análisis propio, sin comprobar que cubra el último ingreso', falta: 'análisis posterior al último ingreso' },
  aceptado: { texto: 'Análisis de origen, aceptado por Calidad', falta: null },
  'por-aceptar': { texto: 'Análisis de origen trazable, sin aceptación de Calidad', falta: 'que Calidad acepte el análisis de origen' },
  'origen-sin': { texto: 'Origen conocido, sin un análisis que cubra su último ingreso', falta: 'análisis del lote o de su origen' },
  ninguno: { texto: 'Sin análisis propio ni de origen', falta: 'análisis del lote' },
  'sin-leer': { texto: 'No se pudo leer', falta: 'leer los análisis' },
};
export const ORDEN_RESPALDO = Object.keys(RESPALDO) as Respaldo[];
/** Un análisis de origen no es propio: vale solo con su cadena completa, vigente, y la aceptación expresa de Calidad. */
export function respaldoDe(l: { /** null: no se leyeron. */ hayAnalisis: boolean | null; /** null: no se sabe. */ alDia: boolean | null }, origenes: OrigenPT[] | null): Respaldo {
  if (l.hayAnalisis === null) return 'sin-leer';
  if (l.hayAnalisis) return l.alDia ? 'propio' : 'anterior';
  if (!origenes) return 'sin-leer';
  if (!origenes.length) return 'ninguno';
  if (!origenes.every((o) => o.analisis && o.entrada && Date.parse(o.analisis) >= Date.parse(o.entrada))) return 'origen-sin';
  return origenes.every((o) => o.aceptado === true) ? 'aceptado' : 'por-aceptar';
}

export interface Requisito { documento: string; alcance: string; pais: string | null; cliente_id: string | null; requerido: boolean }
/** Documentos que ese envío lleva al salir de fábrica: la misma regla del expediente de la misión. */
export function exigidos(rs: Requisito[], x: { cliente: string | null; pais: string | null }): string[] {
  const pais = x.pais ?? 'BO', no = new Set(rs.filter((r) => !r.requerido && r.alcance === 'cliente' && r.cliente_id === x.cliente).map((r) => r.documento));
  return [...new Set(rs.filter((r) => r.requerido && (r.alcance === 'todos' || (r.alcance === 'internacional' && pais !== 'BO') || (r.alcance === 'pais' && r.pais === pais) || (r.alcance === 'cliente' && r.cliente_id === x.cliente))).map((r) => r.documento))].filter((d) => !no.has(d)).sort();
}
export interface CamionPT { id: string; tramo: number | null; etapa: string; /** Salida que marcó Portería. */ salida_porteria?: string | null; kg_lotes: number | null; peso_bruto_kg: number | null; tara_kg: number | null; toneladas_cargadas: number | null }
export interface MisionPT { etapa: string; asignaciones: CamionPT[] | null; documentos: { tipo: string; etiqueta: string | null; asignacion_id: string | null; reemplazado_por: string | null }[] | null }
const n = (x: unknown) => Number(x) || 0, deFabrica = (m: MisionPT) => (m.asignaciones ?? []).filter((a) => (a.tramo ?? 1) === 1 && a.etapa !== 'cancelado');
/** Kilos que subió un camión, con la misma prioridad del módulo de existencias. null: todavía no cargó. */
const cargo = (a: CamionPT): number | null => (a.kg_lotes !== null ? n(a.kg_lotes) : a.peso_bruto_kg !== null && a.tara_kg !== null ? n(a.peso_bruto_kg) - n(a.tara_kg) : a.etapa !== 'programado' ? n(a.toneladas_cargadas) * 1000 : null);
export const cargadoDe = (ms: MisionPT[]): number => ms.flatMap(deFabrica).reduce((s, a) => s + (cargo(a) ?? 0), 0);
/** El camión ya dejó la planta: lo marcó Portería o el viaje está en ruta. Estar cargado no es haber salido. */
export const salio = (a: Pick<CamionPT, 'etapa' | 'salida_porteria'>) => !!a.salida_porteria || ['en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'].includes(a.etapa);
type DocPT = NonNullable<MisionPT['documentos']>[number];
const vigentes = (ds: DocPT[] | null) => (ds ?? []).filter((d) => !d.reemplazado_por).map((d) => ({ d: d.tipo === 'otro' && d.etiqueta ? d.etiqueta : d.tipo, a: d.asignacion_id }));
/** Los documentos de un camión: los suyos y los de toda su misión. */
export const documentosDeCamion = (ds: DocPT[] | null, camion: string): string[] => [...new Set(vigentes(ds).filter((x) => !x.a || x.a === camion).map((x) => x.d))].sort();
/** Los documentos que ya tienen todos los camiones de esa entrega que no salieron, también los cargados. Sin una misión abierta no hay ninguno. */
export function documentosDe(ms: MisionPT[]): string[] {
  const abiertas = ms.filter((m) => m.etapa !== 'cancelado').map((m) => ({ m, por: deFabrica(m).filter((a) => !salio(a)) })).filter(({ m, por }) => por.length || !deFabrica(m).length); if (!abiertas.length) return [];
  const ds = abiertas.flatMap(({ m, por }) => (por.length ? por.map((a) => new Set(documentosDeCamion(m.documentos, a.id))) : [new Set(vigentes(m.documentos).filter((x) => !x.a).map((x) => x.d))]));
  return [...ds[0]!].filter((q) => ds.every((s) => s.has(q))).sort();
}
/** Los que se piden al salir de fábrica, como los nombra el módulo de documentos. */
const DOC: Record<string, string> = { factura: 'factura', dex: 'DEX', guia: 'guía', lista_empaque: 'lista de empaque', certificado_origen: 'certificado de origen', fitosanitario: 'certificado fitosanitario', certificado_analisis: 'certificado de análisis', ticket_balanza: 'ticket de balanza' };
export const nombreDoc = (d: string) => DOC[d] ?? d;
