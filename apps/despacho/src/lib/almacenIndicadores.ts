/**
 * Reporte de almacén (Fase D1): metas ajustables, toneladas por día y turno, y alertas de carga
 * y seguridad de las Fases B y C. Funciones puras: los datos los arma almacenIndicadoresServidor.
 */

export interface MetasAlmacen { puerta_horas: number; a_tiempo_pct: number; lotes_fuera_pct: number; sin_liberar: number; sin_muestra: number }
export interface TurnosAlmacen { dia: string; noche: string }

/** Valores iniciales sugeridos (plan de mejoras de Almacén, 2026-12-01). */
export const METAS_INICIALES: MetasAlmacen = { puerta_horas: 3, a_tiempo_pct: 95, lotes_fuera_pct: 2, sin_liberar: 0, sin_muestra: 0 };
export const TURNOS_INICIALES: TurnosAlmacen = { dia: '06:00', noche: '18:00' };

const num = (v: unknown, d: number) => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? d : Number(v));
const hora = (v: unknown, d: string) => (typeof v === 'string' && /^([01]\d|2[0-3]):[0-5]\d$/.test(v) ? v : d);

export function leerMetas(v: unknown): MetasAlmacen {
  const o = (v && typeof v === 'object' ? v : {}) as Record<string, unknown>;
  return {
    puerta_horas: num(o.puerta_horas, METAS_INICIALES.puerta_horas),
    a_tiempo_pct: num(o.a_tiempo_pct, METAS_INICIALES.a_tiempo_pct),
    lotes_fuera_pct: num(o.lotes_fuera_pct, METAS_INICIALES.lotes_fuera_pct),
    sin_liberar: num(o.sin_liberar, METAS_INICIALES.sin_liberar),
    sin_muestra: num(o.sin_muestra, METAS_INICIALES.sin_muestra),
  };
}
export function leerTurnos(v: unknown): TurnosAlmacen {
  const o = (v && typeof v === 'object' ? v : {}) as Record<string, unknown>;
  return { dia: hora(o.dia, TURNOS_INICIALES.dia), noche: hora(o.noche, TURNOS_INICIALES.noche) };
}

/** Fecha y minutos del día en Bolivia (UTC-4, sin horario de verano). */
function enBolivia(iso: string) {
  const d = new Date(Date.parse(iso) - 4 * 3_600_000);
  return { fecha: d.toISOString().slice(0, 10), minutos: d.getUTCHours() * 60 + d.getUTCMinutes() };
}
const aMinutos = (h: string) => Number(h.slice(0, 2)) * 60 + Number(h.slice(3, 5));

/**
 * Turno y «día de trabajo» de un instante. El turno de noche que pasa la medianoche cuenta en el día
 * en que empezó: un camión cerrado a las 02:00 del martes es de la noche del lunes.
 */
export function turnoDe(iso: string, t: TurnosAlmacen): { turno: 'dia' | 'noche'; fecha: string } {
  const { fecha, minutos } = enBolivia(iso);
  const dia = aMinutos(t.dia), noche = aMinutos(t.noche);
  if (minutos >= dia && minutos < noche) return { turno: 'dia', fecha };
  if (minutos >= noche) return { turno: 'noche', fecha };
  return { turno: 'noche', fecha: enBolivia(new Date(Date.parse(iso) - 86_400_000).toISOString()).fecha };
}

export const fechaBolivia = (iso: string) => enBolivia(iso).fecha;

export interface CamionAlmacen {
  id: string; salida: string; fin_carga: string | null; llegada_fabrica: string | null;
  toneladas_cargadas: number | null; fecha_programada: string | null;
}

/** Toneladas y camiones por día y turno, con todos los días del período aunque estén vacíos. */
export function porDiaYTurno(camiones: CamionAlmacen[], desde: string, hasta: string, t: TurnosAlmacen) {
  const dias = new Map<string, { fecha: string; dia: number; noche: number; camiones: number }>();
  for (let f = desde; f <= hasta; f = new Date(Date.parse(`${f}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10)) {
    dias.set(f, { fecha: f, dia: 0, noche: 0, camiones: 0 });
    if (dias.size > 400) break;
  }
  for (const c of camiones) {
    const { turno, fecha } = turnoDe(c.fin_carga ?? c.salida, t);
    const d = dias.get(fecha);
    if (!d) continue;
    d[turno] += Number(c.toneladas_cargadas ?? 0);
    d.camiones += 1;
  }
  return [...dias.values()];
}

/** Horas desde la llegada a la puerta hasta la salida de fábrica. */
export const puertaAPuerta = (c: Pick<CamionAlmacen, 'llegada_fabrica' | 'salida'>) =>
  c.llegada_fabrica ? Math.max(0, (Date.parse(c.salida) - Date.parse(c.llegada_fabrica)) / 3_600_000) : null;

/** ¿Salió el día programado (o antes)? null si el envío no tiene fecha programada. */
export const salioATiempo = (c: Pick<CamionAlmacen, 'salida' | 'fecha_programada'>) =>
  c.fecha_programada ? fechaBolivia(c.salida) <= c.fecha_programada : null;

/** Alertas de carga y seguridad que dejan las Fases B y C en la misión, con su nombre para el reporte. */
export const ALERTAS_ALMACEN = [
  { motivo: 'tara_anomala', texto: 'Tara fuera de lo habitual' },
  { motivo: 'sobrepeso', texto: 'Sobrepeso' },
  { motivo: 'sacos_diferencia', texto: 'Sacos distintos a los lotes' },
  { motivo: 'sin_muestra_testigo', texto: 'Cierre sin muestra testigo' },
  { motivo: 'identidad_no_coincide', texto: 'Chofer o placa distintos' },
  { motivo: 'precinto_fuera_talonario', texto: 'Precinto fuera de talonario' },
  { motivo: 'lote_no_liberado', texto: 'Lote sin liberar cargado' },
  { motivo: 'sin_cuadrilla', texto: 'Cierre sin cuadrilla' },
] as const;
export type MotivoAlerta = (typeof ALERTAS_ALMACEN)[number]['motivo'];

export interface AlertaAlmacen {
  motivo: MotivoAlerta; ocurrido_en: string; asignacion_id: string; mision_id: string; mision: string;
  placa: string; transportista_id: string; transportista: string;
}

/** Cuenta las alertas por motivo (todas, aunque sean 0) y por transportista. */
export function contarAlertas(alertas: AlertaAlmacen[]) {
  const porMotivo = ALERTAS_ALMACEN.map((a) => ({ ...a, veces: alertas.filter((x) => x.motivo === a.motivo).length }));
  const trans = new Map<string, { transportista_id: string; transportista: string; total: number; por: Record<string, number> }>();
  for (const a of alertas) {
    const t = trans.get(a.transportista_id) ?? { transportista_id: a.transportista_id, transportista: a.transportista, total: 0, por: {} };
    t.total += 1;
    t.por[a.motivo] = (t.por[a.motivo] ?? 0) + 1;
    trans.set(a.transportista_id, t);
  }
  return { porMotivo, porTransportista: [...trans.values()].sort((a, b) => b.total - a.total) };
}

export interface ResultadoMeta { id: keyof MetasAlmacen; titulo: string; valor: string; meta: string; cumple: boolean | null; detalle: string }

const pct = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;
const horas = (h: number) => {
  const m = Math.round(h * 60);
  return m < 60 ? `${m} min` : `${Math.floor(m / 60)} h${m % 60 ? ` ${String(m % 60).padStart(2, '0')}` : ''}`;
};

/** Las cinco metas del reporte, con semáforo. cumple = null cuando aún no hay datos para medirla. */
export function evaluarMetas(m: MetasAlmacen, d: {
  puertaMediana: number | null; conPuerta: number;
  aTiempo: number; conFecha: number;
  lotesFuera: number; conBalanza: number;
  sinLiberar: number; sinMuestra: number; salidas: number;
}): ResultadoMeta[] {
  const aTiempoPct = d.conFecha ? (d.aTiempo / d.conFecha) * 100 : null;
  const fueraPct = d.conBalanza ? (d.lotesFuera / d.conBalanza) * 100 : null;
  return [
    { id: 'puerta_horas', titulo: 'Puerta a puerta (mediana)', valor: d.puertaMediana == null ? '—' : horas(d.puertaMediana),
      meta: `menos de ${horas(m.puerta_horas)}`, cumple: d.puertaMediana == null ? null : d.puertaMediana < m.puerta_horas,
      detalle: `${d.conPuerta} camiones con llegada marcada` },
    { id: 'a_tiempo_pct', titulo: 'Salen el día programado', valor: aTiempoPct == null ? '—' : pct(aTiempoPct),
      meta: `${pct(m.a_tiempo_pct)} o más`, cumple: aTiempoPct == null ? null : aTiempoPct >= m.a_tiempo_pct,
      detalle: `${d.aTiempo} de ${d.conFecha} con fecha programada` },
    { id: 'lotes_fuera_pct', titulo: 'Lotes vs balanza fuera de tolerancia', valor: fueraPct == null ? '—' : pct(fueraPct),
      meta: `menos de ${pct(m.lotes_fuera_pct)}`, cumple: fueraPct == null ? null : fueraPct < m.lotes_fuera_pct || (m.lotes_fuera_pct === 0 && fueraPct === 0),
      detalle: `${d.lotesFuera} de ${d.conBalanza} con lotes y balanza` },
    { id: 'sin_liberar', titulo: 'Lotes sin liberar despachados', valor: String(d.sinLiberar),
      meta: m.sin_liberar ? `${m.sin_liberar} o menos` : '0', cumple: d.salidas ? d.sinLiberar <= m.sin_liberar : null, detalle: 'alertas de lote al cargar' },
    { id: 'sin_muestra', titulo: 'Cierres sin muestra testigo', valor: String(d.sinMuestra),
      meta: m.sin_muestra ? `${m.sin_muestra} o menos` : '0', cumple: d.salidas ? d.sinMuestra <= m.sin_muestra : null, detalle: 'cierres de carga del período' },
  ];
}
