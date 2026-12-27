/**
 * Panel gerencial · las dos líneas hoy (01.01). Junta el turno vigente, lo producido en el día de planta y el plan del mismo día. Tres hechos distintos que nunca
 * se reemplazan entre sí: que haya un turno abierto, que la máquina esté en marcha y que se haya anotado producción.
 */
import type { Tramo } from './reglasInv.ts';
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import { ventanaTurno } from '../maquina.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import { FALTA, cifra, num, type CeldaTabla, type Tabla, type Tono } from './modelo.ts';

export interface TurnoHoy {
  id: string; linea_id: string; fecha: string; estado: string; turno: string; inicio: string | null; fin: string | null;
  abierto_en: string | null; cerrado_en: string | null; jefe: string | null; devuelto: boolean; tardio: boolean;
}
/** Señal de un horómetro. Solo vale la de un equipo puesto en servicio; la de uno en prueba no llega hasta aquí. */
export type Senal = 'operando' | 'detenida' | 'falla' | 'sin-senal';
export interface DatosHoy {
  /** Día de planta: de 03:00 a 03:00. De madrugada sigue siendo el de ayer. */
  dia: string; ahora: string;
  /** null: no se pudo leer. */
  resumen: ResumenLinea[] | null; turnos: TurnoHoy[] | null; ultimos: Map<string, string> | null; plan: Map<string, number> | null;
  /** Por turno: minutos parados sin contar dos veces lo simultáneo, y si una parada sigue. null: no se pudo leer. */ paradas?: Map<string, { min: number; abierta: boolean }> | null; /** Harina que cada turno ya anotó en silos. */ anotado?: Map<string, number> | null;
  /** Marcha declarada de los turnos abiertos: arranque y parada de cada máquina, o desde qué hora corrió la línea. La hora programada no cuenta. null: no se pudo leer. */ tramos?: Map<string, TramoMarcha[]> | null; /** Máquinas con capacidad cargada, para el simulador. */ maquinas?: { linea_id: string; nombre: string; nominal: number }[]; /** Paradas de cada turno con su máquina. */ detenidas?: Map<string, Tramo[]> | null;
  marcha: Map<string, Senal>; /** Líneas con un horómetro que todavía está en prueba. */ enPrueba: Set<string>;
}
/** `nominal`: capacidad cargada de esa máquina o de la línea. */
export interface TramoMarcha extends Tramo { nominal: number | null }
export interface Hecho { t: string; tono?: Tono }
export interface LineaHoy {
  id: string; nombre: string; estimado: boolean;
  fisico: Hecho; turno: Hecho; jefe: Hecho; inicio: Hecho; ultimo: Hecho; produccion: Hecho & { kg: number | null }; plan: Hecho & { kg: number | null };
  avance: { pct: number | null; t: string }; ritmo: Hecho; /** Las del turno abierto y las de todo el día de planta, por separado. */ paradas: Hecho; paradasTurno: Hecho & { min: number | null }; paradasDia: Hecho & { min: number | null }; nota: string;
}

const HORA = 3_600_000;
export const hace = (iso: string, ahora: string): string => {
  const h = (Date.parse(ahora) - Date.parse(iso)) / HORA;
  return h < 1 ? `hace ${Math.max(0, Math.round(h * 60))} min` : h < 48 ? `hace ${Math.floor(h)} h` : `hace ${Math.floor(h / 24)} días`;
};
/** Fecha y hora sin lo que sobra: la hora sola si es de hoy; si no, día y hora. */
export const corta = (iso: string, ahora: string): string => { const [d, h] = fechaHoraBo(iso).split(' ') as [string, string]; return d === fechaHoraBo(ahora).split(' ')[0] ? h : `${d.slice(0, 5)} ${h}`; };
/** El turno que manda: el abierto más reciente y, si no hay ninguno, el último que hubo. */
const vigente = (ts: TurnoHoy[]) => { const o = [...ts].sort((a, b) => (b.abierto_en ?? b.fecha).localeCompare(a.abierto_en ?? a.fecha)); return o.find((t) => t.estado === 'abierto') ?? o[0]; };
const FISICO: Record<Exclude<Senal, 'sin-senal'>, Hecho> = { operando: { t: 'En marcha', tono: 'bien' }, detenida: { t: 'Detenida', tono: 'atencion' }, falla: { t: 'En falla', tono: 'alerta' } };

function estadoTurno(t: TurnoHoy | undefined, d: DatosHoy): Hecho {
  if (!d.turnos) return { t: FALTA.lectura, tono: 'atencion' };
  if (!t) return { t: 'Sin turno en los últimos 7 días' };
  if (t.estado !== 'abierto') return t.fecha !== d.dia ? { t: `Sin turno hoy. Último: ${t.turno}, ${fechaBo(t.fecha)}` } : t.estado === 'aprobado' ? { t: `${t.turno}, aprobado`, tono: 'bien' } : { t: `${t.turno}, cerrado y por aprobar`, tono: 'atencion' };
  if (t.devuelto) return { t: `${t.turno}, devuelto para corregir`, tono: 'atencion' };
  const vencio = t.inicio && t.fin ? ventanaTurno(t.fecha, t.inicio, t.fin).finMs : null;
  return vencio !== null && Date.parse(d.ahora) > vencio ? { t: `${t.turno}, abierto fuera de su horario`, tono: 'alerta' } : { t: `${t.turno}, abierto` };
}

export function lineaHoy(l: Pick<ResumenLinea, 'linea_id' | 'linea' | 'estimado'>, d: DatosHoy): LineaHoy {
  const suyos = (d.turnos ?? []).filter((t) => t.linea_id === l.linea_id), t = vigente(suyos), deHoy = !!t && (t.estado === 'abierto' || t.fecha === d.dia);
  const r = d.resumen?.find((x) => x.linea_id === l.linea_id), kg = num(r?.produccion_kg) || null, plan = d.plan?.get(l.linea_id) || null, senal = d.marcha.get(l.linea_id), ultimo = d.ultimos?.get(l.linea_id);
  const sinLeer: Hecho = { t: FALTA.lectura, tono: 'atencion' }, horas = num(r?.horas?.marcha_h), ps = d.paradas, activo = t?.estado === 'abierto' ? t : undefined;
  // El día suma cada turno con sus paradas ya juntadas; sin ese detalle queda el total del resumen.
  const delDia = ps ? suyos.filter((x) => x.fecha === d.dia).reduce((s, x) => s + (ps.get(x.id)?.min ?? 0), 0) : num(r?.horas?.parada_min), delTurno = activo && ps ? ps.get(activo.id) ?? { min: 0, abierta: false } : null, min = (v: number) => (v ? `${Math.round(v)} min` : 'Ninguna');
  const paradasDia: LineaHoy['paradasDia'] = !d.resumen && !ps ? { ...sinLeer, min: null } : { min: delDia ?? 0, t: min(delDia ?? 0) }, paradasTurno: LineaHoy['paradasTurno'] = !activo ? { min: null, t: 'Sin turno activo' } : !delTurno ? { ...(ps === undefined ? { t: 'Sin dato' } : sinLeer), min: null } : { min: delTurno.min, t: `${min(delTurno.min)}${delTurno.abierta ? ', y una sigue' : ''}`, tono: delTurno.abierta ? 'alerta' : undefined };
  return {
    id: l.linea_id, nombre: l.linea, estimado: l.estimado,
    fisico: senal && senal !== 'sin-senal' ? FISICO[senal] : { t: 'Marcha sin confirmar', tono: 'atencion' },
    turno: estadoTurno(t, d), jefe: !d.turnos ? sinLeer : !deHoy ? { t: 'Sin turno hoy' } : t.jefe ? { t: t.jefe } : { t: FALTA.registro, tono: 'atencion' },
    inicio: !d.turnos ? sinLeer : !deHoy || !t.abierto_en ? { t: '—' } : { t: `${corta(t.abierto_en, d.ahora)}${t.tardio ? ', cargado tarde' : ''}` },
    ultimo: d.ultimos === null ? sinLeer : ultimo ? { t: `${corta(ultimo, d.ahora)}, ${hace(ultimo, d.ahora)}`, tono: t?.estado === 'abierto' && Date.parse(d.ahora) - Date.parse(ultimo) > 4 * HORA ? 'atencion' : undefined } : { t: 'Ninguno en 7 días', tono: t?.estado === 'abierto' ? 'atencion' : undefined },
    produccion: { kg, t: !d.resumen ? FALTA.lectura : kg ? cifra(kg, 'kg') : !r || !Number(r.turnos) ? 'Sin turno hoy' : FALTA.registro },
    plan: { kg: plan, t: d.plan === null ? FALTA.lectura : plan ? cifra(plan, 'kg') : 'Sin plan aprobado hoy' },
    // Sin plan no se divide: una meta nula no da un avance.
    avance: { pct: kg && plan ? (kg / plan) * 100 : null, t: kg && plan ? cifra((kg / plan) * 100, '%') : 'Sin avance que medir' },
    ritmo: !d.resumen ? sinLeer : kg && horas ? { t: `${cifra(kg / horas, 'kg')} por hora, ${l.estimado ? 'por fórmula' : 'según horas del turno'}` } : { t: 'Sin dato' },
    paradasTurno, paradasDia, paradas: !d.resumen ? sinLeer : !delTurno ? { t: paradasDia.min ? `${paradasDia.t} en el día` : 'Ninguna anotada' } : { t: `Turno activo: ${paradasTurno.t.toLowerCase()}. Día: ${paradasDia.t.toLowerCase()}`, tono: paradasTurno.tono },
    nota: [l.estimado ? 'Producción estimada por horas de marcha, no pesada.' : 'Producción declarada en sacos, a peso nominal.', d.enPrueba.has(l.linea_id) ? 'Horómetros en prueba: su señal no se usa.' : senal ? '' : 'Sin horómetro en servicio.'].filter(Boolean).join(' '),
  };
}
export const lineasHoy = (lineas: Pick<ResumenLinea, 'linea_id' | 'linea' | 'estimado'>[], d: DatosHoy): LineaHoy[] => lineas.map((l) => lineaHoy(l, d));

/** Lo mismo de la pantalla, en tabla: para el Excel y el PDF. */
export function tablaHoy(xs: LineaHoy[], dia: string): Tabla {
  const c = (h: Hecho): CeldaTabla => ({ t: h.t, tono: h.tono });
  return {
    id: 'lineas-hoy', titulo: 'Líneas hoy', nota: `Día de planta ${fechaBo(dia)}, de 03:00 a 03:00. Harina y leche no se suman. Un turno abierto no prueba que la máquina esté en marcha.`,
    columnas: [{ t: 'Línea' }, { t: 'Estado físico' }, { t: 'Turno' }, { t: 'Jefe' }, { t: 'Inicio' }, { t: 'Último registro' }, { t: 'Producción de hoy', der: true }, { t: 'Plan de hoy', der: true }, { t: 'Avance', der: true }, { t: 'Ritmo' }, { t: 'Paradas del turno activo' }, { t: 'Paradas del día' }, { t: 'Cómo se obtuvo' }],
    filas: xs.map((x) => [{ t: x.nombre }, c(x.fisico), c(x.turno), c(x.jefe), c(x.inicio), c(x.ultimo), { t: x.produccion.t, v: x.produccion.kg }, { t: x.plan.t, v: x.plan.kg }, { t: x.avance.t, v: x.avance.pct === null ? null : Math.round(x.avance.pct * 10) / 10 }, c(x.ritmo), c(x.paradasTurno), c(x.paradasDia), { t: x.nota }]),
    vacio: 'No hay líneas activas.', enlace: { t: 'Abrir turnos', href: '/produccion/turnos' },
  };
}
