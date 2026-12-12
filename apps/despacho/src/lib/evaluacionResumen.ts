import 'server-only';
import { cargarServicio } from './evaluacionServidor';
import { cargarMetas } from './metasServidor';
import { cargarViajes } from './costosServidor';
import {
  accionSugerida, costosPorRuta, costosPorTransportista, evaluarServicio, metasServicio, periodoPrevio, riesgosDe,
  type CostoRuta, type CostoTransportista, type DatosServicio, type FilaServicio, type MetasServicio, type Riesgo, type Tramo,
} from './evaluacion';
import { totalViajes, type TotalViajes, type ViajeCosto } from './viajes';

export interface FilaResumen extends FilaServicio {
  /** Puntaje de los 90 días anteriores (null si no tenía). */
  anterior: number | null;
  riesgos: Riesgo[];
  accion: string;
  /** Solo con permiso de costos: costo del transportista en este tramo. */
  costo: CostoTransportista | null;
}

export interface ResumenEvaluacion {
  filas: FilaResumen[];
  datos: DatosServicio;
  metas: MetasServicio;
  /** Costos (null sin permiso). */
  viajesCosto: ViajeCosto[] | null;
  totalCosto: TotalViajes | null;
  costos: Record<Tramo, CostoTransportista[]> | null;
  rutas: CostoRuta[] | null;
  tipoCambio: number | null;
  error?: string;
  errorCostos?: string;
}

const clave = (f: Pick<FilaServicio, 'transportista_id' | 'tramo'>) => `${f.transportista_id}:${f.tramo}`;

/**
 * Todo el resumen de una ventana de 90 días: puntaje por tramo con su variación frente a los 90 días
 * anteriores, riesgos, costo frente a los demás en su ruta del tramo y acción sugerida.
 */
export async function armarResumen(desde: string, hasta: string, veCostos: boolean): Promise<ResumenEvaluacion> {
  const prev = periodoPrevio(desde, hasta);
  const [actual, anterior, { metas: m }, viajes] = await Promise.all([
    cargarServicio(desde, hasta),
    cargarServicio(prev.desde, prev.hasta),
    cargarMetas(),
    veCostos ? cargarViajes(desde, hasta) : Promise.resolve(null),
  ]);
  const metas = metasServicio(m.senal_pct);
  const filas = evaluarServicio(actual.datos, metas);
  const prevDe = new Map(evaluarServicio(anterior.datos, metas).map((f) => [clave(f), f.puntaje]));

  const conCostos = !!viajes && !viajes.error;
  const costos: Record<Tramo, CostoTransportista[]> | null = conCostos
    ? { 1: costosPorTransportista(viajes!.viajes, 1), 2: costosPorTransportista(viajes!.viajes, 2) }
    : null;
  const totales = conCostos ? costosPorTransportista(viajes!.viajes) : null;
  const totalServicio = actual.datos.viajes.length;

  const resumen: FilaResumen[] = filas.map((f) => {
    const costo = costos?.[f.tramo].find((c) => c.transportista_id === f.transportista_id) ?? null;
    return {
      ...f,
      anterior: prevDe.get(clave(f)) ?? null,
      riesgos: riesgosDe({
        viajes: actual.datos.viajes.filter((v) => v.transportista_id === f.transportista_id).length,
        totalViajes: totalServicio,
        ausencias: f.ausencias,
        pctSinCosto: totales?.find((c) => c.transportista_id === f.transportista_id)?.pctSinCosto ?? null,
      }),
      accion: accionSugerida(f.estado, costo?.difRuta ?? null),
      costo,
    };
  });

  return {
    filas: resumen, datos: actual.datos, metas,
    viajesCosto: conCostos ? viajes!.viajes : null,
    totalCosto: conCostos ? totalViajes(viajes!.viajes) : null,
    costos, rutas: conCostos ? costosPorRuta(viajes!.viajes) : null,
    tipoCambio: conCostos ? viajes!.tipoCambio : null,
    error: actual.error ?? anterior.error,
    errorCostos: viajes?.error,
  };
}
