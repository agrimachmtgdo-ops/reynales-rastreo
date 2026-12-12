import { nombreTipoTarifa, type TipoTarifa } from './tarifas';
/**
 * Reportes R6: costo del flete. La base devuelve un camión por fila (public.reporte_costos),
 * ya en bolivianos; aquí se suma por misión, ruta, transportista, cliente y mes.
 *
 * Costo por tonelada: solo con las misiones que tienen costo en TODOS sus camiones y todos ellos
 * salieron en el período (si falta uno, su costo saldría bajo y engañaría el promedio).
 * R2a (decisión 8): cada camión cuenta en el mes de su salida, como en «Viajes y costos».
 * Las toneladas de una misión son las del tramo 1 (con transbordo no se cuentan dos veces).
 */
import { hoyBolivia } from './reportes';

export interface CamionCosto {
  asignacion_id: string;
  mision_id: string;
  mision_codigo: string;
  tramo: number;
  ultimo_tramo: number;
  cliente_id: string;
  cliente: string;
  origen: string;
  destino: string;
  pais: string;
  /** R2a (decisión 8): el costo se corta por la salida de cada camión. */
  salida: string;
  /** Entrega de la misión (null si aún no entregó). */
  entrega: string | null;
  /** Camiones vivos de toda la misión (para saber si está completa en el período). */
  camiones_mision?: number;
  transportista_id: string;
  transportista: string;
  placa: string | null;
  toneladas: number | null;
  tarifa: number | null;
  tarifa_tipo: string | null;
  moneda: 'BOB' | 'USD' | null;
  costo_tarifa_bs: number | null;
  /** R7a: de dónde sale la tarifa (null sin la migración o sin tarifa). */
  origen_tarifa?: 'directo' | 'solicitud' | null;
  costo_tarifa_usd?: number | null;
  ajuste: number | null;
  ajuste_moneda: 'BOB' | 'USD';
  ajuste_motivo: string | null;
  ajuste_bs: number | null;
  costo_bs: number | null;
  ajuste_usd?: number | null;
  costo_usd?: number | null;
  /** Bs por dólar del día del viaje (solo referencia; null sin la migración). */
  tipo_cambio?: number | null;
  sin_tarifa: boolean;
}

export interface MisionCosto {
  id: string;
  codigo: string;
  cliente_id: string;
  cliente: string;
  ruta: string;
  salida: string;
  costo: number;
  toneladas: number;
  camiones: number;
  sinCosto: number;
  completa: boolean;
}

export interface ResumenCostos {
  total: number;
  camiones: number;
  sinTarifa: number;
  sinCosto: number;
  pctSinTarifa: number | null;
  misiones: number;
  misionesCompletas: number;
  toneladas: number;
  toneladasCompletas: number;
  costoPorTn: number | null;
  costoPorViaje: number | null;
  /** En dólares (null si la base aún no los devuelve). */
  totalUsd: number | null;
  costoPorTnUsd: number | null;
  costoPorViajeUsd: number | null;
}

export interface GrupoCosto {
  id: string;
  nombre: string;
  costo: number;
  viajes: number;
  toneladas: number;
  sinCosto: number;
  costoPorTn: number | null;
}

const n = (v: unknown) => (v === null || v === undefined ? null : Number(v));

/** Normaliza lo que devuelve la base (los numéricos de jsonb ya vienen como número, pero por si acaso). */
export function leerCamiones(valor: unknown): CamionCosto[] {
  const lista = Array.isArray(valor) ? valor : [];
  return lista.map((x) => {
    const c = x as CamionCosto;
    return {
      ...c,
      tramo: Number(c.tramo ?? 1),
      ultimo_tramo: Number(c.ultimo_tramo ?? 1),
      toneladas: n(c.toneladas), tarifa: n(c.tarifa), costo_tarifa_bs: n(c.costo_tarifa_bs),
      ajuste: n(c.ajuste), ajuste_bs: n(c.ajuste_bs), costo_bs: n(c.costo_bs),
      costo_tarifa_usd: n(c.costo_tarifa_usd), ajuste_usd: n(c.ajuste_usd), costo_usd: n(c.costo_usd), tipo_cambio: n(c.tipo_cambio), origen_tarifa: c.origen_tarifa ?? null,
      ajuste_moneda: c.ajuste_moneda ?? 'BOB', sin_tarifa: !!c.sin_tarifa,
    };
  });
}

/** Una fila por misión. */
export function misionesDe(camiones: CamionCosto[]): MisionCosto[] {
  const mapa = new Map<string, MisionCosto>();
  for (const c of camiones) {
    let m = mapa.get(c.mision_id);
    if (!m) {
      m = { id: c.mision_id, codigo: c.mision_codigo, cliente_id: c.cliente_id, cliente: c.cliente, ruta: `${c.origen} → ${c.destino}`,
        salida: c.salida, costo: 0, toneladas: 0, camiones: 0, sinCosto: 0, completa: true };
      mapa.set(c.mision_id, m);
    }
    m.camiones++;
    if (c.costo_bs === null) { m.sinCosto++; m.completa = false; } else m.costo += c.costo_bs;
    if (c.tramo === 1) m.toneladas += c.toneladas ?? 0;
    if (c.salida < m.salida) m.salida = c.salida;
  }
  // Una misión con camiones que salieron fuera del período no está completa en él.
  const total = new Map<string, number>();
  for (const c of camiones) if (c.camiones_mision !== undefined) total.set(c.mision_id, c.camiones_mision);
  for (const m of mapa.values()) if ((total.get(m.id) ?? m.camiones) > m.camiones) m.completa = false;
  return [...mapa.values()];
}

const porTn = (costo: number, tn: number) => (tn > 0 ? costo / tn : null);

export function resumirCostos(camiones: CamionCosto[]): ResumenCostos {
  const misiones = misionesDe(camiones);
  const completas = misiones.filter((m) => m.completa && m.toneladas > 0);
  const total = camiones.reduce((s, c) => s + (c.costo_bs ?? 0), 0);
  const sinTarifa = camiones.filter((c) => c.sin_tarifa).length;
  const costoCompletas = completas.reduce((s, m) => s + m.costo, 0);
  const tnCompletas = completas.reduce((s, m) => s + m.toneladas, 0);
  const conCosto = camiones.filter((c) => c.costo_bs !== null);
  return {
    total,
    camiones: camiones.length,
    sinTarifa,
    sinCosto: camiones.length - conCosto.length,
    pctSinTarifa: camiones.length ? sinTarifa / camiones.length : null,
    misiones: misiones.length,
    misionesCompletas: completas.length,
    toneladas: misiones.reduce((s, m) => s + m.toneladas, 0),
    toneladasCompletas: tnCompletas,
    costoPorTn: porTn(costoCompletas, tnCompletas),
    costoPorViaje: conCosto.length ? conCosto.reduce((s, c) => s + c.costo_bs!, 0) / conCosto.length : null,
    ...enDolares(camiones, completas.map((m) => m.id), tnCompletas),
  };
}

/** Las mismas cifras en dólares, con los montos en dólares que calcula la base. */
function enDolares(camiones: CamionCosto[], misionesCompletas: string[], tnCompletas: number) {
  if (camiones.length === 0) return { totalUsd: 0, costoPorTnUsd: null, costoPorViajeUsd: null };
  // Sin la migración R7a la base no devuelve dólares.
  if (camiones.some((c) => c.costo_bs !== null && c.costo_usd == null)) return { totalUsd: null, costoPorTnUsd: null, costoPorViajeUsd: null };
  const conCosto = camiones.filter((c) => c.costo_usd != null);
  const totalUsd = conCosto.reduce((s, c) => s + c.costo_usd!, 0);
  const completas = new Set(misionesCompletas);
  const usdCompletas = conCosto.filter((c) => completas.has(c.mision_id)).reduce((s, c) => s + c.costo_usd!, 0);
  return { totalUsd, costoPorTnUsd: porTn(usdCompletas, tnCompletas), costoPorViajeUsd: conCosto.length ? totalUsd / conCosto.length : null };
}

/**
 * Por ruta o por cliente (se suma por misión) y por transportista (se suma por camión: su costo
 * entre las toneladas que llevó, solo con los camiones que tienen costo).
 */
export function costosPor(camiones: CamionCosto[], clave: 'ruta' | 'cliente' | 'transportista'): GrupoCosto[] {
  const grupos = new Map<string, GrupoCosto & { costoBase: number; tnBase: number }>();
  const tomar = (id: string, nombre: string) => {
    let g = grupos.get(id);
    if (!g) { g = { id, nombre, costo: 0, viajes: 0, toneladas: 0, sinCosto: 0, costoPorTn: null, costoBase: 0, tnBase: 0 }; grupos.set(id, g); }
    return g;
  };
  if (clave === 'transportista') {
    for (const c of camiones) {
      const g = tomar(c.transportista_id, c.transportista);
      g.viajes++;
      g.toneladas += c.toneladas ?? 0;
      if (c.costo_bs === null) { g.sinCosto++; continue; }
      g.costo += c.costo_bs;
      if (c.toneladas) { g.costoBase += c.costo_bs; g.tnBase += c.toneladas; }
    }
  } else {
    for (const m of misionesDe(camiones)) {
      const g = clave === 'ruta' ? tomar(m.ruta, m.ruta) : tomar(m.cliente_id, m.cliente);
      g.viajes++;
      g.costo += m.costo;
      g.toneladas += m.toneladas;
      g.sinCosto += m.sinCosto;
      if (m.completa && m.toneladas > 0) { g.costoBase += m.costo; g.tnBase += m.toneladas; }
    }
  }
  return [...grupos.values()]
    .map(({ costoBase, tnBase, ...g }) => ({ ...g, costoPorTn: porTn(costoBase, tnBase) }))
    .sort((a, b) => b.costo - a.costo || a.nombre.localeCompare(b.nombre, 'es'));
}

/** Mes (Bolivia) de la salida del camión. */
const mesSalida = (iso: string) => hoyBolivia(new Date(iso)).slice(0, 7);

/** Una fila por mes, del más antiguo al más reciente. */
export function costosPorMes(camiones: CamionCosto[], meses: string[]): ({ mes: string } & ResumenCostos)[] {
  return meses.map((mes) => ({ mes, ...resumirCostos(camiones.filter((c) => mesSalida(c.salida) === mes)) }));
}

/** «Bs 12.345» (sin decimales) o «Bs 12.345,50» con decimales. */
export function formatoBs(v: number | null | undefined, decimales = 0): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return '—';
  return `Bs ${v.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales })}`;
}

/** «$us 431» o «$us 431,03». */
export function formatoUsd(v: number | null | undefined, decimales = 0): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return '—';
  return `$us ${v.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales })}`;
}

/** «3.000 Bs por viaje», «20 USD por tonelada», «5 Bs por bolsa de 50 kg». */
export function textoTarifa(c: Pick<CamionCosto, 'tarifa' | 'tarifa_tipo' | 'moneda'>, tipos?: TipoTarifa[]): string {
  if (c.tarifa === null) return 'Sin tarifa';
  const monto = c.tarifa.toLocaleString('es-BO', { maximumFractionDigits: 2 });
  return `${monto} ${c.moneda === 'USD' ? 'USD' : 'Bs'} por ${nombreTipoTarifa(c.tarifa_tipo ?? 'viaje', tipos)}`;
}

/** Texto del ajuste: «+100 USD · Estadía de 1 día». */
export function textoAjuste(c: Pick<CamionCosto, 'ajuste' | 'ajuste_moneda' | 'ajuste_motivo'>): string | null {
  if (c.ajuste === null) return null;
  const signo = c.ajuste > 0 ? '+' : '';
  return `${signo}${c.ajuste.toLocaleString('es-BO', { maximumFractionDigits: 2 })} ${c.ajuste_moneda === 'USD' ? 'USD' : 'Bs'}${c.ajuste_motivo ? ` · ${c.ajuste_motivo}` : ''}`;
}
