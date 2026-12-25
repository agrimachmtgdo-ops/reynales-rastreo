/**
 * Plan de producción · Fase 2: plan aprobado, paradas por línea y horas, y reparto del plan por línea.
 * Funciones puras (sin base de datos) para que se puedan probar.
 */
import type { LineaPlan, PlanProducto } from './planProduccion.ts';

export interface Parada {
  id: string; fecha: string; motivo: string;
  /** Línea que para; vacío = toda la planta. */
  linea_id?: string | null; linea?: string | null;
  /** Horas de parada; vacío = todo el día. */
  horas?: number | null;
  /** Quién la marcó. */
  creado_por?: string | null;
}

/** Plan aprobado vigente: kg por día de planta y línea. */
export interface PlanAprobado {
  id: string; version: number; aprobado_en: string; aprobado_por: string | null; nota: string | null;
  congelado_hasta: string;
  dias: { fecha: string; linea_id: string; producto_id: string | null; kg: number; congelado: boolean }[];
}

/**
 * Capacidad de los días con paradas de una línea o por horas: la del producto menos lo que deja de hacer cada línea
 * parada (su parte de la capacidad × horas paradas ÷ horas de turnos). Una parada de toda la planta por horas baja
 * todas las líneas. Sin líneas: la parada por horas baja la capacidad del producto en la misma proporción (24 h).
 */
export function capacidadConParadas(capKg: number | null, lineas: LineaPlan[], paradas: Parada[]): Record<string, number> {
  const salida: Record<string, number> = {};
  if (capKg == null) return salida;
  const propia = (l: LineaPlan) => l.medida_kg_dia ?? l.nominal_kg_dia ?? 0;
  const total = lineas.reduce((t, l) => t + propia(l), 0);
  const porFecha = new Map<string, Parada[]>();
  for (const p of paradas) {
    if (!p.linea_id && p.horas == null) continue;
    porFecha.set(p.fecha, [...(porFecha.get(p.fecha) ?? []), p]);
  }
  for (const [fecha, lista] of porFecha) {
    let pierde = 0;
    if (lineas.length === 0 || total <= 0) {
      for (const p of lista) if (!p.linea_id) pierde += Math.min(1, (p.horas ?? 24) / 24);
      if (pierde > 0) salida[fecha] = Math.max(0, capKg * (1 - Math.min(1, pierde)));
      continue;
    }
    for (const l of lineas) {
      const horasLinea = l.horas_dia > 0 ? l.horas_dia : 24;
      let horas = 0;
      for (const p of lista) if (!p.linea_id || p.linea_id === l.linea_id) horas += p.horas ?? horasLinea;
      pierde += (propia(l) / total) * Math.min(1, horas / horasLinea);
    }
    if (pierde > 0) salida[fecha] = Math.max(0, capKg * (1 - Math.min(1, pierde)));
  }
  return salida;
}

/** Kg aprobados de un día y línea (null si no hay plan aprobado para ese día). */
export function metaAprobada(aprobado: PlanAprobado | null, fecha: string, lineaId: string): number | null {
  const x = aprobado?.dias.find((d) => d.fecha === fecha && d.linea_id === lineaId);
  return x ? x.kg : null;
}

/**
 * Reparte lo que sugiere el plan de cada producto entre sus líneas (en proporción a su capacidad; iguales si no
 * tienen) para aprobarlo. Productos sin líneas quedan fuera (no hay dónde producir) y se devuelven aparte.
 */
export function repartirPorLinea(datos: { planes: PlanProducto[]; lineas: LineaPlan[]; productos: { id: string; base: string }[]; paradas?: Parada[] }): { dias: { fecha: string; linea_id: string; kg: number }[]; sinLinea: string[] } {
  const baseDe = new Map(datos.productos.map((p) => [p.id, p.base]));
  // Parte del día que trabaja cada línea (1 = todo el día; 0 = parada): una línea parada no recibe kg ese día.
  const trabaja = (l: LineaPlan, fecha: string) => {
    const horasLinea = l.horas_dia > 0 ? l.horas_dia : 24;
    let horas = 0;
    for (const p of datos.paradas ?? []) if (p.fecha === fecha && (!p.linea_id || p.linea_id === l.linea_id)) horas += p.horas ?? horasLinea;
    return Math.max(0, 1 - horas / horasLinea);
  };
  const dias: { fecha: string; linea_id: string; kg: number }[] = [];
  const sinLinea: string[] = [];
  for (const plan of datos.planes) {
    const suyas = datos.lineas.filter((l) => (baseDe.get(l.producto_id) ?? l.producto_id) === plan.producto.producto_id);
    if (suyas.length === 0) { if (plan.horizonte.some((d) => d.producirKg > 0)) sinLinea.push(plan.producto.nombre); continue; }
    const peso = suyas.map((l) => l.medida_kg_dia ?? l.nominal_kg_dia ?? 0);
    const total = peso.reduce((a, b) => a + b, 0);
    for (const d of plan.horizonte) {
      const kg = d.metaKg;
      const hoy = suyas.map((l, i) => (total > 0 ? peso[i]! : 1) * trabaja(l, d.fecha));
      const suma = hoy.reduce((a, b) => a + b, 0);
      // Si todas paran (no debería haber kg ese día), se reparte como siempre para no perder lo aprobado.
      const w = suma > 0 ? hoy : suyas.map((_, i) => (total > 0 ? peso[i]! : 1));
      const sw = w.reduce((a, b) => a + b, 0);
      suyas.forEach((l, i) => dias.push({ fecha: d.fecha, linea_id: l.linea_id, kg: Math.round((sw > 0 ? kg * w[i]! / sw : kg / suyas.length) * 10) / 10 }));
    }
  }
  return { dias, sinLinea };
}

/** Lo que devuelve cumplimiento_plan(). */
export interface Cumplimiento {
  dias: { fecha: string; linea_id: string; linea: string; plan_kg: number | null; real_kg: number }[];
  turnos: { id: string; fecha: string; linea_id: string; linea: string; turno: string | null; hora_inicio: string | null; hora_fin: string | null;
    estado: string; meta_kg: number | null; real_kg: number }[];
  cambios: { fecha: string; linea: string; kg_antes: number | null; kg_despues: number; motivo: string; por: string | null; en: string }[];
}

type CeldaCumplimiento = { plan_kg: number | null; real_kg: number; pct: number | null };

/**
 * Arma la tabla día × línea con su % (producido ÷ plan) y los totales por línea y por semana. Los totales cuentan
 * solo días cerrados (antes de hoy): hoy todavía se está produciendo y bajaría el % sin motivo.
 */
export function resumenCumplimiento(c: Cumplimiento, hoy: string) {
  const pct = (real: number, plan: number | null) => (plan != null && plan > 0 ? (real / plan) * 100 : null);
  const fechas = [...new Set(c.dias.map((d) => d.fecha))].sort();
  type Acumulado = { planKg: number; realKg: number; conMetaKg: number };
  const porLinea = new Map<string, Acumulado & { linea_id: string; linea: string; dias: Record<string, CeldaCumplimiento> }>();
  const semanas = new Map<string, Acumulado>();
  let totalPlanKg = 0, totalRealKg = 0, totalConMetaKg = 0;
  for (const d of c.dias) {
    const plan = d.plan_kg == null ? null : Number(d.plan_kg);
    const real = Number(d.real_kg) || 0;
    const l = porLinea.get(d.linea_id) ?? { linea_id: d.linea_id, linea: d.linea, dias: {}, planKg: 0, realKg: 0, conMetaKg: 0 };
    l.dias[d.fecha] = { plan_kg: plan, real_kg: real, pct: pct(real, plan) };
    if (d.fecha < hoy) {
      // El volumen incluye días sin plan. El porcentaje solo compara entradas con meta positiva.
      const comparable = plan != null && plan > 0 ? real : 0;
      l.planKg += plan ?? 0; l.realKg += real; l.conMetaKg += comparable;
      totalPlanKg += plan ?? 0; totalRealKg += real; totalConMetaKg += comparable;
      // Semana que empieza el lunes.
      const dia = new Date(`${d.fecha}T12:00:00Z`);
      const lunes = new Date(dia.getTime() - ((dia.getUTCDay() + 6) % 7) * 86_400_000).toISOString().slice(0, 10);
      const s = semanas.get(lunes) ?? { planKg: 0, realKg: 0, conMetaKg: 0 };
      s.planKg += plan ?? 0; s.realKg += real; s.conMetaKg += comparable; semanas.set(lunes, s);
    }
    porLinea.set(d.linea_id, l);
  }
  return {
    fechas,
    lineas: [...porLinea.values()].map((l) => ({ ...l, pct: pct(l.conMetaKg, l.planKg || null) })),
    semanas: [...semanas.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([desde, s]) => ({ desde, ...s, pct: pct(s.conMetaKg, s.planKg || null) })),
    totalPlanKg, totalRealKg, totalPct: pct(totalConMetaKg, totalPlanKg || null),
  };
}
