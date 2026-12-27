/**
 * Panel gerencial · reglas de cálculo de Inventarios y Calidad (01.03-A, R01 a R26). Funciones puras, sin base de datos: cada una dice qué regla del documento aprobado cumple.
 * Trabajan en kilos con sus decimales; se redondea solo al mostrar. Lo que no se sabe es null, nunca cero.
 */
import { DIAS_CONTEO } from '../existenciasSilos.ts';
import type { CierrePendiente } from './cierres.ts';

const DIA = 86_400_000, HORA = 3_600_000;
const sumar = (xs: number[]) => xs.reduce((s, x) => s + x, 0);

// ───────── R03 · Evidencia física vigente ─────────
/** Días que vale un conteo: la misma regla que ya usa Confiabilidad. */
export const VIGENCIA_DIAS = DIAS_CONTEO;
export type EstadoEvidencia = 'medido' | 'parcial' | 'reconciliado' | 'antiguo' | 'por-aprobar' | 'a-la-vista' | 'declarado' | 'en-revision' | 'nunca' | 'sin-dato';
export const EVIDENCIA: Record<EstadoEvidencia, string> = {
  medido: 'Medido', parcial: 'Medido en parte', reconciliado: 'Reconciliado desde medición', antiguo: 'Medición vencida', 'por-aprobar': 'Conteo sin aprobar', 'a-la-vista': 'Estimado a la vista', declarado: 'Solo se declaró vacío', 'en-revision': 'Conteo en revisión', nunca: 'Nunca se contó', 'sin-dato': 'Sin dato',
};
export interface Control { en: string; kg: number; /** conteo, cierre (declarado vacío), conteo por aprobar o a la vista. */ tipo: string; /** Lo que decían los libros en ese momento. */ libros: number | null; metodo?: string | null; responsable?: string | null }
export interface MovInv { /** Silo o depósito. */ lugar: string; en: string; kg: number }
export interface Evidencia { estado: EstadoEvidencia; control: Control | null; /** Movimientos después del control. null: no se pudieron leer. */ posteriores: number | null; ultimo: string | null; /** Lo medido más lo que entró y salió después. No es una medición. */ reconciliado: number | null; valida: boolean; /** Qué le falta para valer. */ motivo: string | null }
/** Una declaración de vacío no es una medición, y lo que se movió después de contar deja la medición como historia. */
export function evidencia(c: Control | null, movs: MovInv[] | null, ahora: string): Evidencia {
  if (!c) return { estado: 'nunca', control: null, posteriores: null, ultimo: null, reconciliado: null, valida: false, motivo: null };
  const t = Date.parse(c.en), hoy = Date.parse(ahora), despues = Number.isFinite(t) ? movs?.filter((m) => !(Date.parse(m.en) < t)) ?? null : null, posteriores = despues && despues.length, ultimo = despues?.map((m) => m.en).sort().at(-1) ?? null, r = (estado: EstadoEvidencia, motivo: string | null = null, reconciliado: number | null = null): Evidencia => ({ estado, control: c, posteriores, ultimo, reconciliado, valida: estado === 'medido', motivo });
  if (c.tipo === 'cierre') return r('declarado', 'Declararlo vacío no es medirlo');
  if (c.tipo === 'conteo por aprobar') return r('por-aprobar', 'Falta aprobarlo');
  if (c.tipo !== 'conteo') return r('a-la-vista', 'Fue una estimación');
  // Sin fecha, cantidad, método o responsable no se puede sostener como medición, aunque el registro diga «conteo».
  if (!Number.isFinite(t) || !Number.isFinite(hoy)) return r('en-revision', 'La fecha no es válida');
  if (t > hoy) return r('en-revision', 'La fecha es posterior a esta consulta');
  if (!Number.isFinite(c.kg) || c.kg < 0) return r('en-revision', 'La cantidad no es válida');
  if (!c.responsable) return r('en-revision', 'No dice quién lo hizo');
  if (!c.metodo) return r('en-revision', 'No dice cómo se midió');
  if (hoy - t > VIGENCIA_DIAS * DIA) return r('antiguo', `Pasaron más de ${VIGENCIA_DIAS} días`);
  if (!despues) return r('sin-dato', 'No se pudieron leer los movimientos');
  if (despues.some((m) => !Number.isFinite(Date.parse(m.en)) || Date.parse(m.en) === t)) return r('en-revision', 'No se sabe si un movimiento fue antes o después');
  return despues.length ? r('reconciliado', 'Hubo movimientos después', c.kg + sumar(despues.map((m) => m.kg))) : r('medido');
}

// ───────── R04 · Cobertura ─────────
export interface Posicion { kg: number; /** Kilos de esa posición con una medición vigente. */ cubierto: number; verificada: boolean }
export interface Cobertura { /** Ubicaciones con saldo. */ universo: number; verificadas: number; pendientes: number; /** Sin saldo en libros: se comprueban aparte. */ vacias: number; kg: number; cubierto: number; /** null: no hay sobre qué calcular. */ pctUbicaciones: number | null; pctKg: number | null }
export function cobertura(ps: Posicion[]): Cobertura {
  const u = ps.filter((p) => p.kg > 0), verificadas = u.filter((p) => p.verificada).length, kg = sumar(u.map((p) => p.kg)), cubierto = sumar(u.map((p) => Math.min(p.kg, p.cubierto)));
  return { universo: u.length, verificadas, pendientes: u.length - verificadas, vacias: ps.length - u.length, kg, cubierto, pctUbicaciones: u.length ? (verificadas / u.length) * 100 : null, pctKg: kg > 0 ? (cubierto / kg) * 100 : null };
}

// ───────── R05 · Diferencia ─────────
/** Físico menos contable, con el mismo corte y alcance. Sin libros no hay porcentaje. null: sin medición no hay diferencia. */
export const diferenciaDe = (fisico: number | null, contable: number): { kg: number; pct: number | null } | null => (fisico === null ? null : { kg: fisico - contable, pct: contable === 0 ? null : ((fisico - contable) / Math.abs(contable)) * 100 });

// ───────── R08 y R09 · Lo que se puede prometer y lo que falta ─────────
/** `condicionado`: lo que se asignó a pedidos que no dicen la clase o la presentación. Si no sirve para ellos, queda libre. */
export function rangoLibre(x: { sacos: number; reservado: number; asignado: number; condicionado: number }): { min: number; max: number } {
  const resto = Math.max(0, x.sacos - x.reservado - x.asignado); return { min: Math.max(0, resto - x.condicionado), max: resto };
}
/** `sacos` incluye lo reservado. `incompatible`: sacos asignados que al final no sirven para el pedido. */
export function brechas(x: { demanda: number; sacos: number; granel: number; pendiente: number; incompatible?: number }): { conLiberado: number; condicionado: number } {
  const conLiberado = Math.max(0, x.demanda - (x.sacos - (x.incompatible ?? 0)) - x.granel); return { conLiberado, condicionado: Math.max(0, conLiberado - x.pendiente) };
}

// ───────── R11 a R15 · Silos y turno en curso ─────────
export const espacio = (saldo: number, capacidad: number | null): { libre: number; exceso: number; pct: number } | null => (!capacidad || capacidad <= 0 ? null : { libre: Math.max(0, capacidad - saldo), exceso: Math.max(0, saldo - capacidad), pct: (saldo / capacidad) * 100 });
/** Las tres magnitudes del mismo conjunto de silos: lo que sobra en uno no le hace lugar a otro (R26). Un silo sin capacidad cargada no entra. */
export function margen(xs: { saldo: number; capacidad: number | null }[]): { positivo: number; exceso: number; neto: number; silos: number } {
  const es = xs.flatMap((x) => espacio(x.saldo, x.capacidad) ?? []), positivo = sumar(es.map((e) => e.libre)), exceso = sumar(es.map((e) => e.exceso)); return { positivo, exceso, neto: positivo - exceso, silos: es.length };
}
/** Lugar que de verdad se puede usar: pide capacidad útil comprobada, nivel medido y vigente, y que el silo sirva para ese producto. */
export const espacioFisico = (x: { util: number | null; fisico: number | null; compatible: boolean }): number | null => (!x.compatible || x.util === null || x.fisico === null ? null : Math.max(0, x.util - x.fisico));
export interface Tramo { /** null: toda la línea. */ equipo: string | null; desde: string; /** null: sigue. */ hasta: string | null }
/** Minutos de marcha por máquina: sus tramos declarados o medidos menos sus paradas, sin contar dos veces lo que se pisa. La hora programada y la apertura no son marcha. */
export function minutosMarcha(tramos: Tramo[], paradas: Tramo[], corte: string): Map<string, number> {
  const fin = Date.parse(corte), rango = (x: Tramo): [number, number] => [Date.parse(x.desde), Math.min(fin, x.hasta === null ? fin : Date.parse(x.hasta))];
  const juntar = (xs: [number, number][]) => { const r: [number, number][] = []; for (const [a, b] of xs.filter(([a, b]) => b > a).sort((p, q) => p[0] - q[0])) { const u = r.at(-1); if (u && a <= u[1]) u[1] = Math.max(u[1], b); else r.push([a, b]); } return r; };
  return new Map([...new Set(tramos.map((x) => x.equipo ?? ''))].map((e) => {
    const marcha = juntar(tramos.filter((x) => (x.equipo ?? '') === e).map(rango)), quietos = juntar(paradas.filter((x) => x.equipo === null || !e || x.equipo === e).map(rango));
    const ms = sumar(marcha.map(([a, b]) => b - a)) - sumar(marcha.flatMap(([a, b]) => quietos.map(([c, d]) => Math.max(0, Math.min(b, d) - Math.max(a, c)))));
    return [e, ms / 60_000] as const;
  }));
}
/** Lo que esas horas permiten, menos lo que ese mismo turno ya anotó. `sobra`: anotó más de lo que dan sus horas. */
export function pendienteDe(equipos: { horas: number; nominal: number }[], factor: number, anotado: number): { estimado: number; pendiente: number; sobra: number } {
  const estimado = sumar(equipos.map((e) => e.horas * e.nominal)) * factor; return { estimado, pendiente: Math.max(0, estimado - anotado), sobra: Math.max(0, anotado - estimado) };
}
export function proyectado(x: { contable: number; capacidad: number; entradas: number; salidas: number }): { saldo: number; margen: number } { const saldo = x.contable + x.entradas - x.salidas; return { saldo, margen: x.capacidad - saldo }; }
export type Autonomia = { tipo: 'minutos'; minutos: number } | { tipo: 'sin-margen' | 'sin-base' | 'sin-llenado' };
export function autonomia(margen: number, entra: number | null, sale: number | null): Autonomia {
  if (margen <= 0) return { tipo: 'sin-margen' };
  if (entra === null || sale === null || !(entra >= 0) || !(sale >= 0)) return { tipo: 'sin-base' };
  return entra <= sale ? { tipo: 'sin-llenado' } : { tipo: 'minutos', minutos: Math.floor((margen * 60) / (entra - sale) + 1e-9) };
}
export const textoAutonomia = (a: Autonomia): string => (a.tipo === 'minutos' ? `${Math.floor(a.minutos / 60)} h ${a.minutos % 60} min` : a.tipo === 'sin-margen' ? 'Sin margen' : a.tipo === 'sin-base' ? 'Sin base' : 'Sin llenado neto bajo este supuesto');

// ───────── R16 · Calidad por porción ─────────
export type Porcion = 'multiple' | 'rechazado' | 'vencido' | 'retenido' | 'reproceso' | 'sin-analisis' | 'en-analisis' | 'liberado';
export const PORCION: Record<Porcion, string> = { multiple: 'Múltiples restricciones', rechazado: 'Rechazado', vencido: 'Vencido', retenido: 'Retenido', reproceso: 'En reproceso', 'sin-analisis': 'Sin análisis', 'en-analisis': 'En análisis', liberado: 'Liberado' };
/** El orden en que se muestran. Mientras Calidad no autorice una prioridad, un kilo con dos causas va una sola vez en «Múltiples restricciones» y conserva todas (R23). No cambia el estado del lote. */
export const PRECEDENCIA: Porcion[] = ['multiple', 'rechazado', 'vencido', 'retenido', 'reproceso', 'sin-analisis', 'en-analisis', 'liberado'];
export interface Parte { estado: Porcion; kg: number; /** Todas las causas cuando hay más de una. */ motivos: Porcion[] }
export function porciones(l: { estado: string; kg: number; vence: string | null }, x: { hoy: string; /** null: no se leyeron los análisis. */ conAnalisis: boolean | null; /** Retención de una parte del lote. */ retenido: number }): Parte[] {
  const vencido = !!l.vence && l.vence < x.hoy, propio: Porcion = l.estado === 'rechazado' ? 'rechazado' : l.estado === 'retenido' ? 'retenido' : l.estado === 'en_reproceso' ? 'reproceso' : l.estado === 'liberado' ? 'liberado' : x.conAnalisis === false ? 'sin-analisis' : 'en-analisis';
  const de = (kg: number, ms: Porcion[]): Parte => { const m = PRECEDENCIA.filter((p) => ms.includes(p) && (p !== 'liberado' || ms.length === 1)); return m.length > 1 ? { estado: 'multiple', kg, motivos: m } : { estado: m[0]!, kg, motivos: [] }; };
  const base = vencido ? [propio, 'vencido' as const] : [propio], parte = propio === 'liberado' || propio === 'sin-analisis' || propio === 'en-analisis' ? Math.min(l.kg, Math.max(0, x.retenido)) : 0;
  return [...(parte > 0 ? [de(parte, [...base, 'retenido'])] : []), ...(l.kg - parte > 0 ? [de(l.kg - parte, base)] : [])];
}

// ───────── R17 · Entradas después de liberar ─────────
export interface Entrada { lote_id: string; en: string; kg: number; /** Reversión vinculada por el mismo registro. */ anulada: { en: string; kg: number } | null }
/** Lo que de verdad entró: una entrada anulada no es una exposición de hoy. */
export const vigente = (e: Entrada): number => Math.max(0, e.kg - (e.anulada?.kg ?? 0));

// ───────── R19 · Pendientes de aprobar ─────────
export interface Pendientes { abiertos: number; /** Turnos cerrados sin aprobar. */ turnos: number; /** De esos, los que se aprueban con su cierre del día. */ conCierre: number; cierres: number; /** Documentos que hay que aprobar: un cierre del día aprueba todos sus turnos. */ acciones: number; vencidos: number; sinCierre: number }
export function pendientesDe(xs: CierrePendiente[]): Pendientes {
  const por = xs.filter((x) => x.situacion === 'por-aprobar'), turnos = por.filter((x) => x.que === 'turno'), cierres = por.filter((x) => x.que === 'dia'), del = new Set(cierres.map((x) => `${x.linea_id}|${x.fecha}`)), conCierre = turnos.filter((x) => del.has(`${x.linea_id}|${x.fecha}`)).length;
  return { abiertos: xs.filter((x) => x.que === 'turno' && x.situacion !== 'por-aprobar').length, turnos: turnos.length, conCierre, cierres: cierres.length, acciones: turnos.length - conCierre + cierres.length, vencidos: xs.filter((x) => x.situacion === 'vencido').length, sinCierre: xs.filter((x) => x.que === 'dia' && x.situacion !== 'por-aprobar').length };
}

// ───────── R20 · El corte ─────────
/** Un movimiento cuenta por cuándo ocurrió. Si ocurrió hasta el corte y llegó después, es una excepción que se concilia aparte: puede estar ya en lo contado. */
export const enCorte = (ocurrio: string, llego: string, corte: string): 'dentro' | 'despues' | 'excepcion' => (Date.parse(ocurrio) > Date.parse(corte) ? 'despues' : Date.parse(llego) > Date.parse(corte) ? 'excepcion' : 'dentro');
/** Segundos entre la primera y la última lectura: dos saldos leídos en momentos distintos pueden no coincidir. */
export const desfase = (horas: (string | null | undefined)[]): number => { const t = horas.filter((x): x is string => !!x).map((x) => Date.parse(x)).filter(Number.isFinite); return t.length ? Math.round((Math.max(...t) - Math.min(...t)) / 1000) : 0; };

// ───────── R10 · Horizontes ─────────
export const hasta = (hoy: string, dias: number) => new Date(Date.parse(hoy) + dias * DIA).toISOString().slice(0, 10);

// ───────── R22 · Bultos y cuadre ─────────
/** Kilos que dan las unidades por su peso nominal, frente a los que llevan los libros. null: a granel o sin unidades anotadas. */
export const contraNominal = (kg: number, unidades: number | null, nominal: number | null): { nominal: number; diferencia: number } | null => (unidades === null || !nominal ? null : { nominal: unidades * nominal, diferencia: limpio(kg - unidades * nominal) });
/** Los decimales de la base son exactos; los de la máquina no. Se quita solo ese ruido, por debajo del miligramo. */
export const limpio = (x: number): number => Math.round(x * 1e6) / 1e6 || 0;
/** El saldo por los dos caminos: el que guarda el lote y la suma de sus movimientos. */
export const cuadre = (saldo: number, movs: { kg: number }[] | null): number | null => movs && limpio(saldo - sumar(movs.map((m) => m.kg)));

// ───────── R24 · Consumo, autonomía y reposición ─────────
/** Días completos que mira el promedio. Es una propuesta: Gerencia puede cambiarla. */
export const VENTANA_CONSUMO = 30;
const dia = (f: string, n: number) => new Date(Date.parse(f) + n * DIA).toISOString().slice(0, 10), entre = (a: string, b: string) => Math.round((Date.parse(b) - Date.parse(a)) / DIA) + 1;
export interface SalidaInsumo { producto_id: string; fecha: string; /** Neto: una anulación resta. */ kg: number; estimado?: boolean }
export interface Ritmo { desde: string; hasta: string; /** Días pedidos. */ ventana: number; /** Días que el ERP alcanza a cubrir. */ dias: number; /** De esos, días sin ningún consumo anotado en toda la planta. */ sinRegistro: number; kg: number; medido: number; estimado: number; diario: number }
/** Consumo neto entre días completos: hoy no entra porque no terminó. Si el registro empezó después, divide por los días que hay y lo dice. null: el ERP no tiene consumos en ese tiempo. */
export function ritmoInsumo(cs: SalidaInsumo[], producto_id: string, hoy: string, ventana = VENTANA_CONSUMO): Ritmo | null {
  const hasta = dia(hoy, -1), pedido = dia(hoy, -ventana), dentro = cs.filter((c) => c.fecha >= pedido && c.fecha <= hasta); if (!dentro.length) return null;
  // Con consumos anteriores a la ventana, el registro ya existía y la ventana está completa.
  const desde = cs.some((c) => c.fecha < pedido) ? pedido : dentro.map((c) => c.fecha).sort()[0]!, dias = entre(desde, hasta), suyos = dentro.filter((c) => c.producto_id === producto_id), de = (e: boolean) => limpio(sumar(suyos.filter((c) => !!c.estimado === e).map((c) => c.kg))), medido = de(false), estimado = de(true), kg = limpio(medido + estimado);
  return { desde, hasta, ventana, dias, sinRegistro: dias - new Set(dentro.map((c) => c.fecha)).size, kg, medido, estimado, diario: Math.max(0, kg) / dias };
}
export type Alcance = { tipo: 'dias'; dias: number; fecha: string } | { tipo: 'sin-consumo' | 'sin-base' };
/** Días de cobertura con una tasa pareja. Sin tasa no se inventa una fecha. */
export function alcance(utilizable: number, diario: number | null, hoy: string): Alcance {
  if (diario === null || !Number.isFinite(diario) || diario < 0 || !Number.isFinite(utilizable)) return { tipo: 'sin-base' };
  if (diario === 0) return { tipo: 'sin-consumo' };
  const dias = Math.max(0, utilizable) / diario; return { tipo: 'dias', dias, fecha: dia(hoy, Math.min(36_500, Math.floor(dias))) };
}
export interface Previsto { fecha: string; kg: number }
/** Lo que pide el plan aprobado de un insumo: producción ÷ rendimiento × su parte en la fórmula. El rendimiento entra una sola vez. */
export const necesidad = (plan: Previsto[], pct: number, rendimientoPct: number): Previsto[] => plan.map((p) => ({ fecha: p.fecha, kg: (p.kg / (rendimientoPct / 100)) * (pct / 100) }));
export interface Agotamiento { necesidad: number; /** Primer día en que no alcanza. null: no dentro del plan. */ agota: string | null; /** Primer día por debajo del stock de seguridad. */ quiebre: string | null; faltante: number; saldo: number; hasta: string | null }
/** Con un plan que cambia por día se descuenta fecha por fecha, y un ingreso cuenta desde el día en que llega. */
export function agotamiento(utilizable: number, plan: Previsto[], ingresos: Previsto[] = [], seguridad: number | null = null): Agotamiento {
  let saldo = utilizable, agota: string | null = null, quiebre: string | null = null, faltante = 0;
  const fechas = [...new Set([...plan, ...ingresos].map((x) => x.fecha))].sort(), de = (xs: Previsto[], f: string) => sumar(xs.filter((x) => x.fecha === f).map((x) => x.kg));
  for (const f of fechas) { saldo += de(ingresos, f) - de(plan, f); if (saldo < 0) agota ??= f; if (seguridad !== null && saldo < seguridad) quiebre ??= f; faltante = Math.max(faltante, -saldo); }
  return { necesidad: sumar(plan.map((p) => p.kg)), agota, quiebre, faltante, saldo, hasta: plan.map((p) => p.fecha).sort().at(-1) ?? null };
}
export const reponer = (x: { necesidad: number; seguridad: number; utilizable: number; ingresos: number }): number | null => (Object.values(x).every((v) => Number.isFinite(v) && v >= 0) ? Math.max(0, x.necesidad + x.seguridad - x.utilizable - x.ingresos) : null);

// ───────── R25 · Valor ─────────
export interface Valuado { /** Un subtotal por moneda: no se convierten ni se suman. */ importes: { moneda: string; importe: number; kg: number }[]; valorada: number; pendiente: number; /** null: no hay kilos que valorar. */ cobertura: number | null }
/** Solo costos aprobados. Un costo cero o ausente deja los kilos pendientes: no valen cero ni se les extiende el costo de otros. */
export function valuar(xs: { kg: number; costo: { precio_t: number; moneda: string } | null }[]): Valuado {
  const m = new Map<string, { importe: number; kg: number }>(), pos = xs.filter((x) => x.kg > 0), total = sumar(pos.map((x) => x.kg));
  for (const x of pos) if (x.costo && x.costo.precio_t > 0) { const y = m.get(x.costo.moneda) ?? { importe: 0, kg: 0 }; m.set(x.costo.moneda, { importe: y.importe + x.kg * (x.costo.precio_t / 1000), kg: y.kg + x.kg }); }
  const importes = [...m].map(([moneda, y]) => ({ moneda, ...y })).sort((a, b) => a.moneda.localeCompare(b.moneda)), valorada = sumar(importes.map((i) => i.kg));
  return { importes, valorada, pendiente: limpio(total - valorada), cobertura: total > 0 ? (valorada / total) * 100 : null };
}
