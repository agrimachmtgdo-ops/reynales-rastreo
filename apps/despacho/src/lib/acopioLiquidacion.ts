/**
 * Fase 1 · C · Acopio de maní: precios de compra y liquidación a productores. Lógica pura, sin base de datos, para la
 * vista previa del panel. Es la misma cuenta que la base (acopio_linea_liquidacion, acopio_redondeo_linea,
 * acopio_equivalente en 20271203000100_acopio_precios_liquidacion.sql; descuentos por porcentaje de los kilos y
 * pactados con el productor, acopio_redondeo_linea_pct, en 20271209000100_acopio_descuentos_porcentaje.sql), que vuelve
 * a calcular todo al preparar, al enviar a revisión y al aprobar, y es la que guarda los importes.
 * Todo se cuenta en enteros (kg en centésimas, precios en diezmilésimas, importes en millonésimas) y se redondea UNA vez
 * por línea a 2 decimales (desde ,005 hacia arriba); el total es la suma de las líneas redondeadas.
 */
import { aUnidades } from './acopioCalidad.ts';

export type Moneda = 'USD' | 'BOB';
export const MONEDAS: Record<Moneda, { texto: string; simbolo: string }> = {
  USD: { texto: 'Dólares (USD)', simbolo: 'USD' },
  BOB: { texto: 'Bolivianos (Bs)', simbolo: 'Bs' },
};
export type MetodoReclasificacion = 'ninguno' | 'conteo' | 'distribucion';
export const METODOS: Record<MetodoReclasificacion, string> = {
  conteo: 'Por conteo de granos por onza (límite de cada calibre más la tolerancia; como el libro Excel)',
  distribucion: 'Por la distribución por calibre de la muestra',
  ninguno: 'Sin reclasificar (se paga el calibre declarado)',
};

/** Forma de un descuento por calidad: % de los kg por cada punto sobre el umbral, o monto fijo por kg. */
export type FormaDescuento = 'pct_kg_por_punto' | 'monto_kg';
export const FORMAS_DESCUENTO: Record<FormaDescuento, string> = {
  pct_kg_por_punto: 'Porcentaje de kilos por cada punto',
  monto_kg: 'Monto fijo por kg',
};
export type Descuento = {
  regla: string; nombre: string; rubro: string | null; umbral: number | null; monto_kg: number | null; moneda: Moneda; activo: boolean; orden: number;
  /** Sin dato (filas de antes de 20271209000100): monto_kg. */
  forma?: FormaDescuento; pct_por_punto?: number | null;
};
/**
 * Descuento pactado con el productor para una regla, con vigencia. activo false: el productor está exento de la regla.
 * Con activo, forma y umbral más pct_por_punto (porcentaje) o monto_kg y moneda (monto).
 */
export type DescuentoPactado = {
  id: string; regla: string; activo: boolean; forma: FormaDescuento | null; umbral: number | null; pct_por_punto: number | null;
  monto_kg: number | null; moneda: Moneda | null; vigente_desde: string; vigente_hasta: string | null;
};
/**
 * Límite de granos por onza de un calibre (a más granos, grano más chico: peor calibre) y si está exento. activo false:
 * calibre dado de baja en el producto; su límite vale para el microlote que lo declaró, pero no es destino de la
 * escalera hacia abajo (como en la base).
 */
export type CalibreLiquidacion = { clase_id: string; codigo: string; limite_conteo: number | null; exento: boolean; activo?: boolean };
export type ReglasLiquidacion = {
  metodo: MetodoReclasificacion; tolerancia: number; conteoRubro: string | null; pendienteBloquea: boolean;
  descuentos: Descuento[];
  /** Calibres del producto que se acopia con su límite (sin fila: sin límite, no exento), también los inactivos con fila. */
  calibres: CalibreLiquidacion[];
};
export type PrecioCompra = {
  id: string; clase_id: string | null; moneda: Moneda; precio_kg: number; vigente_desde: string; vigente_hasta: string | null;
};
export type CalidadMicrolote = {
  origen: 'microlote' | 'boleta'; valores: Record<string, number>; calibres: { clase_id: string; codigo: string; pct: number }[];
} | null;
export type MicroloteLiquidar = {
  id: string; codigo: string; kg: number; estado: string; clase_id: string | null; clase: string | null;
  boleta_id: string; boleta_numero: number; fecha: string; calidad: CalidadMicrolote;
  /** Precio pactado de la boleta (gerencia), o null. */
  pactado?: PrecioPactado | null;
  /** Descuentos pactados del productor de la boleta (todas las vigencias); vale el vigente en la fecha de la boleta. */
  descuentosPactados?: DescuentoPactado[];
};
export type PrecioPactado = { precio_kg: number; moneda: Moneda; motivo: string };

export type Reclasificacion = 'conforme' | 'reclasificado' | 'fuera_escala' | 'reparto' | 'exento' | 'sin_regla' | 'rechazado';
export const RECLASIFICACIONES: Record<Reclasificacion, string> = {
  conforme: 'Calibre conforme',
  reclasificado: 'Reclasificado hacia abajo',
  fuera_escala: 'Fuera de escala: se paga el peor calibre',
  reparto: 'Repartido por calibre',
  exento: 'Calibre exento',
  sin_regla: 'Sin reclasificar',
  rechazado: 'Rechazado: no se paga',
};

/** Un tramo de la línea: kg pagados a un precio. precio_id null y pactado true: el precio pactado de la boleta. */
export type Tramo = {
  clase_id: string | null; codigo: string | null; kg: number; precio_id: string | null; moneda: Moneda; precio_kg: number; pactado?: boolean; motivo?: string;
};
/**
 * Un descuento de la línea. forma null: exento (pactado). pct_aplicado: % de los kg por esta regla (puntos sobre el
 * umbral × pct_por_punto); kg_descontados: kg × pct_aplicado / 100 (tope 100 %), a 0,01 kg. origen: la regla general o
 * el pactado con el productor (pactado_id). Las líneas guardadas antes de 20271209000100 no traen forma ni origen.
 */
export type DescuentoLinea = {
  regla: string; nombre: string; rubro: string | null; valor: number | null; umbral: number | null; monto_kg: number | null; moneda: Moneda | null;
  aplica: boolean; forma: FormaDescuento | null; pct_por_punto: number | null; pct_aplicado: number; kg_descontados: number;
  origen: 'general' | 'pactado'; pactado_id: string | null; exento: boolean;
};
export type LineaLiquidacion = {
  microlote_id: string; codigo: string; boleta_id: string; boleta_numero: number; kg: number; estado: string;
  clase_declarada: string | null; clase_liquidada: string | null; reclasificacion: Reclasificacion;
  tramos: Tramo[]; descuentos: DescuentoLinea[]; importe_bruto: number; importe: number; notas: string[];
  regla_calibre: Record<string, unknown> | null;
  /** % de los kg descontado (suma de los descuentos por porcentaje, tope 100 %). */
  pct_descontado: number;
  /** kg × pct_descontado / 100, a 0,01 kg (informativo: el importe sale del porcentaje). */
  kg_descontados: number;
  /** kg − kg_descontados (0 si está rechazado). */
  kg_pagados: number;
};
export type ResultadoLinea = { linea: LineaLiquidacion } | { bloqueo: string };

// ---------------------------------------------------------------------------
// Redondeo exacto (como la base)
// ---------------------------------------------------------------------------

const B = (n: number, decimales: number) => BigInt(aUnidades(n, decimales));
/** División entera redondeada desde ,5 hacia arriba (num y den positivos). */
const redondeo = (num: bigint, den: bigint) => (2n * num + den) / (2n * den);

/**
 * Importe de una línea con descuentos por porcentaje (como acopio_redondeo_linea_pct de la base): (propia × f − dPropia)
 * + (otra × f − dOtra) convertido, con f = 1 − pct / 100. Montos en millonésimas; pct en millonésimas de punto (100 % =
 * 100.000.000). Todo en enteros y redondeado UNA vez. Negativo → 0. Con pct 0 da lo mismo que redondeoLinea.
 */
export function redondeoLineaPct(propiaMillon: bigint, otraMillon: bigint, dPropiaMillon: bigint, dOtraMillon: bigint, pctMillon: bigint,
  moneda: Moneda, tipoCambio: number): number {
  const p = pctMillon < 0n ? 0n : pctMillon > 100_000_000n ? 100_000_000n : pctMillon;
  const f = 100_000_000n - p;
  const a = propiaMillon * f - dPropiaMillon * 100_000_000n;
  const d = otraMillon * f - dOtraMillon * 100_000_000n;
  const t = B(tipoCambio, 4);
  const den = t * 10_000_000_000_000_000n;
  const num = a * t * 10000n + (moneda === 'BOB' ? d * t * t : d * 100000000n);
  if (num <= 0n) return 0;
  return Number(redondeo(num, den)) / 100;
}

/** Pactado del productor para una regla vigente en una fecha (AAAA-MM-DD), o null. */
export function descuentoPactadoVigente(pactados: DescuentoPactado[] | undefined, regla: string, fecha: string): DescuentoPactado | null {
  return (pactados ?? [])
    .filter((p) => p.regla === regla && p.vigente_desde <= fecha && (p.vigente_hasta == null || p.vigente_hasta >= fecha))
    .sort((a, b) => (a.vigente_desde < b.vigente_desde ? 1 : -1))[0] ?? null;
}

/**
 * Importe de una línea a 2 decimales en la moneda de la liquidación: lo propio (ya en esa moneda) más lo otro
 * convertido con el tipo de cambio (Bs por USD). Ambos en millonésimas (kg × precio). Negativo → 0.
 */
export function redondeoLinea(propiaMillon: bigint, otraMillon: bigint, moneda: Moneda, tipoCambio: number): number {
  const t = B(tipoCambio, 4);
  const den = t * 100000000n;
  const num = propiaMillon * t * 10000n + (moneda === 'BOB' ? otraMillon * t * t : otraMillon * 100000000n);
  if (num <= 0n) return 0;
  return Number(redondeo(num, den)) / 100;
}

/** El total en la otra moneda, a 2 decimales (USD → Bs: × tipo de cambio; Bs → USD: ÷ tipo de cambio). */
export function equivalente(total: number, moneda: Moneda, tipoCambio: number): number {
  const c = B(total, 2);
  const t = B(tipoCambio, 4);
  if (c <= 0n) return 0;
  return Number(moneda === 'USD' ? redondeo(c * t, 10000n) : redondeo(c * 10000n, t)) / 100;
}

// ---------------------------------------------------------------------------
// Precios
// ---------------------------------------------------------------------------

/** Precio vigente de un calibre en una fecha (AAAA-MM-DD), o null. */
export function precioVigente(precios: PrecioCompra[], claseId: string | null, fecha: string): PrecioCompra | null {
  return precios
    .filter((p) => p.clase_id === claseId && p.vigente_desde <= fecha && (p.vigente_hasta == null || p.vigente_hasta >= fecha))
    .sort((a, b) => (a.vigente_desde < b.vigente_desde ? 1 : -1))[0] ?? null;
}

/** Día anterior de una fecha AAAA-MM-DD. */
export function diaAnterior(fecha: string): string {
  const d = new Date(`${fecha}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() - 1);
  return d.toISOString().slice(0, 10);
}

/**
 * Error de un precio nuevo contra los que ya hay (como guardar_precio_acopio): el precio abierto del calibre que empezó
 * antes se cierra el día anterior; cualquier otro solape no se acepta. null si se puede guardar.
 */
export function errorSolapePrecio(precios: PrecioCompra[], claseId: string | null, desde: string, hasta: string | null): string | null {
  for (const p of precios.filter((x) => x.clase_id === claseId)) {
    const cerrado = p.vigente_hasta == null && p.vigente_desde < desde ? diaAnterior(desde) : p.vigente_hasta;
    const fin = cerrado ?? '9999-12-31';
    if (p.vigente_desde <= (hasta ?? '9999-12-31') && desde <= fin) {
      return `Ya hay un precio de ese calibre vigente del ${fechaCorta(p.vigente_desde)} al ${p.vigente_hasta ? fechaCorta(p.vigente_hasta) : 'hoy (sin fecha de cierre)'}: elija otras fechas o cierre ese precio.`;
    }
  }
  return null;
}

export const fechaCorta = (iso: string) => {
  const [a, m, d] = iso.slice(0, 10).split('-');
  return `${d}/${m}/${a}`;
};

// ---------------------------------------------------------------------------
// Una línea (un microlote)
// ---------------------------------------------------------------------------

const textoNumero = (n: number) => String(Number(n.toFixed(6))).replace('.', ',');

/** Línea de un microlote, o el motivo por el que no se liquida. Ver el encabezado de la migración (puntos 2 y 3). */
export function calcularLinea(m: MicroloteLiquidar, reglas: ReglasLiquidacion, precios: PrecioCompra[], moneda: Moneda, tipoCambio: number): ResultadoLinea {
  const base = {
    microlote_id: m.id, codigo: m.codigo, boleta_id: m.boleta_id, boleta_numero: m.boleta_numero, kg: m.kg, estado: m.estado,
    clase_declarada: m.clase,
  };
  const notas: string[] = [];
  if (m.estado === 'rechazado') {
    return { linea: { ...base, clase_liquidada: null, reclasificacion: 'rechazado', tramos: [], descuentos: [], importe_bruto: 0, importe: 0,
      pct_descontado: 0, kg_descontados: 0, kg_pagados: 0, notas: ['Rechazado por gerencia: no se paga.'], regla_calibre: null } };
  }
  if (m.estado === 'retenido') return { bloqueo: `${m.codigo} está retenido por aflatoxina: espera la decisión de gerencia.` };
  if (m.estado === 'anulado') return { bloqueo: `${m.codigo} está anulado.` };
  if (m.estado === 'pendiente_laboratorio') {
    if (reglas.pendienteBloquea) return { bloqueo: `${m.codigo} espera su resultado de laboratorio.` };
    notas.push('Pendiente de laboratorio: se liquida porque la configuración lo permite.');
  }

  const q = m.calidad;
  const tol = B(reglas.tolerancia, 2);
  const calibre = (id: string | null) => reglas.calibres.find((c) => c.clase_id === id) ?? null;
  const declarado = calibre(m.clase_id);
  const limD = declarado?.limite_conteo ?? null;
  let reclas: Reclasificacion;
  let regla: Record<string, unknown> | null = null;
  let partes: { clase_id: string | null; codigo: string | null; kg: number }[] = [];
  let destino = { clase_id: m.clase_id, codigo: m.clase };
  // Los calibres activos de la escalera, ordenados del mejor (límite menor) al peor.
  const escalera = reglas.calibres.filter((c) => c.activo !== false && !c.exento && c.limite_conteo != null)
    .sort((a, b) => (a.limite_conteo! - b.limite_conteo!) || (a.codigo < b.codigo ? -1 : a.codigo > b.codigo ? 1 : 0));

  if (m.clase_id == null || reglas.metodo === 'ninguno') {
    reclas = 'sin_regla';
  } else if (declarado?.exento) {
    reclas = 'exento';
  } else if (limD == null || (reglas.metodo === 'conteo' && !reglas.conteoRubro)) {
    reclas = 'sin_regla';
  } else if (reglas.metodo === 'conteo') {
    const conteo = q?.valores[reglas.conteoRubro!];
    if (conteo == null) {
      return { bloqueo: `${m.codigo}: falta «${reglas.conteoRubro}» (conteo de granos para verificar el calibre) en su análisis de calidad.` };
    }
    const cabe = (limite: number) => B(conteo, 3) * 10000n <= B(limite, 3) * (10000n + tol);
    regla = { metodo: 'conteo', rubro: reglas.conteoRubro, conteo, limite: limD, tolerancia_pct: reglas.tolerancia,
      limite_tolerancia: Number(redondeo(B(limD, 3) * (10000n + tol), 1000n)) / 10000 };
    if (cabe(limD)) {
      reclas = 'conforme';
    } else {
      // Hacia abajo: el primer calibre de límite mayor cuyo límite con tolerancia acomoda el conteo.
      let r = escalera.find((c) => c.limite_conteo! > limD && cabe(c.limite_conteo!));
      if (r) {
        reclas = 'reclasificado';
      } else {
        // Pasa incluso al peor calibre con tolerancia: se paga el peor calibre («4*» del libro).
        r = [...escalera].reverse().find((c) => c.limite_conteo! >= limD);
        if (!r) {
          // El declarado está inactivo y no queda ningún calibre activo igual o peor con límite: no hay a qué bajarlo.
          return { bloqueo: `${m.codigo}: el conteo ${textoNumero(conteo)} pasa el límite del calibre ${m.clase ?? '—'} y no hay un calibre activo igual o peor con límite para pagarlo: revise los límites de calibre en Precios y reglas.` };
        }
        reclas = 'fuera_escala';
      }
      destino = { clase_id: r.clase_id, codigo: r.codigo };
      regla.limite_liquidado = r.limite_conteo;
    }
  } else {
    if (!q || q.calibres.length === 0) return { bloqueo: `${m.codigo}: falta la distribución por calibre en su análisis de calidad.` };
    const suma = q.calibres.reduce((a, c) => a + B(c.pct, 2), 0n);
    const pctD = q.calibres.filter((c) => c.clase_id === m.clase_id).reduce((a, c) => a + B(c.pct, 2), 0n);
    if (suma <= 0n) return { bloqueo: `${m.codigo}: la distribución por calibre de su análisis suma 0 %.` };
    regla = { metodo: 'distribucion', tolerancia_pct: reglas.tolerancia, pct_declarado: Number(pctD) / 100, pct_total: Number(suma) / 100, limite: limD };
    if (pctD * 10000n >= (10000n - tol) * suma) {
      reclas = 'conforme';
    } else {
      // Reparto de los kg (en centésimas) por el mayor resto: cada parte su piso y las centésimas que sobran (siempre
      // menos que las partes) a las de mayor resto, en el orden de la muestra. Nada queda negativo y suman el microlote.
      const kgc = B(m.kg, 2);
      const usados = q.calibres.filter((c) => B(c.pct, 2) > 0n).map((c, n) => {
        const prod = kgc * B(c.pct, 2);
        return { c, n, piso: prod / suma, resto: prod % suma };
      });
      const sobra = kgc - usados.reduce((a, u) => a + u.piso, 0n);
      const porResto = [...usados].sort((a, b) => (a.resto === b.resto ? a.n - b.n : a.resto > b.resto ? -1 : 1));
      const extra = new Set(porResto.slice(0, Number(sobra)).map((u) => u.n));
      const juntos: { clase_id: string | null; codigo: string | null; kgc: bigint }[] = [];
      usados.forEach(({ c, n, piso }) => {
        const parte = piso + (extra.has(n) ? 1n : 0n);
        if (parte <= 0n) return;
        const cal = calibre(c.clase_id);
        // Se paga como el declarado (nunca hacia arriba): la parte del propio calibre, la de un calibre mejor (límite
        // menor) y la de un calibre no exento SIN límite cargado (no se sabe si es mejor o peor). Las de un calibre peor
        // y las de un calibre exento (Partido) se pagan a su propio precio.
        const comoDeclarado = c.clase_id === m.clase_id || (!(cal?.exento ?? false) && (cal?.limite_conteo == null || cal.limite_conteo < limD));
        const a = comoDeclarado ? { clase_id: m.clase_id, codigo: m.clase } : { clase_id: c.clase_id, codigo: c.codigo };
        const ya = juntos.find((j) => j.clase_id === a.clase_id && j.codigo === a.codigo);
        if (ya) ya.kgc += parte; else juntos.push({ ...a, kgc: parte });
      });
      if (juntos.length === 1 && juntos[0]!.clase_id === m.clase_id) {
        reclas = 'conforme';
      } else {
        reclas = 'reparto';
        partes = juntos.map((j) => ({ clase_id: j.clase_id, codigo: j.codigo, kg: Number(j.kgc) / 100 }));
      }
    }
  }
  if (partes.length === 0) partes = [{ clase_id: destino.clase_id, codigo: destino.codigo, kg: m.kg }];

  let propia = 0n;
  let otra = 0n;
  const tramos: Tramo[] = [];
  const pp = m.pactado ?? null;
  if (pp && (reclas === 'conforme' || reclas === 'exento' || reclas === 'sin_regla')) {
    // Precio pactado de la boleta: solo para lo que se paga al calibre declarado.
    const monto = B(m.kg, 2) * B(pp.precio_kg, 4);
    if (pp.moneda === moneda) propia = monto; else otra = monto;
    tramos.push({ ...partes[0]!, precio_id: null, pactado: true, moneda: pp.moneda, precio_kg: pp.precio_kg, motivo: pp.motivo });
    notas.push(`Precio pactado de la boleta: ${textoNumero(pp.precio_kg)} ${MONEDAS[pp.moneda].simbolo}/kg.`);
  } else if (pp) {
    notas.push('La boleta tiene precio pactado, pero este microlote se reclasificó: se paga con la tabla de precios.');
  }
  // Precios vigentes en la fecha de la boleta.
  for (const p of tramos.length > 0 ? [] : partes) {
    const pr = precioVigente(precios, p.clase_id, m.fecha);
    if (!pr) {
      return { bloqueo: `${m.codigo}: no hay precio de compra vigente para ${p.codigo ? `el calibre ${p.codigo}` : 'el producto'} al ${fechaCorta(m.fecha)}.` };
    }
    const monto = B(p.kg, 2) * B(pr.precio_kg, 4);
    if (pr.moneda === moneda) propia += monto; else otra += monto;
    tramos.push({ ...p, precio_id: pr.id, moneda: pr.moneda, precio_kg: pr.precio_kg });
  }

  // Descuentos por calidad, sobre todos los kg del microlote: el pactado del productor vigente en la fecha de la boleta
  // o, si no hay, la regla general (si está prendida). Un pactado exento no descuenta (ni pide el dato del análisis).
  let dPropia = 0n;
  let dOtra = 0n;
  let pctSuma = 0n; // millonésimas de punto
  const kgc = B(m.kg, 2);
  const descuentos: DescuentoLinea[] = [];
  for (const d of [...reglas.descuentos].sort((a, b) => a.orden - b.orden)) {
    const dp = descuentoPactadoVigente(m.descuentosPactados, d.regla, m.fecha);
    if (!dp && !d.activo) continue;
    if (dp && !dp.activo) {
      const v = d.rubro ? q?.valores[d.rubro] : undefined;
      descuentos.push({ regla: d.regla, nombre: d.nombre, rubro: d.rubro, valor: v ?? null, umbral: null, forma: null, monto_kg: null, moneda: null,
        pct_por_punto: null, aplica: false, exento: true, pct_aplicado: 0, kg_descontados: 0, origen: 'pactado', pactado_id: dp.id });
      notas.push(`Exento del descuento por ${d.nombre.toLowerCase()} (pactado con el productor).`);
      continue;
    }
    const forma: FormaDescuento = dp ? dp.forma! : (d.forma ?? 'monto_kg');
    const umbral = dp ? dp.umbral! : d.umbral ?? 0;
    const pct = forma === 'pct_kg_por_punto' ? (dp ? dp.pct_por_punto : d.pct_por_punto) ?? 0 : null;
    const montoKg = forma === 'monto_kg' ? (dp ? dp.monto_kg : d.monto_kg) ?? 0 : null;
    const dMoneda = forma === 'monto_kg' ? (dp ? dp.moneda : d.moneda) ?? 'USD' : null;
    const valor = d.rubro ? q?.valores[d.rubro] : undefined;
    if (valor == null) {
      return { bloqueo: `${m.codigo}: falta «${d.rubro}» en su análisis de calidad (descuento por ${d.nombre.toLowerCase()}).` };
    }
    const aplica = B(valor, 3) > B(umbral, 3);
    let pctAp = 0n;
    let kgD = 0n;
    if (aplica) {
      if (forma === 'pct_kg_por_punto') {
        // Por cada punto sobre el umbral, pct_por_punto % de los kg (en millonésimas de punto: milésimas × milésimas).
        pctAp = (B(valor, 3) - B(umbral, 3)) * B(pct!, 3);
        pctSuma += pctAp;
        kgD = redondeo(kgc * (pctAp > 100_000_000n ? 100_000_000n : pctAp), 100_000_000n);
      } else {
        const monto = kgc * B(montoKg!, 4);
        if (dMoneda === moneda) dPropia += monto; else dOtra += monto;
      }
    }
    descuentos.push({ regla: d.regla, nombre: d.nombre, rubro: d.rubro, valor, umbral, forma, monto_kg: montoKg, moneda: dMoneda, pct_por_punto: pct,
      aplica, exento: false, pct_aplicado: Number(pctAp) / 1_000_000, kg_descontados: Number(kgD) / 100, origen: dp ? 'pactado' : 'general',
      pactado_id: dp?.id ?? null });
  }
  // Los porcentajes se suman, con tope en 100 %.
  const pctTotal = pctSuma > 100_000_000n ? 100_000_000n : pctSuma;
  if (pctSuma > 100_000_000n) notas.push(`Los descuentos por porcentaje suman ${textoNumero(Number(pctSuma) / 1_000_000)} %: se descuenta el 100 %.`);
  const kgDesc = redondeo(kgc * pctTotal, 100_000_000n);

  const bruto = redondeoLinea(propia, otra, moneda, tipoCambio);
  const importe = redondeoLineaPct(propia, otra, dPropia, dOtra, pctTotal, moneda, tipoCambio);
  if (importe === 0 && bruto > 0) notas.push('Los descuentos superan el precio: la línea queda en 0.');
  return {
    linea: {
      ...base, reclasificacion: reclas, clase_liquidada: reclas === 'reparto' ? tramos.map((t) => t.codigo).join(' + ') : destino.codigo,
      tramos, descuentos, importe_bruto: bruto, importe, notas, regla_calibre: regla,
      pct_descontado: Number(pctTotal) / 1_000_000, kg_descontados: Number(kgDesc) / 100, kg_pagados: Number(kgc - kgDesc) / 100,
    },
  };
}

// ---------------------------------------------------------------------------
// Una liquidación (varias boletas de un productor)
// ---------------------------------------------------------------------------

export type BoletaLiquidar = {
  id: string; numero: number; neto_kg: number;
  /** Microlotes sin anular, en orden. */
  microlotes: (MicroloteLiquidar & { liquidacion?: { numero: number; estado: string } | null })[];
};
export type CalculoLiquidacion = {
  lineas: LineaLiquidacion[]; bloqueos: string[]; total: number; total_kg: number; total_otra_moneda: number;
};

/** Como acopio_calculo_liquidacion: boletas en orden de número, microlotes en su orden. */
export function calcularLiquidacion(boletas: BoletaLiquidar[], reglas: ReglasLiquidacion, precios: PrecioCompra[], moneda: Moneda, tipoCambio: number): CalculoLiquidacion {
  const lineas: LineaLiquidacion[] = [];
  const bloqueos: string[] = [];
  let centavos = 0;
  let kgc = 0;
  for (const b of [...boletas].sort((x, y) => x.numero - y.numero)) {
    if (b.microlotes.length === 0) {
      bloqueos.push(`La boleta ${b.numero} no tiene microlotes: divídala antes de liquidar.`);
      continue;
    }
    const kgMl = b.microlotes.reduce((a, m) => a + aUnidades(m.kg, 2), 0);
    const neto = aUnidades(b.neto_kg, 2);
    if (kgMl < neto) {
      bloqueos.push(`La boleta ${b.numero} tiene ${textoNumero((neto - kgMl) / 100)} kg sin microlote (neto ${textoNumero(b.neto_kg)} kg): arme sus microlotes antes de liquidar.`);
    }
    for (const m of b.microlotes) {
      if (m.liquidacion) {
        bloqueos.push(`${m.codigo} ya está en la liquidación ${m.liquidacion.numero} (${m.liquidacion.estado.replace('_', ' ')}).`);
        continue;
      }
      const r = calcularLinea(m, reglas, precios, moneda, tipoCambio);
      if ('bloqueo' in r) { bloqueos.push(r.bloqueo); continue; }
      lineas.push(r.linea);
      centavos += aUnidades(r.linea.importe, 2);
      if (r.linea.estado !== 'rechazado') kgc += aUnidades(r.linea.kg, 2);
    }
  }
  const total = centavos / 100;
  return { lineas, bloqueos, total, total_kg: kgc / 100, total_otra_moneda: equivalente(total, moneda, tipoCambio) };
}

// ---------------------------------------------------------------------------
// Textos
// ---------------------------------------------------------------------------

export type EstadoLiquidacion = 'borrador' | 'en_revision' | 'aprobada' | 'anulada';
export const ESTADOS_LIQUIDACION: Record<EstadoLiquidacion, { texto: string; clase: string }> = {
  borrador: { texto: 'Borrador', clase: 'gris' },
  en_revision: { texto: 'En revisión', clase: 'oro' },
  aprobada: { texto: 'Aprobada', clase: '' },
  anulada: { texto: 'Anulada', clase: 'rojo' },
};
export const textoEstadoLiquidacion = (e: string) => ESTADOS_LIQUIDACION[e as EstadoLiquidacion]?.texto ?? e;
export const claseEstadoLiquidacion = (e: string) => ESTADOS_LIQUIDACION[e as EstadoLiquidacion]?.clase ?? '';
export const numeroLiquidacion = (n: number) => `L-${String(n).padStart(5, '0')}`;

/** «1.077,28 USD» o «941,24 Bs». */
export function montoTexto(n: number | null | undefined, moneda: Moneda | string): string {
  if (n == null || !Number.isFinite(Number(n))) return '—';
  const t = Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  return `${t} ${MONEDAS[moneda as Moneda]?.simbolo ?? moneda}`;
}

/** «1,2 USD/kg» (precio por kg, hasta 4 decimales). */
export function precioTexto(n: number, moneda: Moneda | string): string {
  return `${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 4 })} ${MONEDAS[moneda as Moneda]?.simbolo ?? moneda}/kg`;
}

/** Explicación corta de la regla de calibre de una línea, para la pantalla y el PDF. */
export function textoRegla(l: Pick<LineaLiquidacion, 'reclasificacion' | 'regla_calibre' | 'clase_declarada' | 'clase_liquidada'>): string {
  const r = l.regla_calibre as { metodo?: string; conteo?: number; limite_tolerancia?: number; pct_declarado?: number; tolerancia_pct?: number } | null;
  switch (l.reclasificacion) {
    case 'conforme':
      return r?.metodo === 'conteo' ? `Conteo ${textoNumero(Number(r.conteo))} ≤ ${textoNumero(Number(r.limite_tolerancia))}: conforme`
        : r?.metodo === 'distribucion' ? `${textoNumero(Number(r.pct_declarado))} % del calibre declarado: conforme` : 'Conforme';
    case 'reclasificado':
      return `Conteo ${textoNumero(Number(r?.conteo))} > ${textoNumero(Number(r?.limite_tolerancia))}: baja de ${l.clase_declarada} a ${l.clase_liquidada}`;
    case 'fuera_escala':
      return `Conteo ${textoNumero(Number(r?.conteo))}: pasa todos los calibres, se paga ${l.clase_liquidada}`;
    case 'reparto':
      return `${textoNumero(Number(r?.pct_declarado))} % del calibre declarado (menos de ${textoNumero(100 - Number(r?.tolerancia_pct))} %): se reparte`;
    default:
      return RECLASIFICACIONES[l.reclasificacion] ?? l.reclasificacion;
  }
}

/** «3 %» o «1,5 %» (porcentaje descontado, hasta 6 decimales). */
export const pctTexto = (n: number) => `${textoNumero(n)} %`;

/** Texto corto de un descuento de una línea, para la pantalla, el PDF y el Excel. */
export function textoDescuentoLinea(d: Pick<DescuentoLinea, 'nombre' | 'valor' | 'umbral' | 'forma' | 'pct_por_punto' | 'monto_kg' | 'moneda' | 'aplica'
  | 'pct_aplicado' | 'kg_descontados' | 'exento' | 'origen'> & { origen?: string | null; exento?: boolean | null; forma?: FormaDescuento | null }): string {
  const pactado = d.origen === 'pactado' ? ' (pactado)' : '';
  if (d.exento) return `${d.nombre}: exento${pactado}`;
  const valor = d.valor == null ? '—' : textoNumero(d.valor);
  if ((d.forma ?? 'monto_kg') === 'pct_kg_por_punto') {
    const regla = `${textoNumero(Number(d.pct_por_punto ?? 0))} % por punto desde ${textoNumero(Number(d.umbral ?? 0))}`;
    return d.aplica
      ? `${d.nombre} ${valor} (${regla})${pactado}: −${pctTexto(Number(d.pct_aplicado ?? 0))} = ${textoNumero(Number(d.kg_descontados ?? 0))} kg`
      : `${d.nombre} ${valor} (${regla})${pactado}: no aplica`;
  }
  const regla = `> ${textoNumero(Number(d.umbral ?? 0))} → ${precioTexto(Number(d.monto_kg ?? 0), d.moneda ?? 'USD')}`;
  return `${d.nombre} ${valor} (${regla})${pactado}: ${d.aplica ? 'aplica' : 'no aplica'}`;
}
