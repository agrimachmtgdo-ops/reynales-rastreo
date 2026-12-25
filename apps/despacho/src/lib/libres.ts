/**
 * Etapa 3 · Toneladas libres a 30 días: lo que se pasa al navegador y los textos que se muestran
 * (Plan de producción, Cotizador y panel «Mercado»). Sin base de datos: solo kg y fechas.
 */
import { capacidadConParadas, metaAprobada, type Parada, type PlanAprobado } from './planAprobado.ts';
import type { ResumenMP } from './planMateriaPrima.ts';
import { entregaDesde, fechaCorta, type LineaPlan, type PlanProducto, type ResumenLibres } from './planProduccion.ts';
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
  respaldo?: RespaldoComercial;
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

/** Se comparte solo el resultado agregado, sin exponer el plan ni sus responsables al cotizador. */
export interface RespaldoComercial {
  motivos: string[];
  hasta: string | null;
  serie: ResumenLibres['serie'];
}

export function evaluarRespaldo(
  plan: PlanProducto, lineas: LineaPlan[], medidas: CapacidadLinea[],
  aprobado: PlanAprobado | null, paradas: Parada[], mp: ResumenMP | undefined,
  baseDe: (id: string) => string,
): RespaldoComercial {
  const motivos = new Set<string>();
  const id = plan.producto.producto_id;
  const propias = lineas.filter(l => baseDe(l.producto_id) === id);
  if (!aprobado) motivos.add('sin plan aprobado');
  if (!propias.length) motivos.add('sin línea asignada');
  if (plan.conflictosAprobado.length) motivos.add('meta congelada superior a la capacidad');
  if (plan.sinFechaKg > 0 || plan.sinProgramarKg > 0) motivos.add('pedidos sin fecha de carga');
  if (plan.enProcesoKg > 0) motivos.add('producto pendiente de liberación');
  if (mp?.topeCompartido.includes(plan.producto.nombre)) motivos.add('materia prima compartida');
  const capacidades = propias.map(l => {
    const medida = medidas.find(c => c.linea_id === l.linea_id);
    if (!medida?.medida || !(Number(l.medida_kg_dia) > 0)) motivos.add('capacidad sin medir');
    if (!(l.horas_dia > 0)) motivos.add('sin horas de turno');
    const uso = mp?.lineas.find(x => x.lineaId === l.linea_id);
    const materia = uso?.materiaPrimaId ? mp?.materias.find(m => m.productoId === baseDe(uso.materiaPrimaId!)) : null;
    if (!materia || !(Number(uso?.rendimientoPct) > 0)) motivos.add('verificar materia prima y rendimiento');
    if (materia?.faltaDesde) motivos.add(`falta materia prima desde el ${fechaCorta(materia.faltaDesde)}`);
    if (materia && (materia.enAnalisisKg > 0 || materia.arribos.length)) motivos.add('verificar análisis y arribos de materia prima');
    const kg = l.medida_kg_dia ?? l.nominal_kg_dia ?? 0;
    return { id: l.linea_id, kg, porDia: capacidadConParadas(kg, [l], paradas) };
  });

  // La capacidad máxima no es producción aprobada. Limitar el respaldo a metas consecutivas
  // de todas las líneas y conservar el resto del horizonte para proteger pedidos posteriores.
  let hasta: string | null = null;
  const serie: RespaldoComercial['serie'] = [];
  let continua = propias.length > 0;
  let saldo = plan.liberadoKg;
  const liberaciones = new Map<number, number>();
  for (const [i, d] of plan.horizonte.entries()) {
    let meta = 0;
    for (const c of capacidades) {
      const kg = metaAprobada(aprobado, d.fecha, c.id);
      if (kg == null) { continua = false; break; }
      if (kg > (d.parada ? 0 : c.porDia[d.fecha] ?? c.kg) + 0.5) {
        motivos.add('meta superior a la capacidad de línea');
        continua = false;
      }
      meta += kg;
    }
    if (continua) {
      hasta = d.fecha;
      // No adelantar producción de una meta futura ni sumar dos veces lo producido hoy.
      const pendiente = Math.max(0, meta - (i === 0 ? plan.producidoHoyKg : 0));
      liberaciones.set(i + Math.max(0, Math.round(plan.producto.diasLiberacion)), Math.min(pendiente, d.producirKg));
    }
    saldo += (liberaciones.get(i) ?? 0) - d.pedidoKg;
    serie.push({ fecha: d.fecha, stockKg: saldo });
  }
  if (aprobado && !hasta) motivos.add('sin metas vigentes para todas las líneas');
  return { motivos: [...motivos], hasta, serie };
}

// Lo libre se muestra hacia abajo (600 kg = 0 t), para que pedir lo que dice el texto nunca pase lo libre.
const toneladasTexto = (kg: number) => `${Math.floor(kg / 1000 + 1e-9).toLocaleString('es-BO')} t`;
const kgh = (x: number) => `${Math.round(x).toLocaleString('es-BO')} kg/h`;

const faltaMateriaPrima = (l: LibresProducto, kg: number) => !!l.limitaMateriaPrima && l.libresKg != null && kg > l.libresKg + 0.5;

/** La fecha es de planta. La salida siempre requiere el lote y la presentación liberados. */
function evaluarFecha(l: LibresProducto, kg: number) {
  const r = l.respaldo;
  const motivos = [...(r?.motivos ?? ['plan sin verificar'])];
  if (l.sinMedir && !motivos.includes('capacidad sin medir')) motivos.push('capacidad sin medir');
  if (l.conAtraso) motivos.push('hay pedidos que salen tarde');
  if (l.libresKg == null) return { fecha: null, motivos, texto: 'sin capacidad cargada' };
  if (!Number.isFinite(kg) || kg <= 0) return { fecha: null, motivos, texto: 'verificar cantidad' };
  if (faltaMateriaPrima(l, kg)) return { fecha: null, motivos, texto: 'falta materia prima para esa cantidad' };
  const estimada = entregaDesde(l, kg);
  if (!estimada) return { fecha: null, motivos, texto: `no alcanza en los próximos ${l.serie.length} días` };
  const conPlan = r && entregaDesde({ serie: r.serie, seguridadKg: l.seguridadKg }, kg);
  if (!motivos.length && (!conPlan || !r?.hasta || conPlan > r.hasta || estimada > r.hasta))
    motivos.push('cantidad fuera de las metas aprobadas');
  const fecha = !motivos.length && conPlan && conPlan > estimada ? conPlan : estimada;
  return { fecha, motivos, texto: `${motivos.length ? 'fecha estimada' : 'previsto en el plan'} desde el ${fechaCorta(fecha)}` };
}

export function textoEntrega(l: LibresProducto, kg: number): string | null {
  if (l.libresKg == null) return null;
  const { texto, motivos } = evaluarFecha(l, kg);
  return [texto, ...motivos, 'validar lote, presentación y liberación de Calidad antes de confirmar'].join(' · ');
}

export function textoLibres(l: LibresProducto, kg: number, hasta?: string | null): string {
  if (l.libresKg == null) return `Libres a ${DIAS_LIBRES} días: sin capacidad cargada`;
  const partes = [`Libres a ${DIAS_LIBRES} días: ${toneladasTexto(l.libresKg)} (estimación)`];
  if (l.limitaMateriaPrima) partes.push('limitado por la materia prima');
  const entrega = textoEntrega(l, kg);
  if (entrega) partes.push(entrega);
  if (hasta) {
    const { fecha, motivos } = evaluarFecha(l, kg);
    if (!fecha || fecha > hasta) partes.push(`sin cobertura · no está listo para el despacho del ${fechaCorta(hasta)}`);
    else partes.push(`despacho del ${fechaCorta(hasta)} ${motivos.length ? 'por validar' : 'previsto en el plan'}`);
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
  // El aviso de volumen o plazo solo se activa por esos motivos. Las demás
  // verificaciones se explican en el texto sin atribuirles un faltante físico.
  const { fecha } = evaluarFecha(l, kg);
  return !fecha || fecha > hasta;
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
