/**
 * Reportes R3a: evaluación de transportistas v2 (plan R3 aprobado el 2026-12-09).
 *
 * - Ventana fija de 90 días por fecha de salida. Desde 8 viajes hay estado y puesto; de 3 a 7 se ve
 *   el valor, sin estado ni puesto («Pocos datos»).
 * - Cada indicador vale de 0 (en el piso o debajo) a 100 (en la meta o arriba), en línea recta, y se
 *   pondera según el tramo. Sin medir un indicador, su peso se reparte entre los demás.
 * - Cumple desde 90 puntos, Atención de 80 a 90, No cumple bajo 80.
 * - El costo se compara con el promedio de los DEMÁS transportistas en la misma ruta del TRAMO.
 *
 * Este archivo no tiene dependencias en tiempo de ejecución (solo tipos), para que sus pruebas
 * corran con `node --test` sin compilar nada.
 */
import type { ViajeCosto } from './viajes';

export type Tramo = 1 | 2;
export type IdIndicador = 'presentacion' | 'puntualidad' | 'transito' | 'faltante' | 'calidad' | 'incidencias' | 'senal';
export type EstadoServicio = 'cumple' | 'atencion' | 'no_cumple' | 'pocos_datos';
/** Quién responde por la novedad de un viaje controlado; «ok» = recibido sin novedad. */
export type Responsable = 'transportista' | 'fabrica' | 'cliente' | 'por_determinar';
export type Control = 'ok' | Responsable;

/** Lo pedido y presentado en fábrica por transportista (public.reporte_transportistas). */
export interface CumplimientoServicio {
  transportista_id: string;
  transportista: string;
  asignados: number;
  llegaron: number;
  con_hora: number;
  puntuales: number;
  ausencias: number;
  detalle_ausencias?: { placa: string; chofer: string; causa: string; carga: string; pedido_codigo: string; numero: number }[];
}

/** Un camión que salió en la ventana (de fábrica en el tramo 1, del transbordo en el tramo 2). */
export interface ViajeServicio {
  id: string;
  tramo: Tramo;
  transportista_id: string;
  transportista: string;
  salida: string;
  mision_id: string;
  mision: string;
  placa: string;
  /** Solo tramo 1: inspecciones del camión en fábrica. */
  inspeccionado: boolean;
  rechazado: boolean;
  motivo_rechazo?: string | null;
  /** Llegada real al final del tramo (transbordo o destino) y llegada estimada guardada al salir. */
  llegada?: string | null;
  eta_hasta?: string | null;
  /** Horas detenido en un bloqueo registrado (M3c); se descuentan del tránsito. */
  horas_bloqueo?: number;
  minutos_viaje?: number | null;
  minutos_sin_senal?: number | null;
  /** Prueba de entrega o recepción en el transbordo: null si no hubo control. */
  control?: Control | null;
  novedad?: string | null;
  /** true si logística confirmó el responsable; false si cuenta la sugerencia. */
  confirmado?: boolean;
  /** Incidencias del viaje que cuentan en el tramo 2 (desvío de ruta, precinto). */
  incidencias?: string[];
}

export interface DatosServicio {
  cumplimiento: CumplimientoServicio[];
  viajes: ViajeServicio[];
}

export interface DefinicionIndicador {
  id: IdIndicador;
  nombre: string;
  calculo: string;
  peso: Record<Tramo, number>;
}

export const INDICADORES: DefinicionIndicador[] = [
  { id: 'presentacion', nombre: 'Presentación', calculo: 'Camiones que llegaron a fábrica ÷ camiones confirmados con placa', peso: { 1: 25, 2: 0 } },
  { id: 'puntualidad', nombre: 'Puntualidad', calculo: 'Llegaron a fábrica dentro de la tolerancia ÷ los que tenían hora', peso: { 1: 15, 2: 0 } },
  { id: 'transito', nombre: 'Tránsito', calculo: 'Llegaron al final del tramo hasta 2 h después de lo estimado al salir (más las horas de bloqueo) ÷ viajes con estimación', peso: { 1: 25, 2: 40 } },
  { id: 'faltante', nombre: 'Faltante', calculo: 'Viajes controlados sin novedad a cargo del transportista ÷ viajes con prueba de entrega o recepción en el transbordo', peso: { 1: 15, 2: 30 } },
  { id: 'calidad', nombre: 'Calidad', calculo: 'Camiones nunca rechazados en fábrica ÷ inspeccionados', peso: { 1: 10, 2: 0 } },
  { id: 'incidencias', nombre: 'Incidencias', calculo: 'Viajes sin desvío de ruta ni precinto roto ÷ viajes', peso: { 1: 0, 2: 15 } },
  { id: 'senal', nombre: 'GPS', calculo: 'Minutos con señal ÷ minutos de viaje', peso: { 1: 10, 2: 15 } },
];

/** Meta (100 puntos) y piso (0 puntos) de cada indicador, de 0 a 1. */
export interface Umbral { meta: number; piso: number }
export type MetasServicio = Record<IdIndicador, Umbral>;
/** La meta de señal es la de «Indicadores y metas»; su piso, 50 %. */
export const metasServicio = (senalPct = 80): MetasServicio => {
  const meta = senalPct / 100;
  return {
    presentacion: { meta: 0.95, piso: 0.7 },
    puntualidad: { meta: 0.9, piso: 0.6 },
    transito: { meta: 0.9, piso: 0.6 },
    faltante: { meta: 0.98, piso: 0.85 },
    calidad: { meta: 0.95, piso: 0.75 },
    incidencias: { meta: 0.95, piso: 0.75 },
    senal: { meta, piso: Math.min(0.5, meta - 0.1) },
  };
};

export const PUNTAJE_CUMPLE = 90;
export const PUNTAJE_ATENCION = 80;
/** Con menos viajes no hay puntaje. */
export const MINIMO_VIAJES = 3;
/** Desde estos viajes hay estado y puesto. */
export const MINIMO_VIAJES_ESTADO = 8;
export const MINIMO_INDICADORES: Record<Tramo, number> = { 1: 3, 2: 2 };
export const VENTANA_DIAS = 90;
/** Margen del tránsito sobre la llegada estimada al salir. */
export const HOLGURA_TRANSITO_H = 2;
export const UMBRAL_DEPENDENCIA = 0.4;
export const MINIMO_VIAJES_DEPENDENCIA = 5;
export const UMBRAL_SIN_COSTO = 0.1;
export const MARGEN_PRECIO = 0.1;
/** Incidencias que cuentan en el tramo 2. */
export const MOTIVOS_INCIDENCIA = ['desvio_ruta', 'precinto_transbordo', 'precinto_entrega'];

export type ColorIndicador = 'verde' | 'dorado' | 'rojo';

export interface Indicador {
  id: IdIndicador;
  nombre: string;
  valor: number | null;
  num: number;
  den: number;
  meta: number;
  piso: number;
  /** Peso con el que cuenta (ya repartido, suma 100); 0 si no se midió o no aplica al tramo. */
  peso: number;
  /** Peso nominal del tramo (25, 15…). */
  pesoBase: number;
  /** 0 a 1 según la escala piso → meta. */
  puntos: number | null;
  /** Puntos que aporta al puntaje (peso × puntos). */
  aporte: number | null;
  color: ColorIndicador | null;
  cumple: boolean | null;
}

export interface FilaServicio {
  transportista_id: string;
  transportista: string;
  tramo: Tramo;
  viajes: number;
  indicadores: Indicador[];
  medidos: number;
  /** 0 a 100. null con menos de 3 viajes o pocos indicadores medidos. */
  puntaje: number | null;
  estado: EstadoServicio;
  puesto: number | null;
  ausencias: number;
  rechazos: number;
  conNovedad: number;
}

const proporcion = (num: number, den: number) => (den > 0 ? num / den : null);

/** Escala lineal: 0 en el piso o debajo, 1 en la meta o arriba. */
export function puntosDe(valor: number, u: Umbral): number {
  if (valor >= u.meta - 1e-9) return 1;
  if (valor <= u.piso + 1e-9 || u.meta <= u.piso) return 0;
  return (valor - u.piso) / (u.meta - u.piso);
}

export const colorDe = (valor: number | null, u: Umbral): ColorIndicador | null =>
  valor === null ? null : valor >= u.meta - 1e-9 ? 'verde' : valor <= u.piso + 1e-9 ? 'rojo' : 'dorado';

/** Puntaje ponderado (0 a 100); el peso de un indicador sin medir se reparte entre los demás. */
export function puntajeDe(indicadores: { valor: number | null; meta: number; piso: number; peso: number }[]): number | null {
  const medidos = indicadores.filter((i) => i.valor !== null && i.peso > 0);
  const pesoTotal = medidos.reduce((s, i) => s + i.peso, 0);
  if (!pesoTotal) return null;
  return (100 * medidos.reduce((s, i) => s + i.peso * puntosDe(i.valor!, i), 0)) / pesoTotal;
}

/** Estado: con menos de 8 viajes, «Pocos datos» aunque tenga valor. */
export function estadoDe(puntaje: number | null, viajes = MINIMO_VIAJES_ESTADO): EstadoServicio {
  if (puntaje === null || viajes < MINIMO_VIAJES_ESTADO) return 'pocos_datos';
  if (puntaje >= PUNTAJE_CUMPLE - 1e-9) return 'cumple';
  if (puntaje >= PUNTAJE_ATENCION - 1e-9) return 'atencion';
  return 'no_cumple';
}

export const TEXTO_ESTADO: Record<EstadoServicio, string> = {
  cumple: 'Cumple', atencion: 'Atención', no_cumple: 'No cumple', pocos_datos: 'Pocos datos',
};

/* --------------------------------------------------------- Por viaje */

const H = 3_600_000;

/** Tránsito del viaje: null si no hay estimación al salir o llegada; si no, horas de atraso sobre el margen. */
export function transitoDe(v: Pick<ViajeServicio, 'llegada' | 'eta_hasta' | 'horas_bloqueo'>): { aTiempo: boolean; horasTarde: number } | null {
  if (!v.llegada || !v.eta_hasta) return null;
  const limite = Date.parse(v.eta_hasta) + (HOLGURA_TRANSITO_H + (v.horas_bloqueo ?? 0)) * H;
  const tarde = (Date.parse(v.llegada) - Date.parse(v.eta_hasta)) / H - (v.horas_bloqueo ?? 0);
  return { aTiempo: Date.parse(v.llegada) <= limite, horasTarde: Math.max(0, tarde) };
}

/**
 * Responsable sugerido de una novedad (igual que public.responsable_sugerido_novedad):
 * precinto roto o que no coincide, daño, o faltante sobre la tolerancia → transportista;
 * humedad → fábrica; otra (o faltante dentro de la tolerancia) → por determinar; null sin novedad.
 */
export function responsableSugerido(novedad: string | null, esperado: number | null, recibido: number | null, precinto: string | null, toleranciaPct: number): Responsable | null {
  if (precinto === 'roto' || precinto === 'no_coincide') return 'transportista';
  if (novedad === 'dano') return 'transportista';
  if (novedad === 'humedad') return 'fabrica';
  if (esperado && esperado > 0 && recibido != null && ((esperado - recibido) / esperado) * 100 > toleranciaPct) return 'transportista';
  if (novedad === 'faltante' || novedad === 'otra') return 'por_determinar';
  return null;
}

/* --------------------------------------------------------- Indicadores */

function indicadoresDe(id: string, tramo: Tramo, d: DatosServicio, metas: MetasServicio): Indicador[] {
  const c = tramo === 1 ? d.cumplimiento.find((x) => x.transportista_id === id) : undefined;
  const viajes = d.viajes.filter((v) => v.transportista_id === id && v.tramo === tramo);
  const inspeccionados = viajes.filter((v) => v.inspeccionado);
  const transito = viajes.map(transitoDe).filter((t): t is NonNullable<typeof t> => t !== null);
  const controlados = viajes.filter((v) => v.control != null);
  const conViaje = viajes.filter((v) => v.minutos_viaje && v.minutos_viaje > 0);
  const minViaje = conViaje.reduce((s, v) => s + v.minutos_viaje!, 0);
  const minSin = conViaje.reduce((s, v) => s + Math.min(v.minutos_sin_senal ?? 0, v.minutos_viaje!), 0);
  const medidas: Record<IdIndicador, { num: number; den: number; valor?: number | null }> = {
    presentacion: { num: c?.llegaron ?? 0, den: c?.asignados ?? 0 },
    puntualidad: { num: c?.puntuales ?? 0, den: c?.con_hora ?? 0 },
    transito: { num: transito.filter((t) => t.aTiempo).length, den: transito.length },
    faltante: { num: controlados.filter((v) => v.control !== 'transportista').length, den: controlados.length },
    calidad: { num: inspeccionados.filter((v) => !v.rechazado).length, den: inspeccionados.length },
    incidencias: { num: viajes.filter((v) => !(v.incidencias ?? []).length).length, den: viajes.length },
    senal: { num: conViaje.length, den: conViaje.length, valor: minViaje > 0 ? 1 - minSin / minViaje : null },
  };
  const base = INDICADORES.map((def) => {
    const m = medidas[def.id];
    return { def, m, valor: m.valor !== undefined ? m.valor : proporcion(m.num, m.den) };
  });
  const pesoMedido = base.filter((b) => b.def.peso[tramo] > 0 && b.valor !== null).reduce((s, b) => s + b.def.peso[tramo], 0);
  return base.map(({ def, m, valor }) => {
    const aplica = def.peso[tramo] > 0;
    const u = metas[def.id];
    const v = aplica ? valor : null;
    const peso = aplica && v !== null && pesoMedido ? (100 * def.peso[tramo]) / pesoMedido : 0;
    const puntos = v === null ? null : puntosDe(v, u);
    return {
      id: def.id, nombre: def.nombre, valor: v, num: m.num, den: m.den, meta: u.meta, piso: u.piso,
      peso, pesoBase: def.peso[tramo], puntos, aporte: puntos === null ? null : peso * puntos,
      color: colorDe(v, u), cumple: v === null ? null : v >= u.meta - 1e-9,
    };
  });
}

/**
 * Una fila por transportista y tramo, con su puntaje y su puesto en el ranking de ese tramo.
 * Entran los que tuvieron viajes o (tramo 1) camiones pedidos en la ventana.
 */
export function evaluarServicio(d: DatosServicio, metas: MetasServicio = metasServicio()): FilaServicio[] {
  const filas: FilaServicio[] = [];
  for (const tramo of [1, 2] as Tramo[]) {
    const nombres = new Map<string, string>();
    for (const v of d.viajes) if (v.tramo === tramo) nombres.set(v.transportista_id, v.transportista);
    if (tramo === 1) for (const c of d.cumplimiento) if (c.asignados > 0 || c.ausencias > 0) nombres.set(c.transportista_id, c.transportista);
    const delTramo: FilaServicio[] = [...nombres].map(([id, nombre]) => {
      const indicadores = indicadoresDe(id, tramo, d, metas);
      const viajes = d.viajes.filter((v) => v.transportista_id === id && v.tramo === tramo);
      const medidos = indicadores.filter((i) => i.peso > 0).length;
      const puntaje = viajes.length >= MINIMO_VIAJES && medidos >= MINIMO_INDICADORES[tramo] ? puntajeDe(indicadores) : null;
      return {
        transportista_id: id, transportista: nombre, tramo, viajes: viajes.length, indicadores, medidos,
        puntaje, estado: estadoDe(puntaje, viajes.length), puesto: null,
        ausencias: tramo === 1 ? d.cumplimiento.find((c) => c.transportista_id === id)?.ausencias ?? 0 : 0,
        rechazos: viajes.filter((v) => v.rechazado).length,
        conNovedad: viajes.filter((v) => v.control === 'transportista').length,
      };
    });
    delTramo.sort((a, b) => Number(a.estado === 'pocos_datos') - Number(b.estado === 'pocos_datos')
      || (b.puntaje ?? -1) - (a.puntaje ?? -1) || b.viajes - a.viajes || a.transportista.localeCompare(b.transportista, 'es'));
    let puesto = 0;
    for (const f of delTramo) if (f.estado !== 'pocos_datos') f.puesto = ++puesto;
    filas.push(...delTramo);
  }
  return filas;
}

/** Indicador que más puntos le quita (peso − aporte), para señalarlo en la ficha. */
export function indicadorQueMasResta(f: FilaServicio): IdIndicador | null {
  let peor: Indicador | null = null;
  for (const i of f.indicadores) if (i.aporte !== null && i.peso - i.aporte > 0.05 && (!peor || i.peso - i.aporte > peor.peso - peor.aporte!)) peor = i;
  return peor?.id ?? null;
}

const horas = (h: number) => (h < 1 ? `${Math.round(h * 60)} min` : `${h.toLocaleString('es-BO', { maximumFractionDigits: 1 })} h`);

export interface ViajeQueResta { viaje: ViajeServicio; indicador: IdIndicador; texto: string; detalle?: string }

/** Viajes de un transportista y tramo que restaron puntos, con lo que pasó (un hecho por línea). */
export function viajesQueRestan(d: DatosServicio, id: string, tramo: Tramo, metas: MetasServicio = metasServicio()): ViajeQueResta[] {
  const lista: ViajeQueResta[] = [];
  const fin = tramo === 1 ? 'al final del tramo' : 'al destino';
  for (const v of d.viajes.filter((x) => x.transportista_id === id && x.tramo === tramo)) {
    const t = transitoDe(v);
    if (t && !t.aTiempo) {
      lista.push({ viaje: v, indicador: 'transito', texto: `Llegó ${fin} ${horas(t.horasTarde)} después de lo estimado al salir`,
        detalle: v.horas_bloqueo ? `descontadas ${horas(v.horas_bloqueo)} de bloqueo` : 'sin bloqueo registrado' });
    }
    if (v.control === 'transportista') {
      lista.push({ viaje: v, indicador: 'faltante', texto: `Novedad a cargo del transportista${v.novedad && v.novedad !== 'sin_novedad' ? ` (${v.novedad})` : ''}`,
        detalle: v.confirmado ? 'confirmado por logística' : 'sugerido por el sistema, sin confirmar' });
    }
    if (tramo === 1 && v.rechazado) lista.push({ viaje: v, indicador: 'calidad', texto: 'Rechazado en la inspección de fábrica', detalle: v.motivo_rechazo ?? undefined });
    if (tramo === 2 && (v.incidencias ?? []).length) {
      lista.push({ viaje: v, indicador: 'incidencias', texto: (v.incidencias ?? []).map((m) => (m === 'desvio_ruta' ? 'Desvío de ruta' : 'Precinto roto o distinto')).join(' · ') });
    }
    if (v.minutos_viaje && v.minutos_viaje > 0 && 1 - (v.minutos_sin_senal ?? 0) / v.minutos_viaje < metas.senal.piso) {
      lista.push({ viaje: v, indicador: 'senal', texto: `Sin señal el ${Math.round(((v.minutos_sin_senal ?? 0) / v.minutos_viaje) * 100)} % del viaje` });
    }
  }
  return lista.sort((a, b) => b.viaje.salida.localeCompare(a.viaje.salida));
}

/* ------------------------------------------------------------------ Costos */

type ViajeConCosto = Pick<ViajeCosto, 'transportista_id' | 'transportista' | 'tramo' | 'origen' | 'destino' | 'toneladas' | 'costo_bs' | 'costo_usd'>
  & Partial<Pick<ViajeCosto, 'tramo_origen' | 'tramo_destino' | 'distancia_km'>>;

/** Ruta del tramo (LOG-R7): fábrica → transbordo, transbordo → destino; sin datos del tramo, la de la misión. */
export const rutaDe = (v: Pick<ViajeConCosto, 'origen' | 'destino' | 'tramo_origen' | 'tramo_destino'>) =>
  `${v.tramo_origen ?? v.origen} → ${v.tramo_destino ?? v.destino}`;

export interface CostoTransportista {
  transportista_id: string;
  transportista: string;
  viajes: number;
  conCosto: number;
  toneladas: number;
  costoBs: number;
  costoUsd: number;
  porViajeBs: number | null;
  porViajeUsd: number | null;
  porTnBs: number | null;
  porTnUsd: number | null;
  /** Bs por tonelada-kilómetro (viajes con distancia de ruta aprobada). */
  porTnKmBs: number | null;
  /** Costo por TN frente al promedio de los DEMÁS en sus mismas rutas (0,12 = 12 % más caro). */
  difRuta: number | null;
  pctSinCosto: number;
}

export interface CostoRuta {
  ruta: string;
  viajes: number;
  distanciaKm: number | null;
  porTnBs: number | null;
  porTnUsd: number | null;
  porTnKmBs: number | null;
  transportistas: { transportista_id: string; transportista: string; viajes: number; porTnBs: number | null; difOtros: number | null }[];
}

const medible = (v: ViajeConCosto) => v.costo_bs !== null && !!v.toneladas && v.toneladas > 0;
const suma = <T,>(l: T[], f: (x: T) => number) => l.reduce((s, x) => s + f(x), 0);

/** Costo por TN de una lista (Bs). */
const porTn = (l: ViajeConCosto[]) => {
  const m = l.filter(medible);
  const tn = suma(m, (v) => v.toneladas!);
  return tn ? suma(m, (v) => v.costo_bs!) / tn : null;
};
const porTnKm = (l: ViajeConCosto[]) => {
  const m = l.filter((v) => medible(v) && v.distancia_km && v.distancia_km > 0);
  const tkm = suma(m, (v) => v.toneladas! * v.distancia_km!);
  return tkm ? suma(m, (v) => v.costo_bs!) / tkm : null;
};

/** Promedio por tonelada de cada ruta del tramo, y cada transportista frente a los demás. */
export function costosPorRuta(viajes: ViajeConCosto[]): CostoRuta[] {
  const grupos = new Map<string, ViajeConCosto[]>();
  for (const v of viajes) grupos.set(rutaDe(v), [...(grupos.get(rutaDe(v)) ?? []), v]);
  return [...grupos].map(([ruta, lista]) => {
    const m = lista.filter(medible);
    const tn = suma(m, (v) => v.toneladas!);
    const porT = new Map<string, ViajeConCosto[]>();
    for (const v of lista) porT.set(v.transportista_id, [...(porT.get(v.transportista_id) ?? []), v]);
    return {
      ruta, viajes: lista.length, distanciaKm: lista.find((v) => v.distancia_km)?.distancia_km ?? null,
      porTnBs: porTn(lista),
      porTnUsd: tn ? suma(m, (v) => v.costo_usd ?? 0) / tn : null,
      porTnKmBs: porTnKm(lista),
      transportistas: [...porT].map(([id, l]) => {
        const propio = porTn(l);
        const otros = porTn(lista.filter((v) => v.transportista_id !== id));
        return { transportista_id: id, transportista: l[0]!.transportista, viajes: l.length, porTnBs: propio,
          difOtros: propio !== null && otros ? propio / otros - 1 : null };
      }).sort((a, b) => (a.porTnBs ?? Infinity) - (b.porTnBs ?? Infinity) || a.transportista.localeCompare(b.transportista, 'es')),
    };
  }).sort((a, b) => b.viajes - a.viajes || a.ruta.localeCompare(b.ruta, 'es'));
}

/**
 * Costo por transportista (opcionalmente de un tramo). La diferencia compara lo que costó con lo
 * que habría costado al promedio de los DEMÁS transportistas en cada ruta del tramo.
 */
export function costosPorTransportista(viajes: ViajeConCosto[], tramo?: Tramo): CostoTransportista[] {
  const lista = tramo ? viajes.filter((v) => (tramo === 1 ? v.tramo === 1 : v.tramo >= 2)) : viajes;
  const porRuta = new Map<string, ViajeConCosto[]>();
  for (const v of viajes) porRuta.set(rutaDe(v), [...(porRuta.get(rutaDe(v)) ?? []), v]);
  const grupos = new Map<string, ViajeConCosto[]>();
  for (const v of lista) grupos.set(v.transportista_id, [...(grupos.get(v.transportista_id) ?? []), v]);
  return [...grupos].map(([id, l]) => {
    const con = l.filter((v) => v.costo_bs !== null);
    const m = l.filter(medible);
    const tn = suma(m, (v) => v.toneladas!);
    const costoBs = suma(con, (v) => v.costo_bs!);
    const costoUsd = suma(con, (v) => v.costo_usd ?? 0);
    let esperado = 0;
    let real = 0;
    for (const v of m) {
      const otros = porTn((porRuta.get(rutaDe(v)) ?? []).filter((x) => x.transportista_id !== id));
      if (otros) { esperado += v.toneladas! * otros; real += v.costo_bs!; }
    }
    return {
      transportista_id: id, transportista: l[0]!.transportista, viajes: l.length, conCosto: con.length,
      toneladas: suma(l, (v) => v.toneladas ?? 0), costoBs, costoUsd,
      porViajeBs: con.length ? costoBs / con.length : null,
      porViajeUsd: con.length ? costoUsd / con.length : null,
      porTnBs: tn ? suma(m, (v) => v.costo_bs!) / tn : null,
      porTnUsd: tn ? suma(m, (v) => v.costo_usd ?? 0) / tn : null,
      porTnKmBs: porTnKm(l),
      difRuta: esperado > 0 ? real / esperado - 1 : null,
      pctSinCosto: l.length ? (l.length - con.length) / l.length : 0,
    };
  }).sort((a, b) => b.costoBs - a.costoBs || a.transportista.localeCompare(b.transportista, 'es'));
}

/* ---------------------------------------------------------- Riesgo y acción */

export type IdRiesgo = 'dependencia' | 'ausencias' | 'sin_costo';
export interface Riesgo { id: IdRiesgo; texto: string }

/** Señales de riesgo. `participacion` = sus viajes ÷ todos los viajes de la ventana. */
export function riesgosDe(r: { viajes: number; totalViajes: number; ausencias: number; pctSinCosto?: number | null }): Riesgo[] {
  const lista: Riesgo[] = [];
  const part = r.totalViajes ? r.viajes / r.totalViajes : 0;
  if (r.totalViajes >= MINIMO_VIAJES_DEPENDENCIA && part > UMBRAL_DEPENDENCIA) {
    lista.push({ id: 'dependencia', texto: `Hace el ${Math.round(part * 100)} % de los viajes` });
  }
  if (r.ausencias >= 2) lista.push({ id: 'ausencias', texto: `${r.ausencias} camiones no se presentaron` });
  if (r.pctSinCosto != null && r.pctSinCosto > UMBRAL_SIN_COSTO) lista.push({ id: 'sin_costo', texto: `${Math.round(r.pctSinCosto * 100)} % de viajes sin costo` });
  return lista;
}

/** Acción sugerida. «Negociar el precio» solo si cumple y cuesta más de 10 % sobre los demás en sus rutas. */
export function accionSugerida(estado: EstadoServicio, difRuta: number | null): string {
  switch (estado) {
    case 'cumple': return difRuta !== null && difRuta > MARGEN_PRECIO ? 'Negociar el precio' : 'Mantener o darle más viajes';
    case 'atencion': return 'Conversar con datos en la reunión mensual';
    case 'no_cumple': return 'Darle menos viajes';
    default: return 'Seguir midiendo';
  }
}

/* ------------------------------------------------------------------ Fechas */

const DIA = 86_400_000;
/** Fecha de Bolivia (UTC-4) de un instante ISO, o la misma fecha AAAA-MM-DD. */
export const fechaBolivia = (iso: string) => (iso.length === 10 ? iso : new Date(Date.parse(iso) - 4 * H).toISOString().slice(0, 10));

export const sumarDias = (f: string, n: number) => new Date(Date.parse(`${f}T00:00:00Z`) + n * DIA).toISOString().slice(0, 10);

/** Ventana de 90 días que termina en `hasta` (inclusive). */
export const ventanaHasta = (hasta: string) => ({ desde: sumarDias(hasta, -(VENTANA_DIAS - 1)), hasta });

/** Viajes de un mes (por fecha de salida). */
export function datosDelMes(viajes: ViajeServicio[], cumplimiento: CumplimientoServicio[], mes: string): DatosServicio {
  return { cumplimiento, viajes: viajes.filter((v) => fechaBolivia(v.salida).startsWith(mes)) };
}

/** Período anterior del mismo largo. */
export function periodoPrevio(desde: string, hasta: string) {
  const dias = Math.round((Date.parse(hasta) - Date.parse(desde)) / DIA) + 1;
  return { desde: sumarDias(desde, -dias), hasta: sumarDias(hasta, -dias) };
}
