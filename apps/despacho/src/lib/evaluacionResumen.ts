import 'server-only';
import { cargarServicio, cargarServicioPorMes } from './evaluacionServidor';
import { cargarMetas } from './metasServidor';
import { cargarViajes } from './costosServidor';
import {
  accionSugerida, costosPorRuta, costosPorTransportista, evaluarServicio, metasServicio, periodoPrevio, riesgosDe,
  type CostoRuta, type CostoTransportista, type DatosServicio, type FilaServicio, type MetasServicio, type Riesgo, type Tramo,
} from './evaluacion';
import { totalViajes, type TotalViajes, type ViajeCosto } from './viajes';
import { ultimosMeses } from './tendencia';

export interface FilaResumen extends FilaServicio {
  /** Puntaje del período anterior del mismo largo (null si no tenía). */
  anterior: number | null;
  riesgos: Riesgo[];
  accion: string;
  /** Solo con permiso de costos. */
  costo: CostoTransportista | null;
}

export interface ResumenEvaluacion {
  filas: FilaResumen[];
  datos: DatosServicio;
  metas: MetasServicio;
  meses: string[];
  /** Costos (null sin permiso o sin la migración R7a). */
  viajesCosto: ViajeCosto[] | null;
  totalCosto: TotalViajes | null;
  costos: CostoTransportista[] | null;
  rutas: CostoRuta[] | null;
  tipoCambio: number | null;
  error?: string;
  errorCostos?: string;
}

/**
 * Todo el resumen de un período: puntaje por tramo con su variación frente al período anterior,
 * riesgos (con la tendencia de los últimos 3 meses), costo y acción sugerida.
 */
export async function armarResumen(desde: string, hasta: string, veCostos: boolean): Promise<ResumenEvaluacion> {
  const prev = periodoPrevio(desde, hasta);
  const meses = ultimosMeses(hasta.slice(0, 7), 3);
  const [actual, anterior, porMes, { metas: m }, viajes] = await Promise.all([
    cargarServicio(desde, hasta),
    cargarServicio(prev.desde, prev.hasta),
    cargarServicioPorMes(meses),
    cargarMetas(),
    veCostos ? cargarViajes(desde, hasta) : Promise.resolve(null),
  ]);
  const metas = metasServicio(m.senal_pct);
  const filas = evaluarServicio(actual.datos, metas);
  const filasPrev = evaluarServicio(anterior.datos, metas);
  const filasMes = meses.map((mes) => evaluarServicio(porMes.porMes.get(mes) ?? { cumplimiento: [], viajes: [], entregas: [] }, metas));

  const conCostos = !!viajes && !viajes.error;
  const costoTramo: Record<Tramo, CostoTransportista[]> = {
    1: conCostos ? costosPorTransportista(viajes!.viajes, 1) : [],
    2: conCostos ? costosPorTransportista(viajes!.viajes, 2) : [],
  };
  const costos = conCostos ? costosPorTransportista(viajes!.viajes) : null;
  const totalServicio = actual.datos.viajes.length;
  const clave = (f: Pick<FilaServicio, 'transportista_id' | 'tramo'>) => `${f.transportista_id}:${f.tramo}`;
  const prevDe = new Map(filasPrev.map((f) => [clave(f), f.puntaje]));

  const resumen: FilaResumen[] = filas.map((f) => {
    const costo = costoTramo[f.tramo].find((c) => c.transportista_id === f.transportista_id) ?? null;
    const costoTotal = costos?.find((c) => c.transportista_id === f.transportista_id);
    return {
      ...f,
      anterior: prevDe.get(clave(f)) ?? null,
      riesgos: riesgosDe({
        viajes: actual.datos.viajes.filter((v) => v.transportista_id === f.transportista_id).length,
        totalViajes: totalServicio,
        ausencias: f.ausencias,
        pctSinCosto: costoTotal?.pctSinCosto ?? null,
        puntajesMeses: filasMes.map((lista) => lista.find((x) => clave(x) === clave(f))?.puntaje ?? null),
      }),
      accion: accionSugerida(f.estado, costo?.difRuta ?? null),
      costo,
    };
  });

  return {
    filas: resumen, datos: actual.datos, metas, meses,
    viajesCosto: conCostos ? viajes!.viajes : null,
    totalCosto: conCostos ? totalViajes(viajes!.viajes) : null,
    costos, rutas: conCostos ? costosPorRuta(viajes!.viajes) : null,
    tipoCambio: conCostos ? viajes!.tipoCambio : null,
    error: actual.error,
    errorCostos: viajes?.error,
  };
}
