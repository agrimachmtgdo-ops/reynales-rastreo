/**
 * Reportes R7b: evaluación de transportistas. Servicio, costo y riesgo se miran por separado y,
 * con los tres, se sugiere una acción (regla visible, no una decisión automática).
 *
 * Este archivo no tiene dependencias en tiempo de ejecución (solo tipos), para que sus pruebas
 * corran con `node --test` sin compilar nada.
 */
import type { ViajeCosto } from './viajes';

export type Tramo = 1 | 2;
export type IdIndicador = 'presentacion' | 'puntualidad' | 'calidad' | 'senal' | 'entrega';
export type EstadoServicio = 'cumple' | 'atencion' | 'no_cumple' | 'pocos_datos';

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

/** Un camión que salió en el período (de fábrica en el tramo 1, del transbordo en el tramo 2). */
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
}

/** Un camión de una misión entregada en el período, con su señal y su prueba de entrega. */
export interface EntregaServicio {
  id: string;
  tramo: Tramo;
  transportista_id: string;
  transportista: string;
  entrega: string;
  mision_id: string;
  mision: string;
  placa: string;
  minutos_viaje: number | null;
  minutos_sin_senal: number | null;
  /** null: sin prueba de entrega. */
  prueba: 'sin_novedad' | 'con_novedad' | null;
  novedad?: string | null;
}

export interface DatosServicio {
  cumplimiento: CumplimientoServicio[];
  viajes: ViajeServicio[];
  entregas: EntregaServicio[];
}

export interface DefinicionIndicador {
  id: IdIndicador;
  nombre: string;
  calculo: string;
  peso: Record<Tramo, number>;
}

export const INDICADORES: DefinicionIndicador[] = [
  { id: 'presentacion', nombre: 'Presentación', calculo: 'Camiones que llegaron ÷ camiones confirmados con placa', peso: { 1: 30, 2: 0 } },
  { id: 'puntualidad', nombre: 'Puntualidad', calculo: 'Llegaron dentro de la tolerancia ÷ los que tenían hora', peso: { 1: 25, 2: 0 } },
  { id: 'calidad', nombre: 'Calidad en fábrica', calculo: 'Camiones nunca rechazados ÷ inspeccionados', peso: { 1: 15, 2: 0 } },
  { id: 'senal', nombre: 'Señal GPS', calculo: 'Minutos con señal ÷ minutos de viaje', peso: { 1: 15, 2: 50 } },
  { id: 'entrega', nombre: 'Entrega sin novedad', calculo: 'Entregas sin faltante ni daño ÷ entregas con prueba', peso: { 1: 15, 2: 50 } },
];

/** Metas de cada indicador (0 a 1). La señal usa la meta de «Indicadores y metas». */
export interface MetasServicio { presentacion: number; puntualidad: number; calidad: number; senal: number; entrega: number }
export const metasServicio = (senalPct = 80): MetasServicio => ({ presentacion: 0.95, puntualidad: 0.9, calidad: 0.95, senal: senalPct / 100, entrega: 0.98 });

/** Puntaje desde el que un transportista «Cumple»; «Atención» llega hasta 10 puntos debajo. */
export const PUNTAJE_CUMPLE = 95;
export const PUNTAJE_ATENCION = 85;
export const MINIMO_VIAJES = 3;
export const MINIMO_INDICADORES: Record<Tramo, number> = { 1: 3, 2: 2 };
export const UMBRAL_DEPENDENCIA = 0.4;
/** Con menos viajes en total, la dependencia no se marca (un viaje de dos ya sería el 50 %). */
export const MINIMO_VIAJES_DEPENDENCIA = 5;
export const UMBRAL_SIN_COSTO = 0.1;
export const MARGEN_PRECIO = 0.1;

export interface Indicador {
  id: IdIndicador;
  nombre: string;
  valor: number | null;
  num: number;
  den: number;
  meta: number;
  /** Peso con el que cuenta (ya repartido); 0 si no se pudo medir o no aplica al tramo. */
  peso: number;
  cumple: boolean | null;
}

export interface FilaServicio {
  transportista_id: string;
  transportista: string;
  tramo: Tramo;
  viajes: number;
  indicadores: Indicador[];
  medidos: number;
  /** 0 a 100 (100 = todos los indicadores medidos en su meta). null con pocos datos. */
  puntaje: number | null;
  estado: EstadoServicio;
  puesto: number | null;
  ausencias: number;
  rechazos: number;
  entregasConNovedad: number;
}

const proporcion = (num: number, den: number) => (den > 0 ? num / den : null);

/**
 * Puntaje de un transportista en un tramo: cada indicador aporta su cumplimiento frente a la meta
 * (valor ÷ meta, con tope en 1), ponderado. Si falta un indicador, su peso se reparte entre los demás.
 * Así un indicador muy bueno no tapa a uno malo.
 */
export function puntajeDe(indicadores: Pick<Indicador, 'valor' | 'meta' | 'peso'>[]): number | null {
  const medidos = indicadores.filter((i) => i.valor !== null && i.peso > 0);
  const pesoTotal = medidos.reduce((s, i) => s + i.peso, 0);
  if (!pesoTotal) return null;
  return (100 * medidos.reduce((s, i) => s + i.peso * Math.min(1, i.valor! / (i.meta || 1)), 0)) / pesoTotal;
}

export function estadoDe(puntaje: number | null): EstadoServicio {
  if (puntaje === null) return 'pocos_datos';
  if (puntaje >= PUNTAJE_CUMPLE - 1e-9) return 'cumple';
  if (puntaje >= PUNTAJE_ATENCION - 1e-9) return 'atencion';
  return 'no_cumple';
}

export const TEXTO_ESTADO: Record<EstadoServicio, string> = {
  cumple: 'Cumple', atencion: 'Atención', no_cumple: 'No cumple', pocos_datos: 'Pocos datos',
};

/** Indicadores de un transportista en un tramo. */
function indicadoresDe(id: string, tramo: Tramo, d: DatosServicio, metas: MetasServicio): Indicador[] {
  const c = tramo === 1 ? d.cumplimiento.find((x) => x.transportista_id === id) : undefined;
  const viajes = d.viajes.filter((v) => v.transportista_id === id && v.tramo === tramo);
  const entregas = d.entregas.filter((e) => e.transportista_id === id && e.tramo === tramo);
  const inspeccionados = viajes.filter((v) => v.inspeccionado);
  const conViaje = entregas.filter((e) => e.minutos_viaje && e.minutos_viaje > 0);
  const minViaje = conViaje.reduce((s, e) => s + e.minutos_viaje!, 0);
  const minSin = conViaje.reduce((s, e) => s + Math.min(e.minutos_sin_senal ?? 0, e.minutos_viaje!), 0);
  const conPrueba = entregas.filter((e) => e.prueba !== null);
  const medidas: Record<IdIndicador, { num: number; den: number; valor?: number | null }> = {
    presentacion: { num: c?.llegaron ?? 0, den: c?.asignados ?? 0 },
    puntualidad: { num: c?.puntuales ?? 0, den: c?.con_hora ?? 0 },
    calidad: { num: inspeccionados.filter((v) => !v.rechazado).length, den: inspeccionados.length },
    senal: { num: Math.round(minViaje - minSin), den: Math.round(minViaje), valor: minViaje > 0 ? 1 - minSin / minViaje : null },
    entrega: { num: conPrueba.filter((e) => e.prueba === 'sin_novedad').length, den: conPrueba.length },
  };
  const base = INDICADORES.map((def) => {
    const m = medidas[def.id];
    const valor = m.valor !== undefined ? m.valor : proporcion(m.num, m.den);
    return { def, m, valor };
  });
  const pesoMedido = base.filter((b) => b.def.peso[tramo] > 0 && b.valor !== null).reduce((s, b) => s + b.def.peso[tramo], 0);
  return base.map(({ def, m, valor }) => {
    const aplica = def.peso[tramo] > 0;
    const meta = metas[def.id];
    return {
      id: def.id, nombre: def.nombre, valor: aplica ? valor : null, num: m.num, den: m.den, meta,
      peso: aplica && valor !== null && pesoMedido ? (100 * def.peso[tramo]) / pesoMedido : 0,
      cumple: aplica && valor !== null ? valor >= meta - 1e-9 : null,
    };
  });
}

/**
 * Una fila por transportista y tramo, con su puntaje y su puesto en el ranking de ese tramo.
 * Entran los que tuvieron viajes, entregas o (tramo 1) camiones pedidos en el período.
 */
export function evaluarServicio(d: DatosServicio, metas: MetasServicio = metasServicio()): FilaServicio[] {
  const filas: FilaServicio[] = [];
  for (const tramo of [1, 2] as Tramo[]) {
    const nombres = new Map<string, string>();
    for (const v of d.viajes) if (v.tramo === tramo) nombres.set(v.transportista_id, v.transportista);
    for (const e of d.entregas) if (e.tramo === tramo) nombres.set(e.transportista_id, e.transportista);
    if (tramo === 1) for (const c of d.cumplimiento) if (c.asignados > 0 || c.ausencias > 0) nombres.set(c.transportista_id, c.transportista);
    const delTramo: FilaServicio[] = [...nombres].map(([id, nombre]) => {
      const indicadores = indicadoresDe(id, tramo, d, metas);
      const viajes = d.viajes.filter((v) => v.transportista_id === id && v.tramo === tramo);
      const medidos = indicadores.filter((i) => i.peso > 0).length;
      const suficiente = viajes.length >= MINIMO_VIAJES && medidos >= MINIMO_INDICADORES[tramo];
      const puntaje = suficiente ? puntajeDe(indicadores) : null;
      return {
        transportista_id: id, transportista: nombre, tramo, viajes: viajes.length, indicadores, medidos,
        puntaje, estado: estadoDe(puntaje), puesto: null,
        ausencias: tramo === 1 ? d.cumplimiento.find((c) => c.transportista_id === id)?.ausencias ?? 0 : 0,
        rechazos: viajes.filter((v) => v.rechazado).length,
        entregasConNovedad: d.entregas.filter((e) => e.transportista_id === id && e.tramo === tramo && e.prueba === 'con_novedad').length,
      };
    });
    delTramo.sort((a, b) => (b.puntaje ?? -1) - (a.puntaje ?? -1) || b.viajes - a.viajes || a.transportista.localeCompare(b.transportista, 'es'));
    let puesto = 0;
    for (const f of delTramo) if (f.puntaje !== null) f.puesto = ++puesto;
    filas.push(...delTramo);
  }
  return filas;
}

/* ------------------------------------------------------------------ Costos */

type ViajeConCosto = Pick<ViajeCosto, 'transportista_id' | 'transportista' | 'tramo' | 'origen' | 'destino' | 'toneladas' | 'costo_bs' | 'costo_usd'>;

export const rutaDe = (v: Pick<ViajeCosto, 'origen' | 'destino'>) => `${v.origen} → ${v.destino}`;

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
  /** Costo por TN frente al promedio de sus mismas rutas (0,12 = 12 % más caro). null si no hay con quién comparar. */
  difRuta: number | null;
  /** Viajes sin tarifa ni costo directo ÷ viajes. */
  pctSinCosto: number;
}

export interface CostoRuta {
  ruta: string;
  viajes: number;
  porTnBs: number | null;
  porTnUsd: number | null;
  transportistas: { transportista_id: string; transportista: string; viajes: number; porTnBs: number | null }[];
}

const medible = (v: ViajeConCosto) => v.costo_bs !== null && !!v.toneladas && v.toneladas > 0;

/** Promedio por tonelada de cada ruta (todos los transportistas), en Bs y $us. */
export function costosPorRuta(viajes: ViajeConCosto[]): CostoRuta[] {
  const grupos = new Map<string, ViajeConCosto[]>();
  for (const v of viajes) grupos.set(rutaDe(v), [...(grupos.get(rutaDe(v)) ?? []), v]);
  return [...grupos].map(([ruta, lista]) => {
    const m = lista.filter(medible);
    const tn = m.reduce((s, v) => s + v.toneladas!, 0);
    const porT = new Map<string, ViajeConCosto[]>();
    for (const v of lista) porT.set(v.transportista_id, [...(porT.get(v.transportista_id) ?? []), v]);
    return {
      ruta, viajes: lista.length,
      porTnBs: tn ? m.reduce((s, v) => s + v.costo_bs!, 0) / tn : null,
      porTnUsd: tn ? m.reduce((s, v) => s + (v.costo_usd ?? 0), 0) / tn : null,
      transportistas: [...porT].map(([id, l]) => {
        const lm = l.filter(medible);
        const ltn = lm.reduce((s, v) => s + v.toneladas!, 0);
        return { transportista_id: id, transportista: l[0]!.transportista, viajes: l.length, porTnBs: ltn ? lm.reduce((s, v) => s + v.costo_bs!, 0) / ltn : null };
      }).sort((a, b) => (a.porTnBs ?? Infinity) - (b.porTnBs ?? Infinity) || a.transportista.localeCompare(b.transportista, 'es')),
    };
  }).sort((a, b) => b.viajes - a.viajes || a.ruta.localeCompare(b.ruta, 'es'));
}

/**
 * Costo por transportista (opcionalmente de un tramo). La diferencia contra la ruta compara lo que
 * costó con lo que habría costado al promedio de cada ruta, solo en rutas con otro transportista.
 */
export function costosPorTransportista(viajes: ViajeConCosto[], tramo?: Tramo): CostoTransportista[] {
  const rutas = new Map(costosPorRuta(viajes).map((r) => [r.ruta, r]));
  const lista = tramo ? viajes.filter((v) => (tramo === 1 ? v.tramo === 1 : v.tramo >= 2)) : viajes;
  const grupos = new Map<string, ViajeConCosto[]>();
  for (const v of lista) grupos.set(v.transportista_id, [...(grupos.get(v.transportista_id) ?? []), v]);
  return [...grupos].map(([id, l]) => {
    const con = l.filter((v) => v.costo_bs !== null);
    const m = l.filter(medible);
    const tn = m.reduce((s, v) => s + v.toneladas!, 0);
    const costoBs = con.reduce((s, v) => s + v.costo_bs!, 0);
    const costoUsd = con.reduce((s, v) => s + (v.costo_usd ?? 0), 0);
    const comparables = m.filter((v) => {
      const r = rutas.get(rutaDe(v));
      return r && r.porTnBs !== null && r.transportistas.filter((t) => t.porTnBs !== null).length >= 2;
    });
    const esperado = comparables.reduce((s, v) => s + v.toneladas! * rutas.get(rutaDe(v))!.porTnBs!, 0);
    const real = comparables.reduce((s, v) => s + v.costo_bs!, 0);
    return {
      transportista_id: id, transportista: l[0]!.transportista, viajes: l.length, conCosto: con.length,
      toneladas: l.reduce((s, v) => s + (v.toneladas ?? 0), 0), costoBs, costoUsd,
      porViajeBs: con.length ? costoBs / con.length : null,
      porViajeUsd: con.length ? costoUsd / con.length : null,
      porTnBs: tn ? m.reduce((s, v) => s + v.costo_bs!, 0) / tn : null,
      porTnUsd: tn ? m.reduce((s, v) => s + (v.costo_usd ?? 0), 0) / tn : null,
      difRuta: esperado > 0 ? real / esperado - 1 : null,
      pctSinCosto: l.length ? (l.length - con.length) / l.length : 0,
    };
  }).sort((a, b) => b.costoBs - a.costoBs || a.transportista.localeCompare(b.transportista, 'es'));
}

/* ---------------------------------------------------------- Riesgo y acción */

export type IdRiesgo = 'dependencia' | 'ausencias' | 'sin_costo' | 'caida';
export interface Riesgo { id: IdRiesgo; texto: string }

/**
 * Señales de riesgo de un transportista. `participacion` = sus viajes ÷ todos los viajes del período;
 * `puntajesMeses` = su puntaje en los últimos meses, del más antiguo al más reciente.
 */
export function riesgosDe(r: {
  viajes: number; totalViajes: number; ausencias: number; pctSinCosto?: number | null; puntajesMeses?: (number | null)[];
}): Riesgo[] {
  const lista: Riesgo[] = [];
  const part = r.totalViajes ? r.viajes / r.totalViajes : 0;
  if (r.totalViajes >= MINIMO_VIAJES_DEPENDENCIA && part > UMBRAL_DEPENDENCIA) {
    lista.push({ id: 'dependencia', texto: `Hace el ${Math.round(part * 100)} % de los viajes` });
  }
  if (r.ausencias >= 2) lista.push({ id: 'ausencias', texto: `${r.ausencias} camiones no se presentaron` });
  if (r.pctSinCosto != null && r.pctSinCosto > UMBRAL_SIN_COSTO) lista.push({ id: 'sin_costo', texto: `${Math.round(r.pctSinCosto * 100)} % de viajes sin costo` });
  const p = (r.puntajesMeses ?? []).slice(-3);
  if (p.length === 3 && p.every((x) => x !== null) && p[0]! > p[1]! && p[1]! > p[2]!) lista.push({ id: 'caida', texto: 'Puntaje en caída 2 meses seguidos' });
  return lista;
}

/** Acción sugerida. Sin datos de costo (o sin permiso para verlos), solo mira el servicio. */
export function accionSugerida(estado: EstadoServicio, difRuta: number | null): string {
  switch (estado) {
    case 'cumple': return difRuta !== null && difRuta > MARGEN_PRECIO ? 'Negociar el precio' : 'Mantener o darle más viajes';
    case 'atencion': return 'Conversar con datos en la reunión mensual';
    case 'no_cumple': return 'Reducir viajes o aplicar la penalidad acordada';
    default: return 'Seguir midiendo';
  }
}

/* ------------------------------------------------------------------ Fechas */

const DIA = 86_400_000;
/** Fecha de Bolivia (UTC-4) de un instante ISO, o la misma fecha AAAA-MM-DD. */
export const fechaBolivia = (iso: string) => (iso.length === 10 ? iso : new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10));

/** Separa los datos por mes: viajes por mes de salida, entregas por mes de entrega. */
export function datosDelMes(d: Omit<DatosServicio, 'cumplimiento'>, cumplimiento: CumplimientoServicio[], mes: string): DatosServicio {
  return {
    cumplimiento,
    viajes: d.viajes.filter((v) => fechaBolivia(v.salida).startsWith(mes)),
    entregas: d.entregas.filter((e) => fechaBolivia(e.entrega).startsWith(mes)),
  };
}

/** Período anterior del mismo largo. */
export function periodoPrevio(desde: string, hasta: string) {
  const dias = Math.round((Date.parse(hasta) - Date.parse(desde)) / DIA) + 1;
  const mover = (f: string) => new Date(Date.parse(`${f}T00:00:00Z`) - dias * DIA).toISOString().slice(0, 10);
  return { desde: mover(desde), hasta: mover(hasta) };
}
