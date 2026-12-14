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
  /** Lo libre está limitado por la materia prima (no por la capacidad). */
  limitaMateriaPrima?: boolean;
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

// Lo libre se muestra hacia abajo (600 kg = 0 t), para que pedir lo que dice el texto nunca pase lo libre.
const toneladasTexto = (kg: number) => `${Math.floor(kg / 1000 + 1e-9).toLocaleString('es-BO')} t`;
const kgh = (x: number) => `${Math.round(x).toLocaleString('es-BO')} kg/h`;

const faltaMateriaPrima = (l: LibresProducto, kg: number) => !!l.limitaMateriaPrima && l.libresKg != null && kg > l.libresKg + 0.5;

/** «listo para cargar desde 05/12» para `kg` (sale de planta, no llega al cliente); null sin capacidad cargada. */
export function textoEntrega(l: LibresProducto, kg: number): string | null {
  if (l.libresKg == null) return null;
  // La fecha sale de la capacidad; si lo libre está topado por la materia prima, pasar ese tope no tiene fecha.
  if (faltaMateriaPrima(l, kg)) return 'falta materia prima para esa cantidad';
  const desde = entregaDesde(l, kg);
  return desde ? `listo para cargar desde ${fechaCorta(desde)}` : `no alcanza en los próximos ${l.serie.length} días`;
}

/**
 * «Libres a 30 días: 120 t · entrega desde 05/12» (la fecha, para `kg`). Si hay pedidos que ni a capacidad
 * salen a tiempo, lo dice; si el stock baja del de seguridad más adelante, dice desde cuándo. Con `hasta`
 * (fecha límite de despacho de la cotización) dice si llega.
 */
export function textoLibres(l: LibresProducto, kg: number, hasta?: string | null): string {
  if (l.libresKg == null) return `Libres a ${DIAS_LIBRES} días: sin capacidad cargada`;
  const partes = [`Libres a ${DIAS_LIBRES} días: ${toneladasTexto(l.libresKg)}`];
  if (l.conAtraso) partes.push('hay pedidos ya tomados que salen tarde');
  if (l.limitaMateriaPrima) partes.push('limitado por la materia prima');
  const entrega = textoEntrega(l, kg);
  if (entrega) partes.push(entrega);
  if (hasta) {
    const desde = faltaMateriaPrima(l, kg) ? null : entregaDesde(l, kg);
    partes.push(desde && desde <= hasta ? `listo para el despacho del ${fechaCorta(hasta)}` : `no está listo para el despacho del ${fechaCorta(hasta)}`);
  }
  if (l.faltaDesde && !l.conAtraso) partes.push(`compromete el stock de reserva desde ${fechaCorta(l.faltaDesde)}`);
  return partes.join(' · ');
}

/**
 * true si `kg` pasa lo libre a 30 días o, con `hasta`, si a capacidad no se llega a entregar `kg` para esa
 * fecha (solo avisa; no bloquea).
 */
export function pideMasDeLoLibre(l: LibresProducto | undefined, kg: number, hasta?: string | null): boolean {
  if (!l || l.libresKg == null || !(kg > 0)) return false;
  if (kg > l.libresKg + 0.5) return true;
  if (!hasta) return false;
  const desde = entregaDesde(l, kg);
  return !desde || desde > hasta;
}

/** «Capacidad cargada 2.500 kg/h · medida 2.286 kg/h (10 turnos)» o, en líneas estimadas, «… (corte 1–15 dic)». */
export function textoCapacidad(c: CapacidadLinea): string {
  const cargada = c.capacidad_kg_h != null ? kgh(Number(c.capacidad_kg_h)) : 'sin dato';
  const medida = c.kg_h_medido != null ? kgh(Number(c.kg_h_medido)) : '—';
  if (c.fuente === 'corte') {
    return `Capacidad cargada ${cargada} · medida ${medida} (${c.corte_desde ? `corte ${rangoCorte(c.corte_desde, c.corte_hasta ?? null)}` : 'sin corte quincenal aprobado'})`;
  }
  return `Capacidad cargada ${cargada} · medida ${medida} (${c.turnos} ${c.turnos === 1 ? 'turno' : 'turnos'})`;
}
