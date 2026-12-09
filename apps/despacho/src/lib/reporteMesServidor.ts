import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarReporte } from './reportesServidor';
import { cargarCumplimiento } from './cumplimientoServidor';
import { cargarMetas } from './metasServidor';
import { consultarPermisos } from './permisosServidor';
import { formatoHoras, formatoPct, formatoTn, hallazgos, hoyBolivia, resumenCamiones, resumir, type FilaReporte } from './reportes';
import { resumirCumplimiento, type EnvioCumplimiento } from './cumplimiento';
import { MES_VALIDO, mesVecino, periodoMes, puntos } from './tendencia';
import type { Metas } from './metas';

export interface DatosMes {
  mes: string;
  actual: ReturnType<typeof periodoMes>;
  previo: ReturnType<typeof periodoMes>;
  filas: FilaReporte[];
  filasAnt: FilaReporte[];
  envios: EnvioCumplimiento[];
  enviosAnt: EnvioCumplimiento[];
  metas: Metas;
  esComercial: boolean;
  /** Administración, logística o gerencia: el Excel del mes lleva la hoja de costos. */
  veCostos: boolean;
  error?: string;
}

/** Mes pedido (AAAA-MM): por defecto, el mes anterior completo. */
export function leerMes(valor: unknown, hoy = hoyBolivia()): string {
  const mesHoy = hoy.slice(0, 7);
  return typeof valor === 'string' && MES_VALIDO.test(valor) && valor <= mesHoy ? valor : mesVecino(mesHoy, -1);
}

/** Todo lo del mes y del mes anterior, con los permisos de quien consulta. */
export async function cargarDatosMes(mes: string): Promise<DatosMes> {
  const hoy = hoyBolivia();
  const actual = periodoMes(mes, hoy);
  const previo = periodoMes(mesVecino(mes, -1), hoy);
  const supabase = await crearClienteServidor();
  const [rep, repAnt, cum, cumAnt, { metas }, { data: permisos }] = await Promise.all([
    cargarReporte({ desde: actual.desde, hasta: actual.hasta }),
    cargarReporte({ desde: previo.desde, hasta: previo.hasta }),
    cargarCumplimiento({ desde: actual.desde, hasta: actual.hasta, vista: 'envios' }),
    cargarCumplimiento({ desde: previo.desde, hasta: previo.hasta, vista: 'envios' }),
    cargarMetas(),
    consultarPermisos(supabase),
  ]);
  // La frontera de cada camión ya viene de la base (paso registrado o etapas, R2a).
  const [filas, filasAnt] = [rep.filas, repAnt.filas];
  return {
    mes, actual, previo, filas, filasAnt,
    envios: cum.datos?.envios ?? [], enviosAnt: cumAnt.datos?.envios ?? [],
    metas, esComercial: permisos.soloClientesPropios, veCostos: permisos.veCostos,
    error: rep.error ?? cum.error,
  };
}

export interface FilaIndicador {
  nombre: string;
  actual: string;
  anterior: string;
  cambio: string | null;
  meta: string | null;
  estado: 'cumple' | 'bajo' | null;
  base: string;
}

/** Cifras clave del mes frente al anterior (la misma tabla para la página y el Excel). */
export function indicadoresDelMes(d: DatosMes): FilaIndicador[] {
  const r = resumir(d.filas), ra = resumir(d.filasAnt);
  const c = resumirCumplimiento(d.envios), ca = resumirCumplimiento(d.enviosAnt);
  const cam = resumenCamiones(d.filas), cama = resumenCamiones(d.filasAnt);
  const div = (a: number, b: number) => (b ? a / b : null);
  const pct = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;
  const conMeta = (nombre: string, v: number | null, va: number | null, meta: number | null, base: string): FilaIndicador => ({
    nombre, actual: formatoPct(v), anterior: formatoPct(va), cambio: puntos(v, va),
    meta: meta === null ? null : pct(meta * 100), estado: v === null || meta === null ? null : v >= meta ? 'cumple' : 'bajo', base,
  });
  const valor = (nombre: string, actual: string, anterior: string, base: string, cambio: string | null = null): FilaIndicador =>
    ({ nombre, actual, anterior, cambio, meta: null, estado: null, base });
  const cambioNum = (a: number, b: number) => (b ? `${a >= b ? '+' : '−'}${Math.abs(Math.round(((a - b) / b) * 100))} %` : null);
  return [
    conMeta('OTIF (a tiempo y completo)', c.pctOtif, ca.pctOtif, d.metas.otif_pct / 100, `${c.otif} de ${c.conOtif} envíos del programa`),
    conMeta('Envíos a tiempo', c.pctATiempo, ca.pctATiempo, null, `${c.aTiempo} de ${c.medidos} envíos medidos`),
    conMeta('Envíos completos', c.pctCompleto, ca.pctCompleto, null, `${c.completos} de ${c.conPeso} con peso`),
    conMeta('Llegada contra lo estimado al salir', div(r.aTiempo, r.conEstimada), div(ra.aTiempo, ra.conEstimada), d.metas.puntualidad_pct / 100, `${r.aTiempo} de ${r.conEstimada} con llegada estimada`),
    conMeta('Expedientes completos', div(r.docsCompletos, r.entregas), div(ra.docsCompletos, ra.entregas), d.metas.expedientes_pct / 100, `${r.docsCompletos} de ${r.entregas} entregas, con lo que exige cada cliente`),
    conMeta('Señal GPS en ruta', cam.pctSenal, cama.pctSenal, d.metas.senal_pct / 100, `${cam.camiones} camiones de fábrica`),
    valor('Entregas', String(r.entregas), String(ra.entregas), 'misiones entregadas', cambioNum(r.entregas, ra.entregas)),
    valor('Toneladas despachadas', `${formatoTn(r.toneladas)} TN`, `${formatoTn(ra.toneladas)} TN`, 'de las misiones entregadas, pesadas en fábrica', cambioNum(r.toneladas, ra.toneladas)),
    valor('Tiempo de viaje (mediana)', formatoHoras(r.viajeMediana), formatoHoras(ra.viajeMediana), 'de la salida a la entrega'),
    valor('Espera en frontera (mediana)', formatoHoras(r.fronteraMediana), formatoHoras(ra.fronteraMediana), 'de la llegada al cruce, por camión'),
    valor('Entregas con incidencias', `${r.conIncidencias} de ${r.entregas}`, `${ra.conIncidencias} de ${ra.entregas}`, 'alertas o emergencias en el viaje'),
  ];
}

/** «Lo más importante del mes», con las metas vigentes. */
export const notasDelMes = (d: DatosMes) => hallazgos(d.filas, d.filasAnt, d.metas.puntualidad_pct / 100, d.metas.senal_pct / 100);
