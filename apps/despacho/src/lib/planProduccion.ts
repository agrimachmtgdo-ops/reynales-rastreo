/**
 * Plan de producción (P1). Funciones puras, sin base de datos.
 *
 * Para cada producto base que se planifica proyecta el stock liberado día por día (14 días) y luego por
 * semana (8 semanas) contra los envíos del Programa, y sugiere cuánto producir y cuándo:
 * - Lo atrasado (fecha de carga ya pasada) cuenta hoy.
 * - Los envíos sin fecha se reparten por igual en los lunes que quedan hasta la fecha límite del pedido.
 * - Lo producido se libera `diasLiberacion` días después; lo que está en producción o análisis se libera igual.
 * - Se produce lo más tarde posible para llegar a tiempo, sin pasar la capacidad diaria y sin producir
 *   en las paradas de planta. Si ya no se llega a tiempo, se produce lo antes posible.
 */

export interface ParametrosProducto {
  producto_id: string;
  nombre: string;
  /** kg por día; null = sin límite. */
  capacidadKg: number | null;
  diasLiberacion: number;
  seguridadKg: number;
}

export interface DemandaPlan { producto_id: string; kg: number; fecha: string | null; hasta?: string | null }

export interface DiaPlan {
  fecha: string;
  parada: boolean;
  pedidoKg: number;
  /** Parte de pedidoKg que viene de envíos sin fecha (repartidos). */
  sinFechaKg: number;
  producirKg: number;
  liberaKg: number;
  /** Stock liberado al cierre del día con el plan sugerido. */
  stockKg: number;
  /** Stock liberado al cierre del día si no se produce nada. */
  stockSinPlanKg: number;
}

export interface SemanaPlan { desde: string; hasta: string; pedidoKg: number; producirKg: number }

/** Un día de la serie «a capacidad»: produciendo a capacidad todos los días sin parada (Etapa 3). */
export interface DiaCapacidad {
  fecha: string;
  parada: boolean;
  /** Pedido del día (incluye lo atrasado hoy y lo sin fecha repartido). */
  pedidoKg: number;
  /** Stock liberado al cierre del día produciendo a capacidad desde hoy. */
  stockKg: number;
}

export interface PlanProducto {
  producto: ParametrosProducto;
  liberadoKg: number;
  enProcesoKg: number;
  atrasadoKg: number;
  sinFechaKg: number;
  sinFechaHasta: string | null;
  /** Pedidos dentro de los días del plan (incluye lo atrasado y lo sin fecha repartido). */
  pedidosKg: number;
  producirKg: number;
  /** Último día con producción sugerida dentro de los días del plan. */
  producirHasta: string | null;
  /** Días de planta que ocupa lo sugerido (null si no hay capacidad cargada). */
  diasPlanta: number | null;
  /** Primer día en que, sin producir, el stock no alcanza para los pedidos. */
  quiebre: { fecha: string; faltaKg: number } | null;
  /** Hay días con stock negativo aun con el plan (ya no se llega a tiempo). */
  tardeKg: number;
  dias: DiaPlan[];
  semanas: SemanaPlan[];
  /** Serie diaria «a capacidad» de todo el horizonte (días + semanas); null sin capacidad cargada. */
  aCapacidad: DiaCapacidad[] | null;
}

export function sumarDias(fecha: string, n: number): string {
  const f = new Date(`${fecha}T12:00:00Z`);
  f.setUTCDate(f.getUTCDate() + n);
  return f.toISOString().slice(0, 10);
}

/** 0 = domingo … 6 = sábado. */
export const diaSemana = (fecha: string) => new Date(`${fecha}T12:00:00Z`).getUTCDay();

/** Reparte un envío sin fecha en los lunes posteriores a hoy hasta `hasta` (o en `semanasSinLimite` lunes). */
export function repartirSinFecha(kg: number, hoy: string, hasta: string | null, semanasSinLimite = 8): { fecha: string; kg: number }[] {
  let lunes = sumarDias(hoy, ((8 - diaSemana(hoy)) % 7) || 7);
  const fin = hasta ?? sumarDias(lunes, (semanasSinLimite - 1) * 7);
  const fechas: string[] = [];
  while (lunes <= fin) { fechas.push(lunes); lunes = sumarDias(lunes, 7); }
  if (fechas.length === 0) return [{ fecha: hoy, kg }];
  return fechas.map((fecha) => ({ fecha, kg: kg / fechas.length }));
}

const EPS = 0.5;

export function calcularPlan(
  producto: ParametrosProducto,
  existencias: { liberadoKg: number; enProcesoKg: number },
  demanda: DemandaPlan[],
  hoy: string,
  paradas: Set<string>,
  dias = 14,
  semanas = 8,
): PlanProducto {
  const totalDias = dias + semanas * 7;
  const fechas = Array.from({ length: totalDias }, (_, i) => sumarDias(hoy, i));
  const pedido = new Array<number>(totalDias).fill(0);
  const sinFecha = new Array<number>(totalDias).fill(0);
  let atrasadoKg = 0;
  let sinFechaKg = 0;
  let sinFechaHasta: string | null = null;
  const indice = (fecha: string) => Math.round((Date.parse(`${fecha}T12:00:00Z`) - Date.parse(`${hoy}T12:00:00Z`)) / 86_400_000);

  for (const d of demanda) {
    if (d.producto_id !== producto.producto_id || !(d.kg > 0)) continue;
    if (d.fecha == null) {
      sinFechaKg += d.kg;
      if (d.hasta && (!sinFechaHasta || d.hasta > sinFechaHasta)) sinFechaHasta = d.hasta;
      for (const parte of repartirSinFecha(d.kg, hoy, d.hasta ?? null)) {
        const i = indice(parte.fecha);
        if (i >= 0 && i < totalDias) { pedido[i]! += parte.kg; sinFecha[i]! += parte.kg; }
      }
      continue;
    }
    const i = indice(d.fecha);
    if (i < 0) { atrasadoKg += d.kg; pedido[0]! += d.kg; } else if (i < totalDias) pedido[i]! += d.kg;
  }

  const lib = Math.max(0, Math.round(producto.diasLiberacion));
  const cap = producto.capacidadKg && producto.capacidadKg > 0 ? producto.capacidadKg : Infinity;
  const seg = Math.max(0, producto.seguridadKg);
  const parada = fechas.slice(0, dias).map((f) => paradas.has(f));
  const producir = new Array<number>(dias).fill(0);
  const libera = new Array<number>(dias + lib + 1).fill(0);
  const liberaSinPlan = new Array<number>(dias + lib + 1).fill(0);
  if (existencias.enProcesoKg > 0) {
    libera[Math.min(lib, dias)]! += existencias.enProcesoKg;
    liberaSinPlan[Math.min(lib, dias)]! += existencias.enProcesoKg;
  }

  const stockAl = (t: number, rel: number[]) => {
    let s = existencias.liberadoKg;
    for (let i = 0; i <= t; i++) s += rel[i]! - pedido[i]!;
    return s;
  };
  const programar = (p: number, falta: number) => {
    if (p < 0 || p >= dias || parada[p]) return 0;
    const q = Math.min(falta, cap - producir[p]!);
    if (q <= EPS) return 0;
    producir[p]! += q;
    libera[p + lib]! += q;
    return q;
  };

  for (let t = 0; t < dias; t++) {
    let porLlegar = 0;
    for (let i = t + 1; i < libera.length; i++) porLlegar += libera[i]!;
    let falta = seg - (stockAl(t, libera) + porLlegar);
    if (falta <= EPS) continue;
    for (let p = Math.min(t - lib, dias - 1); p >= 0 && falta > EPS; p--) falta -= programar(p, falta);
    for (let p = Math.max(0, t - lib + 1); p < dias && falta > EPS; p++) falta -= programar(p, falta);
  }

  const diasPlan: DiaPlan[] = [];
  let quiebre: PlanProducto['quiebre'] = null;
  let tardeKg = 0;
  for (let t = 0; t < dias; t++) {
    const stockKg = stockAl(t, libera);
    const stockSinPlanKg = stockAl(t, liberaSinPlan);
    if (!quiebre && stockSinPlanKg < -EPS) quiebre = { fecha: fechas[t]!, faltaKg: -stockSinPlanKg };
    if (stockKg < -EPS) tardeKg = Math.max(tardeKg, -stockKg);
    diasPlan.push({
      fecha: fechas[t]!, parada: parada[t]!, pedidoKg: pedido[t]!, sinFechaKg: sinFecha[t]!,
      producirKg: producir[t]!, liberaKg: libera[t]!, stockKg, stockSinPlanKg,
    });
  }

  // Después de los días del plan: por semana, reponiendo hasta el stock de seguridad.
  let stock = stockAl(dias - 1, libera);
  for (let i = dias; i < libera.length; i++) stock += libera[i]!;
  const listaSemanas: SemanaPlan[] = [];
  for (let k = 0; k < semanas; k++) {
    const desde = dias + k * 7;
    let pedidoKg = 0;
    let trabajo = 0;
    for (let i = desde; i < desde + 7; i++) { pedidoKg += pedido[i]!; if (!paradas.has(fechas[i]!)) trabajo++; }
    stock -= pedidoKg;
    const producirKg = stock < seg ? Math.min(seg - stock, cap * trabajo) : 0;
    stock += producirKg;
    listaSemanas.push({ desde: fechas[desde]!, hasta: fechas[desde + 6]!, pedidoKg, producirKg });
  }

  // Serie «a capacidad» (Etapa 3): se produce a capacidad cada día sin parada y se libera `lib` días después.
  let aCapacidad: DiaCapacidad[] | null = null;
  if (Number.isFinite(cap)) {
    aCapacidad = [];
    let stockCap = existencias.liberadoKg;
    for (let t = 0; t < totalDias; t++) {
      if (t === lib) stockCap += existencias.enProcesoKg;
      const p = t - lib;
      if (p >= 0 && !paradas.has(fechas[p]!)) stockCap += cap;
      stockCap -= pedido[t]!;
      aCapacidad.push({ fecha: fechas[t]!, parada: paradas.has(fechas[t]!), pedidoKg: pedido[t]!, stockKg: stockCap });
    }
    if (lib >= totalDias) for (const d of aCapacidad) d.stockKg += existencias.enProcesoKg;
  }

  const producirKg = producir.reduce((a, b) => a + b, 0);
  const ultimo = producir.map((q, i) => (q > EPS ? i : -1)).filter((i) => i >= 0).pop();
  return {
    producto, liberadoKg: existencias.liberadoKg, enProcesoKg: existencias.enProcesoKg, atrasadoKg, sinFechaKg, sinFechaHasta,
    pedidosKg: pedido.slice(0, dias).reduce((a, b) => a + b, 0),
    producirKg, producirHasta: ultimo == null ? null : fechas[ultimo]!,
    diasPlanta: Number.isFinite(cap) ? producirKg / cap : null,
    quiebre, tardeKg, dias: diasPlan, semanas: listaSemanas, aCapacidad,
  };
}

/** Lo que se ve de las toneladas libres; se puede pasar al navegador (sin funciones). */
export interface ResumenLibres {
  /** null: el producto no tiene capacidad cargada. */
  libresKg: number | null;
  /** Primer día en que, aun produciendo a capacidad, el stock baja del stock de seguridad. */
  faltaDesde: string | null;
  seguridadKg: number;
  /** Stock proyectado a capacidad, día por día (todo el horizonte del plan). */
  serie: { fecha: string; stockKg: number }[];
}

/**
 * Primer día desde el que el stock proyectado a capacidad cubre `kg` más el stock de seguridad, y lo sigue
 * cubriendo después (los pedidos que vienen no lo bajan). null si no se alcanza en el horizonte o sin capacidad.
 */
export function entregaDesde(r: Pick<ResumenLibres, 'serie' | 'seguridadKg'>, kg: number): string | null {
  let desde: string | null = null;
  for (let i = r.serie.length - 1; i >= 0; i--) {
    if (r.serie[i]!.stockKg - Math.max(0, kg) + EPS >= r.seguridadKg) desde = r.serie[i]!.fecha;
    else break;
  }
  return desde;
}

/**
 * Etapa 3 · Toneladas libres a `dias` días = stock liberado + en análisis + producción posible hasta el día `dias`
 * (capacidad × días sin parada cuya producción se libera dentro del plazo) − pedido hasta el día `dias` (con lo
 * atrasado y lo sin fecha repartido) − stock de seguridad; mínimo 0. Sin capacidad cargada, null.
 */
export function toneladasLibres(plan: PlanProducto, dias = 30): ResumenLibres & { entregaDesde: (kg: number) => string | null } {
  const seguridadKg = Math.max(0, plan.producto.seguridadKg);
  const serieCap = plan.aCapacidad;
  const cap = plan.producto.capacidadKg;
  if (!serieCap || !cap || !(cap > 0)) return { libresKg: null, faltaDesde: null, seguridadKg, serie: [], entregaDesde: () => null };
  const h = Math.min(Math.max(0, Math.round(dias)), serieCap.length);
  const lib = Math.max(0, Math.round(plan.producto.diasLiberacion));
  let trabajo = 0;
  let pedidoKg = 0;
  for (let i = 0; i < h; i++) {
    pedidoKg += serieCap[i]!.pedidoKg;
    if (i + lib < h && !serieCap[i]!.parada) trabajo++;
  }
  const libresKg = Math.max(0, plan.liberadoKg + plan.enProcesoKg + cap * trabajo - pedidoKg - seguridadKg);
  const falta = serieCap.slice(0, h).find((d) => d.stockKg + EPS < seguridadKg);
  const serie = serieCap.map((d) => ({ fecha: d.fecha, stockKg: d.stockKg }));
  const resumen: ResumenLibres = { libresKg, faltaDesde: falta?.fecha ?? null, seguridadKg, serie };
  return { ...resumen, entregaDesde: (kg: number) => entregaDesde(resumen, kg) };
}

/** Toneladas redondeadas para las celdas: «145», «0», «−290»; vacío si es cero y `vacioSiCero`. */
export function celdaT(kg: number, vacioSiCero = false): string {
  const t = Math.round(kg / 1000);
  if (t === 0 && vacioSiCero) return '–';
  return t < 0 ? `−${Math.abs(t).toLocaleString('es-BO')}` : t.toLocaleString('es-BO');
}

/** Color de la celda de stock: cubierto, bajo el stock de seguridad o falta. */
export function claseStock(kg: number, seguridadKg: number): 'cubierto' | 'bajo' | 'falta' {
  if (kg < -EPS) return 'falta';
  return kg + EPS < seguridadKg ? 'bajo' : 'cubierto';
}

const DIAS = ['Dom', 'Lun', 'Mar', 'Mié', 'Jue', 'Vie', 'Sáb'];
export const nombreDia = (fecha: string) => DIAS[diaSemana(fecha)];
/** «03/12». */
export const fechaCorta = (fecha: string) => `${fecha.slice(8, 10)}/${fecha.slice(5, 7)}`;
