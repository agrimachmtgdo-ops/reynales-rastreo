/**
 * Etapa 3 · Toneladas libres a 30 días: lo que se pasa al navegador y los textos que se muestran
 * (Plan de producción, Cotizador y panel «Mercado»). Sin base de datos: solo kg y fechas.
 */
import { entregaDesde, fechaCorta, type ResumenLibres } from './planProduccion.ts';
import { rangoCorte } from './costoCierre.ts';

export const DIAS_LIBRES = 30;

export interface LibresProducto extends ResumenLibres {
  /** Producto base (el que se planifica). */
  producto_id: string;
  nombre: string;
  /** Ninguna línea de ese producto tiene 10 turnos aprobados medidos. */
  sinMedir: boolean;
}

/**
 * Capacidad de una línea: la cargada y la medida. Las líneas que pesan miden con los últimos 10 turnos aprobados;
 * las que estiman por horas (harina integral), con el último corte quincenal aprobado (Etapa 2B).
 */
export interface CapacidadLinea {
  linea_id: string;
  linea: string;
  producto_id: string | null;
  turnos: number;
  kg_producidos: number;
  horas_efectivas: number;
  kg_h_medido: number | null;
  capacidad_kg_h: number | null;
  medida: boolean;
  /** De dónde sale la medida: 'turnos' (últimos 10 aprobados) o 'corte' (último corte quincenal aprobado). */
  fuente?: 'turnos' | 'corte';
  corte_desde?: string | null;
  corte_hasta?: string | null;
}

const toneladasTexto = (kg: number) => `${Math.round(kg / 1000).toLocaleString('es-BO')} t`;
const kgh = (x: number) => `${Math.round(x).toLocaleString('es-BO')} kg/h`;

/** «entrega desde 05/12» para `kg`; null sin capacidad cargada. */
export function textoEntrega(l: LibresProducto, kg: number): string | null {
  if (l.libresKg == null) return null;
  const desde = entregaDesde(l, kg);
  return desde ? `entrega desde ${fechaCorta(desde)}` : `sin fecha de entrega en ${l.serie.length} días`;
}

/** «Libres a 30 días: 120 t · entrega desde 05/12» (la fecha, para `kg`). */
export function textoLibres(l: LibresProducto, kg: number): string {
  if (l.libresKg == null) return `Libres a ${DIAS_LIBRES} días: sin capacidad cargada`;
  return `Libres a ${DIAS_LIBRES} días: ${toneladasTexto(l.libresKg)} · ${textoEntrega(l, kg)}`;
}

/** true si `kg` pasa lo libre a 30 días (solo avisa; no bloquea). */
export const pideMasDeLoLibre = (l: LibresProducto | undefined, kg: number) => !!l && l.libresKg != null && kg > l.libresKg + 0.5;

/** «Capacidad cargada 2.500 kg/h · medida 2.286 kg/h (10 turnos)» o, en líneas estimadas, «… (corte 1–15 dic)». */
export function textoCapacidad(c: CapacidadLinea): string {
  const cargada = c.capacidad_kg_h != null ? kgh(Number(c.capacidad_kg_h)) : 'sin dato';
  const medida = c.kg_h_medido != null ? kgh(Number(c.kg_h_medido)) : '—';
  if (c.fuente === 'corte') {
    return `Capacidad cargada ${cargada} · medida ${medida} (${c.corte_desde ? `corte ${rangoCorte(c.corte_desde, c.corte_hasta ?? null)}` : 'sin corte quincenal aprobado'})`;
  }
  return `Capacidad cargada ${cargada} · medida ${medida} (${c.turnos} ${c.turnos === 1 ? 'turno' : 'turnos'})`;
}
