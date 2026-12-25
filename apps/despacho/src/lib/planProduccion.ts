/**
 * Plan de producción (P1, revisado en la fase 1 del plan). Funciones puras, sin base de datos.
 *
 * Para cada producto base que se planifica proyecta el stock liberado día por día en todo el horizonte
 * (14 días + 8 semanas) contra la demanda, y sugiere cuánto producir y cuándo:
 * - Lo atrasado (fecha de carga ya pasada, o plazo de entrega vencido sin fecha) cuenta hoy.
 * - Los envíos sin fecha y las toneladas de pedidos sin programar NO se reparten en lunes inventados: cuentan
 *   en su fecha límite (entrega hasta) y quedan marcados como «sin fecha» para que comercial les ponga fecha.
 * - Lo producido se libera `diasLiberacion` días después; lo que está en producción o análisis se libera
 *   en la fecha que le toca por su día de producción (o, sin fecha, a los `diasLiberacion` días).
 * - Se produce lo más tarde posible para llegar a tiempo, sin pasar la capacidad diaria y sin producir en
 *   las paradas, mirando TODO el horizonte: un pedido grande de la semana 3 adelanta producción a la semana 1.
 *   Si ya no se llega a tiempo, se produce lo antes posible y queda como «tarde».
 * - Capacidad null = sin límite; capacidad 0 = no se produce.
 */

export interface ParametrosProducto {
  producto_id: string;
  nombre: string;
  /** kg por día; null = sin límite; 0 = no se produce. */
  capacidadKg: number | null;
  diasLiberacion: number;
  seguridadKg: number;
  /** De dónde sale la capacidad (para mostrarlo): «línea medida», «líneas (nominal)», «catálogo». */
  capacidadFuente?: string | null;
  /** Capacidad cargada en el producto (antes de compararla con sus líneas), para editarla. */
  capacidadCatalogoKg?: number | null;
  /** Capacidad distinta en algunos días (paradas de una línea o por horas): fecha → kg ese día. */
  capacidadPorFecha?: Record<string, number>;
  /** Producción fija (plan aprobado y congelado): fecha → kg. El cálculo no la mueve. */
  fijo?: Record<string, number>;
  /** Plan nivelado: reparte parejo desde hoy (el ritmo diario más bajo que llega a todo) en vez de lo más tarde posible. */
  nivelado?: boolean;
  /** Lote mínimo de un día con producción: los días más chicos se juntan con uno anterior o se suben al mínimo. */
  loteMinimoKg?: number | null;
}

export interface DemandaPlan {
  producto_id: string; kg: number; fecha: string | null; hasta?: string | null;
  /** envio = envío del Programa; pedido = toneladas del pedido todavía sin programar en envíos. */
  origen?: 'envio' | 'pedido' | 'local';
}

export interface ExistenciasPlan {
  liberadoKg: number;
  enProcesoKg: number;
  /** Lo en proceso con la fecha en que se libera (día de producción + días hasta liberar). */
  enProceso?: { kg: number; liberaEn: string | null }[];
  /** Lo ya producido hoy (está dentro de enProceso): ocupa capacidad de hoy y cuenta para la meta del día. */
  producidoHoyKg?: number;
}

export interface DiaPlan {
  fecha: string;
  parada: boolean;
  pedidoKg: number;
  /** Parte de pedidoKg que viene de envíos sin fecha o pedidos sin programar (en su fecha límite). */
  sinFechaKg: number;
  producirKg: number;
  liberaKg: number;
  /** Stock liberado al cierre del día con el plan sugerido. */
  stockKg: number;
  /** Stock liberado al cierre del día si no se produce nada. */
  stockSinPlanKg: number;
  /** Meta del día: lo que falta producir más lo ya producido hoy (solo cambia en el día 0). */
  metaKg: number;
  /** Producción fija del plan aprobado (congelada). */
  congelado?: boolean;
}

export interface SemanaPlan { desde: string; hasta: string; pedidoKg: number; producirKg: number; parada?: number }

/** Un día de la serie «a capacidad»: produciendo a capacidad todos los días sin parada (Etapa 3). */
export interface DiaCapacidad {
  fecha: string;
  parada: boolean;
  /** Pedido del día (incluye lo atrasado hoy y lo sin fecha en su fecha límite). */
  pedidoKg: number;
  /** Stock liberado al cierre del día produciendo a capacidad desde hoy. */
  stockKg: number;
}

export interface PlanProducto {
  producto: ParametrosProducto;
  liberadoKg: number;
  enProcesoKg: number;
  atrasadoKg: number;
  /** Envíos sin fecha y pedidos sin programar (total, también los que caen fuera del horizonte). */
  sinFechaKg: number;
  sinFechaHasta: string | null;
  /** Parte de sinFechaKg sin plazo de entrega: se cuenta el último día del horizonte (no se vende dos veces). */
  sinFechaSinPlazoKg: number;
  /** Toneladas de pedidos confirmados que todavía no tienen envíos en el Programa. */
  sinProgramarKg: number;
  /** Pedidos que vencen después del horizonte: se cuentan el último día, para no venderlos dos veces. */
  fueraHorizonteKg: number;
  /** Días congelados del plan aprobado que piden más de lo que se puede ese día (parada nueva, menos capacidad). */
  conflictosAprobado: { fecha: string; aprobadoKg: number; posibleKg: number }[];
  /** Pedidos dentro de los días del plan (incluye lo atrasado y lo sin fecha que vence en esos días). */
  pedidosKg: number;
  producirKg: number;
  /** Ya producido hoy (dentro de enProcesoKg). */
  producidoHoyKg: number;
  /** Último día con producción sugerida dentro de los días del plan. */
  producirHasta: string | null;
  /** Días de planta que ocupa lo sugerido (null si no hay capacidad cargada). */
  diasPlanta: number | null;
  /** Primer día en que, sin producir, el stock no alcanza para los pedidos. */
  quiebre: { fecha: string; faltaKg: number } | null;
  /** Mayor faltante (kg) con el plan en todo el horizonte: lo que ya no se llega a producir a tiempo. */
  tardeKg: number;
  /** Primer día con faltante aun con el plan (null si se llega a todo). */
  tardeDesde: string | null;
  dias: DiaPlan[];
  /** Todos los días del horizonte (los `dias` primeros son los mismos de `dias`). */
  horizonte: DiaPlan[];
  semanas: SemanaPlan[];
  /** Serie diaria «a capacidad» de todo el horizonte; null sin límite de capacidad. */
  aCapacidad: DiaCapacidad[] | null;
  /** Plan nivelado: ritmo diario (kg) con que se reparte; null si el producto va «lo más tarde posible». */
  ritmoNiveladoKg: number | null;
  /** Kilos de más que pide el lote mínimo (días que se subieron al mínimo). */
  extraPorLoteKg: number;
  /** Algún día con producción no llega al lote mínimo ni a capacidad: el mínimo cargado es más que lo que da la planta. */
  loteMayorQueCapacidad: boolean;
}

/** Capacidad diaria de una línea según sus turnos: nominal (kg/h × factor × horas) y medida (kg/h medidos × horas). */
export interface LineaPlan {
  linea_id: string;
  linea: string;
  producto_id: string;
  horas_dia: number;
  nominal_kg_dia: number | null;
  medida_kg_dia: number | null;
  /** Fase 3: materia prima que consume, rendimiento para planificar y rechazo que pasa a otra línea. */
  materia_prima_id?: string | null;
  rendimiento_plan_pct?: number | null;
  rendimiento_min_pct?: number | null;
  rendimiento_max_pct?: number | null;
  rechazo_pct?: number | null;
  rechazo_a_linea_id?: string | null;
}

/**
 * Capacidad diaria de un producto: la menor entre la del catálogo y la de sus líneas (medida si la línea ya
 * está medida; si no, la nominal). Así la planta no promete más de lo que dicen las líneas, y si Producción
 * cargó en el catálogo una capacidad menor (p. ej. por materia prima o personal), manda esa.
 */
export function capacidadProducto(catalogoKg: number | null, lineas: LineaPlan[]): { kg: number | null; fuente: string } {
  const porLinea = lineas.map((l) => (l.medida_kg_dia != null ? { kg: Number(l.medida_kg_dia), medida: true }
    : l.nominal_kg_dia != null ? { kg: Number(l.nominal_kg_dia), medida: false } : null)).filter((x) => x != null);
  const lineaKg = porLinea.length ? porLinea.reduce((t, x) => t + x.kg, 0) : null;
  const fuenteLinea = porLinea.length && porLinea.every((x) => x.medida) ? 'líneas medidas'
    : porLinea.some((x) => x.medida) ? 'líneas (medida y nominal)' : 'líneas (nominal)';
  if (catalogoKg == null && lineaKg == null) return { kg: null, fuente: 'sin capacidad cargada' };
  if (lineaKg == null) return { kg: catalogoKg, fuente: 'catálogo' };
  if (catalogoKg == null) return { kg: lineaKg, fuente: fuenteLinea };
  return catalogoKg <= lineaKg ? { kg: catalogoKg, fuente: 'catálogo' } : { kg: lineaKg, fuente: fuenteLinea };
}

export function sumarDias(fecha: string, n: number): string {
  const f = new Date(`${fecha}T12:00:00Z`);
  f.setUTCDate(f.getUTCDate() + n);
  return f.toISOString().slice(0, 10);
}

/** Hora en que empieza el día de planta (La Paz). */
export const HORA_DIA_PLANTA = 3;

/**
 * Día de planta de un momento: empieza a las 03:00 de La Paz (UTC−4, sin horario de verano). El turno de la
 * noche que pasa las 00:00 sigue siendo del día en que empezó. Igual que public.dia_planta().
 */
export function diaPlanta(momento: Date | string = new Date()): string {
  const t = typeof momento === 'string' ? Date.parse(momento) : momento.getTime();
  return new Date(t - (4 + HORA_DIA_PLANTA) * 3_600_000).toISOString().slice(0, 10);
}

/** Días entre dos fechas (b − a). */
export const diasEntre = (a: string, b: string) => Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86_400_000);

/** 0 = domingo … 6 = sábado. */
export const diaSemana = (fecha: string) => new Date(`${fecha}T12:00:00Z`).getUTCDay();

/**
 * Reparte kg en los lunes desde hoy (incluido si hoy es lunes) hasta `hasta` (o en `semanasSinLimite` lunes).
 * Ya no la usa el plan (los envíos sin fecha van a su fecha límite); queda para quien quiera ver un reparto.
 */
export function repartirSinFecha(kg: number, hoy: string, hasta: string | null, semanasSinLimite = 8): { fecha: string; kg: number }[] {
  let lunes = sumarDias(hoy, (8 - diaSemana(hoy)) % 7);
  const fin = hasta ?? sumarDias(lunes, (semanasSinLimite - 1) * 7);
  const fechas: string[] = [];
  while (lunes <= fin) { fechas.push(lunes); lunes = sumarDias(lunes, 7); }
  if (fechas.length === 0) return [{ fecha: hasta && hasta >= hoy ? hasta : hoy, kg }];
  return fechas.map((fecha) => ({ fecha, kg: kg / fechas.length }));
}

const EPS = 0.5;

export function calcularPlan(
  producto: ParametrosProducto,
  existencias: ExistenciasPlan,
  demanda: DemandaPlan[],
  hoy: string,
  paradas: Set<string>,
  dias = 14,
  semanas = 8,
): PlanProducto {
  const T = dias + semanas * 7;
  const fechas = Array.from({ length: T }, (_, i) => sumarDias(hoy, i));
  const pedido = new Array<number>(T).fill(0);
  const sinFecha = new Array<number>(T).fill(0);
  let atrasadoKg = 0;
  let sinFechaKg = 0;
  let sinFechaSinPlazoKg = 0;
  let sinProgramarKg = 0;
  let fueraHorizonteKg = 0;
  let sinFechaHasta: string | null = null;
  const indice = (fecha: string) => diasEntre(hoy, fecha);

  for (const d of demanda) {
    if (d.producto_id !== producto.producto_id || !(d.kg > 0)) continue;
    if (d.origen === 'pedido') sinProgramarKg += d.kg;
    if (d.fecha == null) {
      const hasta = d.hasta ?? null;
      if (hasta && hasta < hoy) { atrasadoKg += d.kg; pedido[0]! += d.kg; continue; }
      sinFechaKg += d.kg;
      // Sin plazo: se cuenta el último día del horizonte, para que no se vuelva a vender.
      if (!hasta) { sinFechaSinPlazoKg += d.kg; pedido[T - 1]! += d.kg; sinFecha[T - 1]! += d.kg; continue; }
      if (!sinFechaHasta || hasta > sinFechaHasta) sinFechaHasta = hasta;
      const i = Math.min(indice(hasta), T - 1);
      if (indice(hasta) >= T) fueraHorizonteKg += d.kg;
      pedido[i]! += d.kg; sinFecha[i]! += d.kg;
      continue;
    }
    const i = indice(d.fecha);
    if (i < 0) { atrasadoKg += d.kg; pedido[0]! += d.kg; } else if (i < T) pedido[i]! += d.kg;
    else { fueraHorizonteKg += d.kg; pedido[T - 1]! += d.kg; }
  }

  const lib = Math.max(0, Math.round(producto.diasLiberacion));
  const cap = producto.capacidadKg == null ? Infinity : Math.max(0, Number(producto.capacidadKg) || 0);
  const seg = Math.max(0, producto.seguridadKg);
  const parada = fechas.map((f) => paradas.has(f));
  const hoyProducido = Math.max(0, existencias.producidoHoyKg ?? 0);
  // Capacidad de cada día: la del producto, la de ese día si hay paradas de línea o por horas, 0 en parada de planta;
  // hoy, menos lo ya producido.
  const capDia = fechas.map((f, i) => {
    if (parada[i]) return 0;
    const c = producto.capacidadPorFecha?.[f];
    const base = c == null ? cap : Math.max(0, Math.min(cap, c));
    return i === 0 ? Math.max(0, base - hoyProducido) : base;
  });
  // Lo congelado del plan aprobado, pero nunca más de lo que se puede ese día (una parada marcada después de aprobar
  // baja la capacidad): la diferencia queda como conflicto para cambiar el plan con motivo.
  const conflictosAprobado: PlanProducto['conflictosAprobado'] = [];
  const fijo = fechas.map((f, i) => {
    const kg = producto.fijo?.[f];
    if (kg == null) return null;
    const pedidoFijo = i === 0 ? Math.max(0, kg - hoyProducido) : Math.max(0, kg);
    const posible = Math.min(pedidoFijo, capDia[i]!);
    if (pedidoFijo - posible > EPS) conflictosAprobado.push({ fecha: f, aprobadoKg: kg, posibleKg: posible + (i === 0 ? hoyProducido : 0) });
    return posible;
  });

  // Liberación de lo en proceso: por lote, en su fecha; vencida = mañana (o hoy si se libera el mismo día).
  const n = T + lib + 1;
  const enProceso = new Array<number>(n).fill(0);
  const lotes = existencias.enProceso ?? (existencias.enProcesoKg > 0 ? [{ kg: existencias.enProcesoKg, liberaEn: null }] : []);
  for (const l of lotes) {
    if (!(l.kg > 0)) continue;
    const i = l.liberaEn ? Math.max(indice(l.liberaEn), Math.min(1, lib)) : lib;
    enProceso[Math.min(i, n - 1)]! += l.kg;
  }
  const enProcesoKg = lotes.reduce((t, l) => t + Math.max(0, l.kg), 0);

  const producir = new Array<number>(T).fill(0);
  const libera = [...enProceso];
  for (let p = 0; p < T; p++) {
    if (fijo[p] == null) continue;
    producir[p] = fijo[p]!;
    libera[p + lib]! += fijo[p]!;
  }

  const stockAl = (t: number, rel: number[]) => {
    let s = existencias.liberadoKg;
    for (let i = 0; i <= t; i++) s += rel[i]! - pedido[i]!;
    return s;
  };
  const programar = (p: number, falta: number) => {
    if (p < 0 || p >= T || fijo[p] != null) return 0;
    const q = Math.min(falta, capDia[p]! - producir[p]!);
    if (q <= EPS) return 0;
    producir[p]! += q;
    libera[p + lib]! += q;
    return q;
  };

  for (let t = 0; t < T; t++) {
    let porLlegar = 0;
    for (let i = t + 1; i < n; i++) porLlegar += libera[i]!;
    let falta = seg - (stockAl(t, libera) + porLlegar);
    if (falta <= EPS) continue;
    for (let p = Math.min(t - lib, T - 1); p >= 0 && falta > EPS; p--) falta -= programar(p, falta);
    for (let p = Math.max(0, t - lib + 1); p < T && falta > EPS; p++) falta -= programar(p, falta);
  }

  // Plan nivelado y lote mínimo (fase 3): solo adelantan producción (nunca la atrasan), así que lo que llegaba a
  // tiempo sigue llegando. Los días congelados no se tocan.
  const flexible = (p: number) => fijo[p] == null;
  let ritmoNiveladoKg: number | null = null;
  let extraPorLoteKg = 0;
  let loteMayorQueCapacidad = false;
  const loteMin = Math.max(0, Number(producto.loteMinimoKg) || 0);
  if (producto.nivelado || loteMin > 0) {
    if (producto.nivelado) {
      const necesario: number[] = [];
      let total = 0;
      for (let p = 0; p < T; p++) { if (flexible(p)) total += producir[p]!; necesario.push(total); }
      if (total > EPS) {
        const repartir = (r: number) => {
          const q = new Array<number>(T).fill(0);
          let resta = total;
          for (let p = 0; p < T && resta > EPS; p++) {
            if (!flexible(p)) continue;
            q[p] = Math.max(0, Math.min(capDia[p]!, r, resta));
            resta -= q[p]!;
          }
          return q;
        };
        const alcanza = (r: number) => {
          const q = repartir(r);
          let c = 0;
          for (let p = 0; p < T; p++) { c += q[p]!; if (c + EPS < necesario[p]!) return false; }
          return true;
        };
        // Repartir lo antes posible (r = total) siempre llega: es lo que más adelanta. Se busca el ritmo más bajo.
        let lo = 0, hi = total;
        for (let k = 0; k < 50 && hi - lo > 1; k++) { const m = (lo + hi) / 2; if (alcanza(m)) hi = m; else lo = m; }
        let r = Math.min(total, Math.ceil(hi / 100) * 100);
        while (r > 100 && alcanza(r - 100)) r -= 100;
        const q = repartir(r);
        for (let p = 0; p < T; p++) if (flexible(p)) producir[p] = q[p]!;
        ritmoNiveladoKg = r;
      }
    }
    if (loteMin > 0) {
      // Hoy cuenta lo ya producido en el día (la capacidad de hoy ya lo descuenta).
      const ya = (p: number) => (p === 0 ? hoyProducido : 0);
      for (let p = T - 1; p >= 0; p--) {
        if (!flexible(p) || producir[p]! <= EPS || producir[p]! + ya(p) + EPS >= loteMin) continue;
        let juntado = false;
        for (let d = p - 1; d >= 0; d--) {
          if (flexible(d) && producir[d]! > EPS && capDia[d]! - producir[d]! + EPS >= producir[p]!) {
            producir[d]! += producir[p]!; producir[p] = 0; juntado = true; break;
          }
        }
        if (juntado) continue;
        if (capDia[p]! + ya(p) + EPS < loteMin) { loteMayorQueCapacidad = true; continue; }
        // Antes de agregar kilos, se adelanta lo que los días siguientes hacen por encima del mínimo.
        let falta = loteMin - producir[p]! - ya(p);
        for (let d = p + 1; d < T && falta > EPS; d++) {
          if (!flexible(d)) continue;
          const q = Math.min(falta, producir[d]! - loteMin, capDia[p]! - producir[p]!);
          if (q <= EPS) continue;
          producir[d]! -= q; producir[p]! += q; falta -= q;
        }
        if (falta > EPS) { extraPorLoteKg += falta; producir[p]! += falta; }
      }
    }
    for (let i = 0; i < n; i++) libera[i] = enProceso[i]!;
    for (let p = 0; p < T; p++) libera[p + lib]! += producir[p]!;
  }

  const horizonte: DiaPlan[] = [];
  let quiebre: PlanProducto['quiebre'] = null;
  let tardeKg = 0;
  let tardeDesde: string | null = null;
  for (let t = 0; t < T; t++) {
    const stockKg = stockAl(t, libera);
    const stockSinPlanKg = stockAl(t, enProceso);
    if (!quiebre && stockSinPlanKg < -EPS) quiebre = { fecha: fechas[t]!, faltaKg: -stockSinPlanKg };
    if (stockKg < -EPS) { tardeKg = Math.max(tardeKg, -stockKg); tardeDesde ??= fechas[t]!; }
    horizonte.push({
      fecha: fechas[t]!, parada: parada[t]!, pedidoKg: pedido[t]!, sinFechaKg: sinFecha[t]!,
      producirKg: producir[t]!, liberaKg: libera[t]!, stockKg, stockSinPlanKg,
      metaKg: producir[t]! + (t === 0 ? hoyProducido : 0), congelado: fijo[t] != null,
    });
  }

  const listaSemanas: SemanaPlan[] = [];
  for (let k = 0; k < semanas; k++) {
    const desde = dias + k * 7;
    let pedidoKg = 0, producirKg = 0, paradasSemana = 0;
    for (let i = desde; i < desde + 7; i++) { pedidoKg += pedido[i]!; producirKg += producir[i]!; if (parada[i]) paradasSemana++; }
    listaSemanas.push({ desde: fechas[desde]!, hasta: fechas[desde + 6]!, pedidoKg, producirKg, parada: paradasSemana });
  }

  // Serie «a capacidad» (Etapa 3): se produce a capacidad cada día sin parada y se libera `lib` días después.
  let aCapacidad: DiaCapacidad[] | null = null;
  if (Number.isFinite(cap)) {
    aCapacidad = [];
    let stockCap = existencias.liberadoKg;
    for (let t = 0; t < T; t++) {
      stockCap += enProceso[t]!;
      const p = t - lib;
      if (p >= 0) stockCap += fijo[p] ?? capDia[p]!;
      stockCap -= pedido[t]!;
      aCapacidad.push({ fecha: fechas[t]!, parada: parada[t]!, pedidoKg: pedido[t]!, stockKg: stockCap });
    }
  }

  const dias14 = horizonte.slice(0, dias);
  const producirKg = producir.slice(0, dias).reduce((a, b) => a + b, 0);
  const ultimo = producir.slice(0, dias).map((q, i) => (q > EPS ? i : -1)).filter((i) => i >= 0).pop();
  return {
    producto, liberadoKg: existencias.liberadoKg, enProcesoKg, atrasadoKg, sinFechaKg, sinFechaHasta, sinFechaSinPlazoKg, sinProgramarKg,
    fueraHorizonteKg, conflictosAprobado,
    pedidosKg: pedido.slice(0, dias).reduce((a, b) => a + b, 0),
    producirKg, producirHasta: ultimo == null ? null : fechas[ultimo]!,
    diasPlanta: Number.isFinite(cap) && cap > 0 ? producirKg / cap : null, producidoHoyKg: hoyProducido,
    quiebre, tardeKg, tardeDesde, dias: dias14, horizonte, semanas: listaSemanas, aCapacidad, ritmoNiveladoKg, extraPorLoteKg, loteMayorQueCapacidad,
  };
}

/** Lo que se ve de las toneladas libres; se puede pasar al navegador (sin funciones). */
export interface ResumenLibres {
  /** null: el producto no tiene capacidad cargada (sin límite). */
  libresKg: number | null;
  /** Primer día del horizonte en que, aun produciendo a capacidad, el stock baja del stock de seguridad. */
  faltaDesde: string | null;
  /** Hay pedidos que ni a capacidad llegan a tiempo dentro del plazo: no se ofrece nada libre. */
  conAtraso?: boolean;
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
 * Toneladas libres para vender con entrega dentro de `dias` días (ATP): lo que se puede prometer sin dejar
 * sin producto a ningún pedido ya tomado, en ningún día del horizonte.
 * - Se proyecta el stock produciendo a capacidad (serie aCapacidad).
 * - Libres = el peor saldo desde el día `dias` hasta el fin del horizonte, menos el stock de seguridad (mín. 0):
 *   un pedido nuevo con entrega en el plazo baja el stock desde su entrega en adelante, así que no puede pasar
 *   el peor saldo de lo que viene después (aunque ese pedido posterior caiga fuera de los 30 días).
 * - Si dentro del plazo hay días con faltante aun a capacidad (pedidos que salen tarde), se avisa (conAtraso) y lo
 *   libre es lo que queda después de ponerse al día: entregaDesde da la fecha, siempre después del atraso.
 * - `topeKg` (opcional): tope por materia prima disponible convertida a producto.
 * Sin límite de capacidad: null.
 */
export function toneladasLibres(plan: PlanProducto, dias = 30, topeKg: number | null = null): ResumenLibres & { entregaDesde: (kg: number) => string | null } {
  const seguridadKg = Math.max(0, plan.producto.seguridadKg);
  const serieCap = plan.aCapacidad;
  if (!serieCap || serieCap.length === 0) return { libresKg: null, faltaDesde: null, seguridadKg, serie: [], entregaDesde: () => null };
  const h = Math.min(Math.max(1, Math.round(dias)), serieCap.length);
  const conAtraso = serieCap.slice(0, h).some((d) => d.stockKg < -EPS);
  let peor = Infinity;
  for (let i = h - 1; i < serieCap.length; i++) peor = Math.min(peor, serieCap[i]!.stockKg);
  let libresKg = Math.max(0, peor - seguridadKg);
  if (topeKg != null && Number.isFinite(topeKg)) libresKg = Math.min(libresKg, Math.max(0, topeKg));
  const falta = serieCap.find((d) => d.stockKg + EPS < seguridadKg);
  const serie = serieCap.map((d) => ({ fecha: d.fecha, stockKg: d.stockKg }));
  const resumen: ResumenLibres = { libresKg, faltaDesde: falta?.fecha ?? null, conAtraso, seguridadKg, serie };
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
export const fechaCorta = (fecha: string) => `${fecha.slice(8, 10)}/${fecha.slice(5, 7)}/${fecha.slice(0, 4)}`;
