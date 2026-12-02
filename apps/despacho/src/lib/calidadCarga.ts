/**
 * Calidad de carga en fábrica (reportes · R3): inspecciones del camión, salidas sin inspección,
 * sin precinto o sin lotes, tiempos en fábrica, lotes frente a balanza y faltantes en la entrega.
 * Usa los mismos datos y reglas que la pantalla de Almacén y la página de la misión.
 */
import { compararLotesBalanza } from './lotes';
import { horasEntre, mediana, peor10 } from './reportes';
import { PUNTOS_INSPECCION } from './inspeccion';

/** Un camión del tramo 1 que salió de fábrica en el período. */
export interface CamionFabrica {
  id: string;
  mision_id: string;
  mision: string;
  cliente: string;
  transportista_id: string;
  transportista: string;
  placa: string;
  etapa: string;
  salida: string;
  llegada_fabrica: string | null;
  inicio_carga: string | null;
  fin_carga: string | null;
  precinto: string | null;
  liberado_en: string | null;
  liberado_motivo: string | null;
  kg_lotes: number | null;
  toneladas_cargadas: number | null;
  /** Inspecciones del camión (de cualquier fecha), de la más antigua a la más reciente. */
  inspecciones: { realizada_en: string; resultado: 'aprobado' | 'rechazado' }[];
  /** Fecha de carga planificada del envío en el Programa (Fase D1: «salen el día programado»). */
  fecha_programada?: string | null;
}

/** Una inspección hecha en el período. */
export interface InspeccionPeriodo {
  id: string;
  asignacion_id: string;
  realizada_en: string;
  resultado: 'aprobado' | 'rechazado';
  puntos: Record<string, boolean>;
  motivo: string | null;
  carga_anterior: string | null;
  inspector: string | null;
  mision_id: string;
  mision: string;
  transportista_id: string;
  transportista: string;
  placa: string;
}

/** Una entrega del período en la que el cliente recibió menos de lo despachado. */
export interface EntregaFaltante {
  asignacion_id: string;
  mision_id: string;
  mision: string;
  cliente: string;
  transportista: string;
  registrada_en: string;
  novedad: string;
  kg_despachados: number;
  kg_recibidos: number;
  /** Lotes que salieron de fábrica en esa misión. */
  lotes: { lote: string; producto: string }[];
}

export interface AnalisisCamion {
  camion: CamionFabrica;
  sinInspeccion: boolean;
  sinPrecinto: boolean;
  sinLotes: boolean;
  liberado: boolean;
  /** Horas desde la llegada a fábrica hasta el inicio de carga. */
  espera: number | null;
  /** Horas desde el inicio hasta el cierre de la carga. */
  carga: number | null;
  lotesBalanza: ReturnType<typeof compararLotesBalanza>;
}

/**
 * Revisa cómo salió cada camión. Un camión liberado por el administrador no cuenta como
 * «sin inspección» ni «sin precinto»: se muestra aparte, con el motivo.
 */
export function analizarCamion(c: CamionFabrica, toleranciaLotes: number): AnalisisCamion {
  const liberado = !!c.liberado_en;
  const aprobadaAntes = c.inspecciones.some((i) => i.resultado === 'aprobado' && i.realizada_en <= c.salida);
  const espera = c.llegada_fabrica && c.inicio_carga && c.llegada_fabrica <= c.inicio_carga ? horasEntre(c.llegada_fabrica, c.inicio_carga) : null;
  // Si la carga se cerró sin inspección aprobada, inicio y fin quedan en el mismo instante: no hay duración real.
  const carga = c.inicio_carga && c.fin_carga && c.inicio_carga < c.fin_carga ? horasEntre(c.inicio_carga, c.fin_carga) : null;
  return {
    camion: c,
    liberado,
    sinInspeccion: !liberado && !aprobadaAntes,
    sinPrecinto: !liberado && (!c.precinto || !c.fin_carga),
    sinLotes: c.kg_lotes == null,
    espera,
    carga,
    lotesBalanza: compararLotesBalanza(c.kg_lotes, c.toneladas_cargadas, toleranciaLotes),
  };
}

export interface FichaInspeccion {
  transportista_id: string;
  transportista: string;
  camionesInspeccionados: number;
  camionesRechazados: number;
  inspecciones: number;
  rechazos: number;
  salidas: number;
  salidasSinInspeccion: number;
  /** Punto que más falló en sus rechazos. */
  puntoFrecuente: string | null;
}

/** Inspecciones y salidas por transportista, de más a menos rechazos. */
export function fichasInspeccion(inspecciones: InspeccionPeriodo[], camiones: AnalisisCamion[]): FichaInspeccion[] {
  const mapa = new Map<string, FichaInspeccion & { inspeccionados: Set<string>; rechazados: Set<string>; puntos: Map<string, number> }>();
  const ficha = (id: string, nombre: string) => {
    let f = mapa.get(id);
    if (!f) {
      f = {
        transportista_id: id, transportista: nombre, camionesInspeccionados: 0, camionesRechazados: 0, inspecciones: 0, rechazos: 0,
        salidas: 0, salidasSinInspeccion: 0, puntoFrecuente: null, inspeccionados: new Set(), rechazados: new Set(), puntos: new Map(),
      };
      mapa.set(id, f);
    }
    return f;
  };
  for (const i of inspecciones) {
    const f = ficha(i.transportista_id, i.transportista);
    f.inspecciones++;
    f.inspeccionados.add(i.asignacion_id);
    if (i.resultado === 'rechazado') {
      f.rechazos++;
      f.rechazados.add(i.asignacion_id);
      for (const p of PUNTOS_INSPECCION) if (i.puntos?.[p.id] === false) f.puntos.set(p.texto, (f.puntos.get(p.texto) ?? 0) + 1);
    }
  }
  for (const a of camiones) {
    const f = ficha(a.camion.transportista_id, a.camion.transportista);
    f.salidas++;
    if (a.sinInspeccion) f.salidasSinInspeccion++;
  }
  return [...mapa.values()].map(({ inspeccionados, rechazados, puntos, ...f }) => ({
    ...f,
    camionesInspeccionados: inspeccionados.size,
    camionesRechazados: rechazados.size,
    puntoFrecuente: [...puntos.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] ?? null,
  })).sort((a, b) => b.rechazos - a.rechazos || b.salidasSinInspeccion - a.salidasSinInspeccion || a.transportista.localeCompare(b.transportista));
}

/** Cuántas veces falló cada punto en las inspecciones rechazadas, de más a menos. */
export function puntosQueFallan(inspecciones: InspeccionPeriodo[]): { punto: string; veces: number }[] {
  const rechazadas = inspecciones.filter((i) => i.resultado === 'rechazado');
  return PUNTOS_INSPECCION
    .map((p) => ({ punto: p.texto, veces: rechazadas.filter((i) => i.puntos?.[p.id] === false).length }))
    .filter((p) => p.veces > 0)
    .sort((a, b) => b.veces - a.veces);
}

/** Faltante en kg de una entrega (0 si recibió lo despachado o más). */
export const faltanteKg = (e: Pick<EntregaFaltante, 'kg_despachados' | 'kg_recibidos'>) => Math.max(0, Number(e.kg_despachados) - Number(e.kg_recibidos));

/** Faltantes agrupados por lote: en cuántas entregas con faltante viajó cada lote. */
export function faltantesPorLote(entregas: EntregaFaltante[]): { lote: string; producto: string; entregas: number; faltanteKg: number; misiones: string[] }[] {
  const mapa = new Map<string, { lote: string; producto: string; entregas: number; faltanteKg: number; misiones: string[] }>();
  for (const e of entregas) {
    const vistos = new Set<string>();
    for (const l of e.lotes) {
      const k = `${l.producto}|${l.lote}`;
      if (vistos.has(k)) continue;
      vistos.add(k);
      const g = mapa.get(k) ?? { lote: l.lote, producto: l.producto, entregas: 0, faltanteKg: 0, misiones: [] };
      g.entregas++;
      g.faltanteKg += faltanteKg(e);
      if (!g.misiones.includes(e.mision)) g.misiones.push(e.mision);
      mapa.set(k, g);
    }
  }
  return [...mapa.values()].sort((a, b) => b.entregas - a.entregas || b.faltanteKg - a.faltanteKg || a.lote.localeCompare(b.lote));
}

export function resumirCalidad(inspecciones: InspeccionPeriodo[], camiones: AnalisisCamion[], entregas: EntregaFaltante[]) {
  const camionesInspeccionados = new Set(inspecciones.map((i) => i.asignacion_id));
  const camionesRechazados = new Set(inspecciones.filter((i) => i.resultado === 'rechazado').map((i) => i.asignacion_id));
  const conBalanza = camiones.filter((a) => a.lotesBalanza !== null);
  return {
    inspecciones: inspecciones.length,
    aprobadas: inspecciones.filter((i) => i.resultado === 'aprobado').length,
    rechazadas: inspecciones.filter((i) => i.resultado === 'rechazado').length,
    camionesInspeccionados: camionesInspeccionados.size,
    camionesRechazados: camionesRechazados.size,
    /** Camiones rechazados al menos una vez ÷ camiones inspeccionados. */
    tasaRechazo: camionesInspeccionados.size ? camionesRechazados.size / camionesInspeccionados.size : null,
    salidas: camiones.length,
    sinInspeccion: camiones.filter((a) => a.sinInspeccion).length,
    sinPrecinto: camiones.filter((a) => a.sinPrecinto).length,
    sinLotes: camiones.filter((a) => a.sinLotes).length,
    liberados: camiones.filter((a) => a.liberado).length,
    /** Salidas con inspección aprobada, precinto y lotes ÷ salidas. */
    salidasCompletas: camiones.length ? camiones.filter((a) => !a.sinInspeccion && !a.sinPrecinto && !a.sinLotes).length / camiones.length : null,
    esperaMediana: mediana(camiones.map((a) => a.espera)),
    esperaPeor10: peor10(camiones.map((a) => a.espera)),
    conEspera: camiones.filter((a) => a.espera !== null).length,
    cargaMediana: mediana(camiones.map((a) => a.carga)),
    cargaPeor10: peor10(camiones.map((a) => a.carga)),
    conCarga: camiones.filter((a) => a.carga !== null).length,
    conBalanza: conBalanza.length,
    lotesFuera: conBalanza.filter((a) => a.lotesBalanza!.fuera).length,
    entregasFaltante: entregas.length,
    faltanteKg: entregas.reduce((t, e) => t + faltanteKg(e), 0),
  };
}
