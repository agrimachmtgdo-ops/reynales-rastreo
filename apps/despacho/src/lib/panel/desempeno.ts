/**
 * Panel gerencial · Desempeño y confiabilidad (PG-04). Muestra hechos, no califica personas: no hay puntajes ni orden de mérito.
 * Un registro tardío puede deberse al operador, a una falla del sistema, a un turno que no trabajó o a otra área; si nadie anotó
 * la causa, se dice «Pendiente de registro» y no se atribuye a nadie.
 */
import type { Tiempos } from '../alarmasTiempos.ts';
import { cifra, sinCifra, type Indicador, type Seccion, type Tabla } from './modelo.ts';
import { textoTramo, type Periodo } from './periodo.ts';

export interface TurnoRegistro { id: string; fecha: string; estado: string; linea: string; jefe: string | null; registro_tardio: boolean; cierre_tardio: boolean; devuelto: boolean; reabierto: boolean; motivo: string | null }
export interface DatosDesempeno { tiempos: Tiempos | null; turnos: TurnoRegistro[] | null }

export type Causa = 'operador' | 'sistema' | 'sin_turno' | 'otra_area' | 'sin_registro';
export const CAUSA: Record<Causa, string> = { operador: 'Demora o error al anotar', sistema: 'Problema del sistema', sin_turno: 'Turno que no trabajó', otra_area: 'Depende de otra área', sin_registro: 'Pendiente de registro' };
const llano = (t: string) => t.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
/** Causa según el motivo que escribió la persona. Lo que no se reconoce queda sin causa: no se adivina. */
export function causa(motivo: string | null): Causa {
  const t = llano(motivo ?? '');
  if (/sistema|internet|conexion|servidor|aplicacion|no cargaba/.test(t)) return 'sistema';
  if (/no (trabajo|hubo turno|se trabajo)|sin turno|turno suspendido/.test(t)) return 'sin_turno';
  if (/calidad|almacen|balanza|mantenimiento|logistica|otra area/.test(t)) return 'otra_area';
  if (/olvid|demora|error (de|al) (registr|anot|carg)|anotad[oa] mal|se registro mal|equivoc/.test(t)) return 'operador';
  return 'sin_registro';
}

export function seccionesDesempeno(d: DatosDesempeno, p: Periodo): Seccion[] {
  const corte = textoTramo(p), t = d.tiempos, ts = d.turnos;
  const base = { id: 'a-tiempo', nombre: 'Avisos resueltos a tiempo', unidad: '%' as const, certeza: 'calculado' as const, alcance: 'De los que tienen plazo y ya se pueden evaluar', fuente: 'Tiempo de respuesta', corte, enlace: '/reportes/alarmas' };
  const aTiempo: Indicador = !t ? sinCifra(base, 'lectura', 'No se pudo leer.') : t.pct === null ? sinCifra(base, 'insuficiente', 'Ningún aviso con plazo se puede evaluar todavía.') : { ...base, valor: t.pct * 100, nota: `${t.aTiempo} de ${t.evaluadas} exigibles.`, tono: t.pct >= 0.9 ? 'bien' : t.pct >= 0.7 ? 'atencion' : 'alerta' };
  const cerrados = ts?.filter((x) => x.estado !== 'abierto') ?? [], tarde = cerrados.filter((x) => x.registro_tardio || x.cierre_tardio), corr = cerrados.filter((x) => x.devuelto || x.reabierto);
  const uno = (id: string, nombre: string, n: number, alcance: string): Indicador => {
    const b = { id, nombre, unidad: 'casos' as const, certeza: 'documentos' as const, alcance, fuente: 'Turnos de planta', corte, enlace: '/produccion/turnos' };
    return !ts ? sinCifra(b, 'lectura', 'No se pudieron leer los turnos.') : !cerrados.length ? sinCifra(b, 'registro', 'No hay turnos cerrados en el período.') : { ...b, valor: n, tono: 'neutro' };
  };
  const areas: Tabla = {
    id: 'areas', titulo: 'Respuesta por área', nota: 'Tiempo laboral hasta resolver. Lo abierto dentro de su plazo todavía no se evalúa.', columnas: [{ t: 'Área' }, { t: 'Avisos', der: true }, { t: 'Exigibles', der: true }, { t: 'A tiempo', der: true }, { t: 'Cumplimiento', der: true }, { t: 'Escalados', der: true }],
    filas: (t?.areas ?? []).map((a) => [{ t: a.area }, { t: String(a.alarmas), v: a.alarmas }, { t: String(a.evaluadas), v: a.evaluadas }, { t: String(a.aTiempo), v: a.aTiempo }, a.pct === null ? { t: 'Información insuficiente', v: null } : { t: cifra(a.pct * 100, '%'), v: Math.round(a.pct * 1000) / 10 }, { t: String(a.escalaron), v: a.escalaron }]),
    vacio: 'No hay avisos con plazo en el período.', enlace: { t: 'Abrir tiempo de respuesta', href: '/reportes/alarmas' },
  };
  const jefes = new Map<string, TurnoRegistro[]>();
  for (const x of cerrados) { const k = x.jefe ?? 'Sin jefe anotado'; jefes.set(k, [...(jefes.get(k) ?? []), x]); }
  const personas: Tabla = {
    id: 'jefes', titulo: 'Registro de turnos por jefe', nota: 'Son hechos para conversar, no una calificación. Un registro tardío no dice por qué ocurrió. Aquí no entra ningún rendimiento: mientras el consumo se estime a partir de lo producido, el rendimiento es aparente y no evalúa a nadie.', columnas: [{ t: 'Jefe de turno' }, { t: 'Turnos cerrados', der: true }, { t: 'Registrados a tiempo', der: true }, { t: 'Registrados tarde', der: true }, { t: 'Devueltos o reabiertos', der: true }],
    filas: [...jefes.entries()].sort(([a], [b]) => a.localeCompare(b, 'es')).map(([j, xs]) => { const v = xs.filter((x) => x.registro_tardio || x.cierre_tardio).length, c = xs.filter((x) => x.devuelto || x.reabierto).length; return [{ t: j }, { t: String(xs.length), v: xs.length }, { t: String(xs.length - v), v: xs.length - v }, { t: String(v), v }, { t: String(c), v: c }]; }),
    vacio: 'No hay turnos cerrados en el período.', enlace: { t: 'Abrir turnos', href: '/produccion/turnos' },
  };
  const casos = [...new Set([...tarde, ...corr])], porCausa = new Map<Causa, number>();
  for (const x of casos) { const c = causa(x.motivo); porCausa.set(c, (porCausa.get(c) ?? 0) + 1); }
  const causas: Tabla = {
    id: 'causas', titulo: 'Causa de atrasos y correcciones', nota: 'Sale del motivo escrito. Donde nadie lo escribió no se atribuye a nadie.', columnas: [{ t: 'Causa' }, { t: 'Turnos', der: true }],
    filas: (Object.keys(CAUSA) as Causa[]).filter((c) => porCausa.has(c)).map((c) => [{ t: CAUSA[c] }, { t: String(porCausa.get(c)), v: porCausa.get(c) }]), vacio: 'No hubo atrasos ni correcciones en el período.',
  };
  return [
    { titulo: 'Cumplimiento', indicadores: [aTiempo, uno('tardios', 'Turnos registrados tarde', tarde.length, `De ${cerrados.length} turnos cerrados`), uno('corregidos', 'Turnos devueltos o reabiertos', corr.length, `De ${cerrados.length} turnos cerrados`)], tablas: [areas] },
    { titulo: 'Registro de planta', tablas: [personas, causas] },
  ];
}
