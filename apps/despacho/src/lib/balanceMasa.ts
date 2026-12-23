/**
 * Soya para leche: qué es cada cosa que sale de la línea y el balance de masa por jornada (balance_masa y
 * cierre_dia_ficha en la base). Un descarte que se vende no es una pérdida; merma real es solo la comprobada.
 */
export type ClaseSalida = 'subproducto_extrusion' | 'descarte_comercializable' | 'merma_real' | 'por_clasificar' | 'reproceso';

export const CLASES_SALIDA: { id: ClaseSalida; titulo: string; destino: string; clase: string }[] = [
  { id: 'subproducto_extrusion', titulo: 'Subproductos para extrusión', destino: 'van a HIS-EXT (HIS-01)', clase: 'oro' },
  { id: 'descarte_comercializable', titulo: 'Descartes comercializables', destino: 'se venden desde DES-01', clase: '' },
  { id: 'merma_real', titulo: 'Merma real comprobada', destino: 'explique en Novedades cómo se comprobó', clase: 'rojo' },
  { id: 'por_clasificar', titulo: 'Por clasificar', destino: 'Gerencia decide si se vende o es merma real', clase: '' },
  { id: 'reproceso', titulo: 'Reproceso', destino: 'vuelve a la línea, no suma a la salida', clase: '' },
];
export const NOMBRE_CLASE = Object.fromEntries(CLASES_SALIDA.map((c) => [c.id, c.titulo])) as Record<ClaseSalida, string>;

const esClase = (v: string | null | undefined): v is ClaseSalida => CLASES_SALIDA.some((c) => c.id === v);

/** Clase de un motivo o de una merma ya registrada (misma regla que clasificacion_merma en la base). */
export function claseSalida(m: { clasificacion?: string | null; destino?: string | null }): ClaseSalida {
  if (esClase(m.clasificacion)) return m.clasificacion;
  if (m.destino === 'reproceso') return 'reproceso';
  if (m.destino === 'his_ext' || m.destino === 'partido') return 'subproducto_extrusion';
  return 'por_clasificar';
}

export interface MermaJornada { motivo: string; kg: number; clasificacion: ClaseSalida }
export interface Jornada {
  fecha: string; turnos: number; turnos_por_aprobar: number; turnos_abiertos: number; cierre_id: string | null;
  situacion: 'sin_cierre' | 'por_aprobar' | 'aprobado'; producto_kg: number; consumo_kg: number | null;
  consumo_metodo: 'medido' | 'calculado' | null; consumo_fuente: string | null; subproducto_kg: number | null; descarte_kg: number | null;
  por_clasificar_kg: number | null; merma_real_kg: number | null; reproceso_kg: number | null; diferencia_kg: number | null;
  comercial_pct: number | null; extrusion_pct: number | null; descarte_pct: number | null; merma_pct: number | null; aprovechamiento_pct: number | null;
  mermas: MermaJornada[] | null; borrador: { motivo: string; cantidad: number; unidad: string }[] | null;
}
export interface LoteFicha {
  lote_id: string; codigo: string; clase: 'producto' | 'merma'; motivos: string[] | null; clasificacion: ClaseSalida | null; producto: string;
  silo: string | null; estado: string; kg: number; saldo_kg: number; salidas: { tipo: string; kg: number; donde: string; fecha: string; turno_id: string | null }[] | null;
}
export interface FichaCierre {
  jornada: Jornada;
  materia_prima: { lote_id: string; codigo: string; kg: number; saldo_kg: number; recepcion: string; estado: string }[];
  lotes: LoteFicha[];
  movimientos: { tipo: string; lote: string; silo: string | null; kg: number; motivo: string | null }[];
  aprobar: { turnos: number; movimientos_nuevos: number; lotes_en_analisis: number } | null;
}

export interface TotalJornadas {
  jornadas: number; sinCierre: number; productoSinCierre: number; producto: number; consumo: number; subproducto: number; descarte: number;
  porClasificar: number; merma: number; comercial: number | null; extrusion: number | null; descartePct: number | null; aprovechamiento: number | null;
}
const uno = (parte: number, total: number) => (total > 0 ? Math.round((parte * 1000) / total) / 10 : null);

/** Totales del período. Las jornadas sin cierre no entran en los porcentajes: su consumo no se conoce. */
export function totalJornadas(lista: Jornada[]): TotalJornadas {
  const con = lista.filter((j) => j.situacion !== 'sin_cierre');
  const sin = lista.filter((j) => j.situacion === 'sin_cierre');
  const s = (l: Jornada[], k: 'producto_kg' | 'consumo_kg' | 'subproducto_kg' | 'descarte_kg' | 'por_clasificar_kg' | 'merma_real_kg') =>
    Math.round(l.reduce((a, j) => a + Number(j[k] ?? 0), 0) * 10) / 10;
  const producto = s(con, 'producto_kg'), consumo = s(con, 'consumo_kg'), subproducto = s(con, 'subproducto_kg'), descarte = s(con, 'descarte_kg');
  return {
    jornadas: con.length, sinCierre: sin.length, productoSinCierre: s(sin, 'producto_kg'), producto, consumo, subproducto, descarte,
    porClasificar: s(con, 'por_clasificar_kg'), merma: s(con, 'merma_real_kg'),
    comercial: uno(producto, consumo), extrusion: uno(subproducto, consumo), descartePct: uno(descarte, consumo), aprovechamiento: uno(producto + subproducto, consumo),
  };
}

export const TIPO_MOVIMIENTO: Record<string, string> = { consumo: 'Sale del silo', produccion: 'Entra al silo', anulacion_consumo: 'Vuelve al silo', anulacion_envasado: 'Se retira' };
