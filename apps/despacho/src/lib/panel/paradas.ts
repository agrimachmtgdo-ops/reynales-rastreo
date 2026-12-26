/**
 * Panel gerencial · paradas (01.02). Junta los intervalos que se pisan antes de sumar minutos y dice cuánto se pudo producir en ese tiempo, no cuánto se perdió:
 * nadie anotó si se recuperó. Cuando no se sabe si paró una máquina o las dos se muestran los dos extremos.
 */
import { fechaBo } from '../fechas.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import { cifra, num, suma, type CeldaTabla, type Tabla } from './modelo.ts';

/** Fila de paradas_produccion(). */
export interface Parada { id: string; turno_id: string; fecha: string; turno: string | null; linea_id: string; linea: string; motivo: string; categoria: string | null; tipo: string; equipo_id: string | null; equipo: string | null; inicio: string | null; fin: string | null; abierta: boolean; minutos: number; nota: string | null }
export interface EquipoLinea { id: string; nombre: string; linea_id: string; capacidad: number | null; /** El horómetro ya fue puesto en servicio. */ enServicio: boolean; conHorometro: boolean; /** Alguien confirmó que está puesto en la máquina. */ instalado: boolean }

export const textoHorometro = (e: EquipoLinea): string => (e.enServicio ? 'En servicio' : !e.conHorometro ? 'No tiene' : e.instalado ? 'En prueba' : 'En prueba, sin instalar');

/** Minutos de reloj cubiertos por los intervalos: lo simultáneo cuenta una vez. Una parada sin hora de inicio o de fin suma sus minutos aparte. */
export function minutosNetos(ps: Pick<Parada, 'inicio' | 'fin' | 'minutos'>[]): number {
  const con = ps.filter((x) => x.inicio && x.fin && Date.parse(x.fin) >= Date.parse(x.inicio)).map((x) => [Date.parse(x.inicio!), Date.parse(x.fin!)] as [number, number]).sort((a, b) => a[0] - b[0]), sin = ps.filter((x) => !x.inicio || !x.fin || Date.parse(x.fin) < Date.parse(x.inicio));
  let total = 0, hasta = -Infinity;
  for (const [a, b] of con) { total += Math.max(0, b - Math.max(a, hasta)); hasta = Math.max(hasta, b); }
  return Math.round(total / 60_000) + suma(sin.map((x) => Number(x.minutos)));
}

export interface Potencial { min: number; max: number }
/** Kilos que esos minutos permitían, según cuántas máquinas pararon. Un equipo anotado sin más explicación es uno; si no se anotó, o hay una nota que puede decir otra cosa, va de una a todas. */
export function potencial(p: Pick<Parada, 'equipo_id' | 'nota' | 'minutos'>, equipos: EquipoLinea[], capacidad: number | null): Potencial | null {
  const caps = equipos.map((e) => e.capacidad).filter((x): x is number => !!x), todas = caps.length ? suma(caps) : capacidad;
  if (!todas) return null;
  const una = equipos.find((e) => e.id === p.equipo_id)?.capacidad ?? (caps.length ? Math.min(...caps) : todas), kg = (c: number) => (Number(p.minutos) / 60) * c;
  return { min: kg(una), max: kg(p.equipo_id && !p.nota ? una : todas) };
}
const rango = (x: Potencial | null): CeldaTabla => (!x ? { t: 'Sin capacidad cargada', v: null } : Math.round(x.min) === Math.round(x.max) ? { t: cifra(x.max, 'kg'), v: Math.round(x.max) } : { t: `${cifra(x.min, 'kg')} a ${cifra(x.max, 'kg')}`, v: null });
const sumar = (xs: (Potencial | null)[]): Potencial | null => (xs.some((x) => !x) || !xs.length ? null : { min: suma(xs.map((x) => x!.min)), max: suma(xs.map((x) => x!.max)) });
/** Lo programado no es una pérdida. */
const cuenta = (p: Parada) => p.tipo !== 'planificada';
const TIPO: Record<string, string> = { planificada: 'Programada', no_planificada: 'No programada', externa: 'Externa' };

export interface Causa { motivo: string; tipos: string; veces: number; minutos: number; pct: number; acumulado: number; kg: Potencial | null }
/** De la causa que más tiempo quitó a la que menos. Los porcentajes son sobre los minutos de todas las causas, que pueden ser simultáneas. */
export function pareto(ps: Parada[], equipos: EquipoLinea[], capacidad: number | null): Causa[] {
  const g = new Map<string, Parada[]>();
  for (const p of ps.filter(cuenta)) g.set(p.motivo, [...(g.get(p.motivo) ?? []), p]);
  const filas = [...g].map(([motivo, xs]) => ({ motivo, tipos: [...new Set(xs.map((x) => TIPO[x.tipo] ?? x.tipo))].join(' y '), veces: xs.length, minutos: minutosNetos(xs), kg: sumar(xs.map((x) => potencial(x, equipos, capacidad))) })).sort((a, b) => b.minutos - a.minutos || a.motivo.localeCompare(b.motivo, 'es'));
  const total = suma(filas.map((x) => x.minutos));
  let acum = 0;
  return filas.map((x) => { acum += x.minutos; return { ...x, pct: total ? (x.minutos / total) * 100 : 0, acumulado: total ? (acum / total) * 100 : 0 }; });
}

const hora = (iso: string | null) => (iso ? new Date(iso).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false }) : '—');
export function tablasParadas(l: ResumenLinea, ps: Parada[] | null, equipos: EquipoLinea[]): Tabla[] {
  const cod = l.codigo ?? l.linea_id, nombre = l.linea.toLowerCase(), suyas = (ps ?? []).filter((p) => p.linea_id === l.linea_id), eq = equipos.filter((e) => e.linea_id === l.linea_id), causas = pareto(suyas, eq, num(l.capacidad_kg_h)), malas = suyas.filter(cuenta), netos = minutosNetos(malas), brutos = suma(causas.map((x) => x.minutos)), sinEquipo = eq.length > 1 ? malas.filter((p) => !p.equipo_id).length : 0;
  const vacio = ps === null ? 'No se pudieron leer las paradas.' : 'Ninguna parada anotada en el período.';
  return [
    { id: `pareto-${cod}`, titulo: `Qué paró la línea, ${nombre}`, columnas: [{ t: 'Causa anotada' }, { t: 'Tipo' }, { t: 'Veces', der: true }, { t: 'Tiempo', der: true }, { t: 'Parte', der: true }, { t: 'Acumulado', der: true }, { t: 'Capacidad de ese tiempo', der: true }], vacio,
      nota: `${malas.length ? `Hubo paradas durante ${cifra(netos / 60, 'h')}, sin contar dos veces lo simultáneo${brutos > netos ? `; las causas suman ${cifra(brutos / 60, 'h')} porque algunas coincidieron` : ''}. ${sinEquipo ? `En ${sinEquipo} de ${malas.length} no se anotó qué máquina paró: por eso hay un rango. ` : ''}` : ''}La capacidad es lo que se podía producir a ritmo nominal, no una pérdida comprobada: nadie anotó si se recuperó. Lo programado no entra.`,
      filas: causas.map((x) => [{ t: x.motivo }, { t: x.tipos }, { t: String(x.veces), v: x.veces }, { t: cifra(x.minutos / 60, 'h'), v: Math.round(x.minutos / 6) / 10 }, { t: cifra(x.pct, '%'), v: Math.round(x.pct * 10) / 10 }, { t: cifra(x.acumulado, '%'), v: Math.round(x.acumulado * 10) / 10 }, rango(x.kg)]) },
    { id: `paradas-${cod}`, titulo: `Cada parada, ${nombre}`, plegada: true, nota: 'La causa es la que eligió quien la anotó. La causa raíz, el responsable de corregirla y lo recuperado todavía no se registran.',
      columnas: [{ t: 'Fecha' }, { t: 'Turno' }, { t: 'Causa' }, { t: 'Tipo' }, { t: 'De' }, { t: 'A' }, { t: 'Minutos', der: true }, { t: 'Qué paró' }, { t: 'Nota' }], vacio,
      filas: [...suyas].sort((a, b) => b.fecha.localeCompare(a.fecha) || (b.inicio ?? '').localeCompare(a.inicio ?? '')).map((p) => [{ t: fechaBo(p.fecha) }, { t: p.turno ?? 'Sin turno' }, { t: p.motivo }, { t: TIPO[p.tipo] ?? p.tipo }, { t: hora(p.inicio) }, { t: p.abierta ? 'Sigue' : hora(p.fin), tono: p.abierta ? 'alerta' : undefined }, { t: String(Math.round(Number(p.minutos))), v: Math.round(Number(p.minutos)) }, p.equipo ? { t: p.equipo } : { t: eq.length ? 'Sin anotar' : 'La línea', tono: eq.length ? 'atencion' : undefined }, { t: p.nota ?? '—' }]), enlace: { t: 'Abrir reportes', href: '/produccion/reportes' } },
  ];
}
