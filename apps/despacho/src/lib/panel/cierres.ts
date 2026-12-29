/**
 * Panel gerencial · en qué situación está cada cierre (auditoría del 26/12). Un cierre que venció, uno que todavía está dentro de su plazo y uno que ya se hizo y espera
 * aprobación piden cosas distintas a personas distintas: nunca se juntan en una sola cuenta. Aquí no se cierra, aprueba ni reabre nada.
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import { ventanaTurno } from '../maquina.ts';
import type { ResumenLinea } from '../resumenProduccion.ts';
import type { TurnoHoy } from './hoy.ts';
import type { CeldaTabla, Tabla } from './modelo.ts';
import type { TurnoPanel } from './produccion.ts';
import type { DatosPanel } from './vistas.ts';

/** Cierre del día vigente (sin anular). */
export interface CierreRegistrado { linea_id: string; fecha: string; estado: string; registrado_en: string | null }
export type Situacion = 'vencido' | 'en-plazo' | 'por-declarar' | 'por-aprobar';
export const SITUACION: Record<Situacion, string> = { vencido: 'Vencido, sin hacer', 'en-plazo': 'Pendiente, dentro del plazo', 'por-declarar': 'Cerrado, falta declarar', 'por-aprobar': 'Hecho, falta aprobar' };
export interface CierrePendiente { que: 'dia' | 'turno'; linea_id: string; linea: string; fecha: string; turno: string | null; situacion: Situacion; /** Hasta cuándo se puede hacer; null si ya se hizo. */ limite: string | null; /** Desde cuándo espera aprobación. */ desde: string | null }

/** El cierre del día se espera hasta las 12:00 del día siguiente en Bolivia: la misma hora que usa la pantalla de cierres. */
export const limiteCierreDia = (fecha: string) => new Date(Date.parse(`${fecha}T12:00:00-04:00`) + 24 * 3_600_000).toISOString();
/** `declarar`: turnos cerrados que todavía deben declarar HIS-EXT, y por eso no se pueden aprobar. null: no se pudo leer y no se separan. `cierres` null: no se pudieron leer; entonces no se afirma nada sobre el cierre del día. `desde`: primer día en que la línea cierra por día. */
export function cierresPendientes(lineas: Pick<ResumenLinea, 'linea_id' | 'linea' | 'registro_consumo'>[], turnos: Pick<TurnoPanel, 'id' | 'linea_id' | 'fecha' | 'turno' | 'estado'>[], recientes: TurnoHoy[], cierres: CierreRegistrado[] | null, ahora: string, desde: Map<string, string | null> = new Map(), declarar: ReadonlySet<string> | null = null): CierrePendiente[] {
  const r: CierrePendiente[] = [], reloj = Date.parse(ahora), detalle = new Map(recientes.map((t) => [t.id, t]));
  for (const l of lineas) {
    const suyos = turnos.filter((t) => t.linea_id === l.linea_id), base = { linea_id: l.linea_id, linea: l.linea };
    for (const t of suyos) {
      const x = detalle.get(t.id), fin = x?.inicio && x.fin ? ventanaTurno(t.fecha, x.inicio, x.fin).finMs : null, b = { ...base, que: 'turno' as const, fecha: t.fecha, turno: t.turno ?? null };
      if (t.estado === 'cerrado') r.push({ ...b, situacion: declarar?.has(t.id) ? 'por-declarar' : 'por-aprobar', limite: null, desde: x?.cerrado_en ?? null });
      else if (t.estado === 'abierto') r.push({ ...b, situacion: fin !== null ? (reloj > fin ? 'vencido' : 'en-plazo') : Date.parse(`${t.fecha}T07:00:00Z`) + 24 * 3_600_000 < reloj ? 'vencido' : 'en-plazo', limite: fin === null ? null : new Date(fin).toISOString(), desde: null });
    }
    if (l.registro_consumo !== 'dia' || !cierres) continue;
    const inicio = desde.get(l.linea_id) ?? null;
    for (const fecha of new Set(suyos.map((t) => t.fecha))) {
      if (inicio && fecha < inicio) continue;
      const c = cierres.find((x) => x.linea_id === l.linea_id && x.fecha === fecha), limite = limiteCierreDia(fecha), b = { ...base, que: 'dia' as const, fecha, turno: null };
      if (c?.estado === 'registrado') r.push({ ...b, situacion: 'por-aprobar', limite: null, desde: c.registrado_en });
      else if (!c) r.push({ ...b, situacion: reloj > Date.parse(limite) ? 'vencido' : 'en-plazo', limite, desde: null });
    }
  }
  const orden: Situacion[] = ['vencido', 'en-plazo', 'por-declarar', 'por-aprobar'];
  return r.sort((a, b) => orden.indexOf(a.situacion) - orden.indexOf(b.situacion) || a.fecha.localeCompare(b.fecha) || a.que.localeCompare(b.que));
}
export const contarCierres = (xs: CierrePendiente[]) => ({ vencidos: xs.filter((x) => x.situacion === 'vencido').length, enPlazo: xs.filter((x) => x.situacion === 'en-plazo').length, porDeclarar: xs.filter((x) => x.situacion === 'por-declarar').length, porAprobar: xs.filter((x) => x.situacion === 'por-aprobar').length });
export function textoCierres(xs: CierrePendiente[]): string { const c = contarCierres(xs), p = [c.vencidos && `${c.vencidos} ${c.vencidos === 1 ? 'vencido' : 'vencidos'}`, c.enPlazo && `${c.enPlazo} en plazo`, c.porDeclarar && `${c.porDeclarar} por declarar`, c.porAprobar && `${c.porAprobar} por aprobar`].filter(Boolean); return p.length ? p.join(', ') : 'Al día'; }

const horas = (iso: string, ahora: string) => { const h = Math.floor((Date.parse(ahora) - Date.parse(iso)) / 3_600_000); return h < 48 ? `${h} h` : `${Math.floor(h / 24)} días`; };
export function tablaCierres(xs: CierrePendiente[], ahora: string, leidos: boolean): Tabla {
  const tono = { vencido: 'alerta', 'en-plazo': undefined, 'por-declarar': 'atencion', 'por-aprobar': 'atencion' } as const;
  return {
    id: 'cierres', titulo: 'Cierres vencidos, en plazo, por declarar y por aprobar', plegada: xs.length > 12,
    nota: `${leidos ? '' : 'No se pudieron leer los cierres del día: aquí van solo los de turno. '}El cierre del día se espera hasta las 12:00 del día siguiente; el de turno, hasta su hora de salida. Las 24 horas para aprobar que fijó Gerencia todavía no están activas: se muestra cuánto espera cada uno, sin marcarlo como vencido.`,
    columnas: [{ t: 'Situación' }, { t: 'Cierre' }, { t: 'Línea' }, { t: 'Día' }, { t: 'Plazo o espera' }, { t: 'A quién le toca' }], vacio: 'Todos los cierres del período están hechos y aprobados.', enlace: { t: 'Abrir turnos', href: '/produccion/turnos' },
    filas: xs.map((x): CeldaTabla[] => [{ t: SITUACION[x.situacion], tono: tono[x.situacion] }, { t: x.que === 'dia' ? 'Cierre del día' : `Turno${x.turno ? ` ${x.turno.toLowerCase()}` : ''}` }, { t: x.linea }, { t: fechaBo(x.fecha) },
      { t: x.situacion === 'por-aprobar' || x.situacion === 'por-declarar' ? (x.desde ? `Espera hace ${horas(x.desde, ahora)}` : 'Sin fecha de cierre') : x.limite ? `${x.situacion === 'vencido' ? 'Venció el' : 'Hasta el'} ${fechaHoraBo(x.limite)}` : 'Sin horario anotado' }, { t: x.situacion === 'por-aprobar' ? 'Quien aprueba producción' : x.situacion === 'por-declarar' ? 'Jefe de turno, declara el HIS-EXT' : x.que === 'dia' ? 'Jefe de día' : 'Jefe de turno' }]),
  };
}

/** Turnos cerrados que faltan declarar, según Confiabilidad o la bandeja de pendientes. null: ninguna de las dos se leyó y entonces no se separan. */
export function porDeclararDe(d: Pick<DatosPanel, 'inventario' | 'pendientes'>): Set<string> | null {
  const c = d.inventario?.confiabilidad?.controles.find((x) => x.clave === 'turno_por_declarar');
  if (c) return new Set(c.detalle.flatMap((x) => x.enlace?.split('/').pop() ?? []));
  return d.pendientes ? new Set(d.pendientes.lista.filter((x) => x.clave.startsWith('his-ext-')).map((x) => x.clave.slice(8))) : null;
}
