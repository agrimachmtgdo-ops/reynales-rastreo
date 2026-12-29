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
export interface Pendientes { abiertos: number; /** Turnos cerrados que ya declararon todo y esperan aprobación. */ turnos: number; /** Cerrados que faltan declarar: todavía no se pueden aprobar. */ porDeclarar: number; /** De esos, los que se aprueban con su cierre del día. */ conCierre: number; cierres: number; /** Documentos que hay que aprobar: un cierre del día aprueba todos sus turnos. */ acciones: number; vencidos: number; sinCierre: number }
export function pendientesDe(xs: CierrePendiente[]): Pendientes {
  const por = xs.filter((x) => x.situacion === 'por-aprobar'), turnos = por.filter((x) => x.que === 'turno'), cierres = por.filter((x) => x.que === 'dia'), del = new Set(cierres.map((x) => `${x.linea_id}|${x.fecha}`)), conCierre = turnos.filter((x) => del.has(`${x.linea_id}|${x.fecha}`)).length;
  return { abiertos: xs.filter((x) => x.que === 'turno' && (x.situacion === 'vencido' || x.situacion === 'en-plazo')).length, turnos: turnos.length, porDeclarar: xs.filter((x) => x.situacion === 'por-declarar').length, conCierre, cierres: cierres.length, acciones: turnos.length - conCierre + cierres.length, vencidos: xs.filter((x) => x.situacion === 'vencido').length, sinCierre: xs.filter((x) => x.que === 'dia' && x.situacion !== 'por-aprobar').length };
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
export interface SalidaInsumo { producto_id: string; fecha: string; /** Neto: una anulación resta. */ kg: number; estimado?: boolean; linea_id?: string | null }
/** Un día que la planta declaró parado. */
export interface Parada { fecha: string; /** null: toda la planta. */ linea_id: string | null }
export interface Ritmo { desde: string; hasta: string; /** Días pedidos. */ ventana: number; /** Días que el ERP alcanza a cubrir. */ dias: number; /** De esos, días sin ningún consumo anotado en toda la planta. */ sinRegistro: number; kg: number; medido: number; estimado: number; /** Kilos por día calendario: los días sin registro cuentan sin consumo, así que es el mínimo. */ diario: number;
  /** Días en que se usó este material. */ efectivos: number; /** Días que su línea declaró parados. */ paradas: number; /** Días en que se sabe cuánto se usó: con uso, sin uso comprobado o parados. */ validos: number; /** Su línea no anotó nada ni declaró una parada: no se sabe si hubo consumo. */ inciertos: number; /** Kilos por día válido: lo que se gastaría si los días sin registro fueron como los demás. */ prudente: number }
/** Consumo neto entre días completos: hoy no entra porque no terminó. Si el registro empezó después, divide por los días que hay y lo dice. null: el ERP no tiene consumos en ese tiempo. */
export function ritmoInsumo(cs: SalidaInsumo[], producto_id: string, hoy: string, ventana = VENTANA_CONSUMO, paradas: Parada[] = []): Ritmo | null {
  const hasta = dia(hoy, -1), pedido = dia(hoy, -ventana), dentro = cs.filter((c) => c.fecha >= pedido && c.fecha <= hasta); if (!dentro.length) return null;
  // Con consumos anteriores a la ventana, el registro ya existía y la ventana está completa.
  const desde = cs.some((c) => c.fecha < pedido) ? pedido : dentro.map((c) => c.fecha).sort()[0]!, dias = entre(desde, hasta), suyos = dentro.filter((c) => c.producto_id === producto_id), de = (e: boolean) => limpio(sumar(suyos.filter((c) => !!c.estimado === e).map((c) => c.kg))), medido = de(false), estimado = de(true), kg = limpio(medido + estimado);
  // Un día sin nada anotado solo es cero si su línea trabajó con otros materiales o si se declaró parada. Si no, no se sabe.
  const porLinea = new Map<string, number>(), propio = new Map<string, number>(), lineas = new Set<string>(), T = 0.0005;
  for (const c of dentro) { const l = c.linea_id ?? '', k = `${c.fecha}|${l}`; porLinea.set(k, (porLinea.get(k) ?? 0) + c.kg); if (c.producto_id === producto_id) { propio.set(c.fecha, (propio.get(c.fecha) ?? 0) + c.kg); lineas.add(l); } }
  const activas = lineas.size ? [...lineas] : [...new Set(dentro.map((c) => c.linea_id ?? ''))], paro = (f: string, l: string) => paradas.some((p) => p.fecha === f && (p.linea_id === null || p.linea_id === l)), conDato = new Set(dentro.map((c) => c.fecha));
  let efectivos = 0, paradosSuyos = 0, inciertos = 0, sinNada = 0;
  for (let i = 0; i < dias; i += 1) { const f = dia(desde, i); if (!conDato.has(f) && !paro(f, '')) sinNada += 1; if ((propio.get(f) ?? 0) > T) efectivos += 1; else if (activas.every((l) => paro(f, l))) paradosSuyos += 1; else if (!activas.every((l) => paro(f, l) || (porLinea.get(`${f}|${l}`) ?? 0) > T)) inciertos += 1; }
  const validos = dias - inciertos, neto = Math.max(0, kg);
  return { desde, hasta, ventana, dias, sinRegistro: sinNada, kg, medido, estimado, diario: neto / dias, efectivos, paradas: paradosSuyos, validos, inciertos, prudente: validos > 0 ? neto / validos : neto / dias };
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
/** Las tres fechas no son la misma. Al final de un día se llega al stock de seguridad; al final de otro queda en cero; el primer faltante es el día en que lo previsto ya no se cubre entero. */
export interface Proyeccion { necesidad: number; /** Primer día que cierra en el stock de seguridad o por debajo. null: no se fijó o no ocurre en el horizonte. */ seguridad: string | null; /** Primer día que cierra en cero. */ agota: string | null; /** Primer día con faltante. */ faltante: string | null; /** El faltante acumulado más grande. */ falta: number; /** Lo que hay que sumar para que ningún día baje del stock de seguridad: mira también los días intermedios, no solo el último. */ comprar: number; saldo: number; hasta: string | null }
/** Consumo parejo desde mañana. Hoy no entra: el día ya empezó. */
export const parejo = (diario: number, hoy: string, dias: number): Previsto[] => Array.from({ length: Math.max(0, Math.min(3650, Math.ceil(dias))) }, (_, i) => ({ fecha: dia(hoy, i + 1), kg: diario }));
export interface DiaInsumo { fecha: string; entra: number; genera: number; sale: number; saldo: number }
interface Recorrido { utilizable: number; demanda: Previsto[]; ingresos?: Previsto[]; /** Lo que la propia planta genera. Entra al empezar el día, como una recepción, y se muestra aparte. */ genera?: Previsto[]; seguridad?: number | null; hoy: string }
/** Día por día: primero entra lo confirmado que llega ese día y después sale lo previsto. Un ingreso con fecha de hoy o anterior no cuenta: o ya está en libros o no llegó. */
export function recorrerInsumo(x: Recorrido): { p: Proyeccion; dias: DiaInsumo[] } {
  const hasta = x.demanda.map((p) => p.fecha).sort().at(-1) ?? null, vale = (ps: Previsto[] = []) => ps.filter((p) => p.fecha > x.hoy && hasta !== null && p.fecha <= hasta), minimo = x.seguridad ?? 0, porDia = new Map<string, { entra: number; genera: number; sale: number }>();
  const anotar = (ps: Previsto[], k: 'entra' | 'genera' | 'sale') => { for (const p of ps) { const y = porDia.get(p.fecha) ?? { entra: 0, genera: 0, sale: 0 }; y[k] += p.kg; porDia.set(p.fecha, y); } }; anotar(vale(x.ingresos), 'entra'); anotar(vale(x.genera), 'genera'); anotar(x.demanda, 'sale');
  let saldo = x.utilizable, seguridad: string | null = x.seguridad && saldo <= x.seguridad ? x.hoy : null, agota: string | null = saldo <= 0 ? x.hoy : null, faltante: string | null = null, falta = 0, comprar = 0; const dias: DiaInsumo[] = [];
  for (const f of [...porDia.keys()].sort()) { const y = porDia.get(f)!; saldo = limpio(saldo + y.entra + y.genera - y.sale); dias.push({ fecha: f, ...y, saldo }); if (!y.sale) continue; if (x.seguridad && saldo <= x.seguridad) seguridad ??= f; if (saldo <= 0) agota ??= f; if (saldo < 0) { faltante ??= f; falta = Math.max(falta, -saldo); } comprar = Math.max(comprar, minimo - saldo); }
  return { p: { necesidad: limpio(sumar(x.demanda.map((p) => p.kg))), seguridad, agota, faltante, falta, comprar: limpio(comprar), saldo, hasta }, dias };
}
export const proyectarInsumo = (x: Recorrido): Proyeccion => recorrerInsumo(x).p;
/** Las fechas con un consumo parejo, mirando tan lejos como alcance lo que hay y lo que entra. */
export const fechasParejas = (utilizable: number, diario: number, hoy: string, ingresos: Previsto[] = [], seguridad: number | null = null): Proyeccion => proyectarInsumo({ utilizable, demanda: parejo(diario, hoy, (Math.max(0, utilizable) + sumar(ingresos.map((i) => i.kg))) / diario + 2), ingresos, seguridad, hoy });
export interface Compra { /** Día en que el producto tiene que estar en planta y apto. */ necesaria: string | null; /** Último día para pedirlo. null: no hace falta o falta el plazo de entrega. */ limite: string | null; /** Cuándo estaría apto si se pide hoy. */ llegada: string | null; /** Días con faltante aunque se pida hoy. */ tarde: number }
/** La fecha límite sale de lo primero que se incumple, el stock de seguridad o la demanda, menos la entrega y el control al recibir. Sin plazo no se inventa. */
export function compraDe(p: Proyeccion, x: { hoy: string; plazo: number | null; control: number }): Compra {
  const necesaria = [p.seguridad, p.faltante].filter((f): f is string => !!f).sort()[0] ?? null, demora = x.plazo === null || !Number.isFinite(x.plazo) || x.plazo < 0 ? null : x.plazo + Math.max(0, x.control || 0);
  const llegada = demora === null ? null : dia(x.hoy, demora); return { necesaria, limite: necesaria && demora !== null ? dia(necesaria, -demora) : null, llegada, tarde: p.faltante && llegada && llegada > p.faltante ? entre(p.faltante, llegada) - 1 : 0 };
}

/** Lo que ya se prometió para otro uso. Primero la reserva de cada lote, solo hasta lo que ese lote tiene libre; después lo vendido sin reservar, solo hasta lo que queda. Lo restringido no se vuelve a restar. */
export function comprometidoPara(lotes: { libre: number; reserva: number }[], sinReservar: number): { reservado: number; asignado: number; total: number; /** Reservado sobre kilos restringidos o que no están. */ enRiesgo: number } {
  const libre = sumar(lotes.map((l) => Math.max(0, l.libre))), reservado = sumar(lotes.map((l) => Math.min(Math.max(0, l.libre), Math.max(0, l.reserva)))), asignado = Math.min(Math.max(0, libre - reservado), Math.max(0, sinReservar));
  return { reservado: limpio(reservado), asignado: limpio(asignado), total: limpio(reservado + asignado), enRiesgo: limpio(sumar(lotes.map((l) => Math.max(0, l.reserva))) - reservado) };
}

// ───────── 01.03-B · Reparto, seguridad y reposición ─────────
/** Un consumo que falta declarar y que salió de uno de dos saldos, o de los dos: es una sola cantidad y se descuenta una sola vez. `tope`: lo más que pudo salir de `a`, si se sabe. */
export function repartir(pendiente: number, a: number, b: number, tope = Infinity): { a: { min: number; max: number }; b: { min: number; max: number }; juntos: number; /** Lo pendiente que ninguno de los dos alcanza a cubrir. */ insuficiente: number; deA: { min: number; max: number } } {
  const p = Math.max(0, pendiente), x = Math.max(0, a), y = Math.max(0, b), max = Math.min(p, x, Math.max(0, tope)), min = Math.min(max, Math.max(0, p - y)), queda = (de: number, saldo: number) => limpio(Math.max(0, saldo - de));
  return { deA: { min: limpio(min), max: limpio(max) }, a: { min: queda(max, x), max: queda(min, x) }, b: { min: queda(p - min, y), max: queda(p - max, y) }, juntos: limpio(Math.max(0, x + y - p)), insuficiente: limpio(Math.max(0, p - max - y)) };
}
/** Con cuántos días de registro se puede proponer un stock de seguridad. Con menos no se inventa uno. */
export const MIN_HISTORIA = 30;
/** Lo que se gasta en los plazos malos por encima de uno normal: el percentil pedido de la demanda durante la entrega y el control, menos su media. null: historia insuficiente. */
export function proponerSeguridad(diario: number[], plazo: number, servicio: number): { kg: number; plazos: number } | null {
  if (!Number.isInteger(plazo) || plazo < 1 || !(servicio > 0 && servicio < 100) || diario.length < Math.max(MIN_HISTORIA, plazo * 3) || !diario.every((x) => Number.isFinite(x))) return null;
  const vs = Array.from({ length: diario.length - plazo + 1 }, (_, i) => sumar(diario.slice(i, i + plazo))).sort((p, q) => p - q), alto = vs[Math.min(vs.length - 1, Math.ceil((servicio / 100) * vs.length) - 1)]!;
  return { kg: limpio(Math.max(0, alto - sumar(vs) / vs.length)), plazos: vs.length };
}
/** Desde qué saldo conviene pedir. Es una orientación: vale lo que valgan el plazo y el stock de seguridad. */
export const puntoReposicion = (diario: number, plazo: number, seguridad: number): number => limpio(Math.max(0, diario) * Math.max(0, plazo) + Math.max(0, seguridad));
/** Desvío del consumo contra su estándar. null: sin un estándar aprobado no hay con qué comparar. */
export const desvio = (real: number | null, estandar: number | null): number | null => (real === null || estandar === null || !(estandar > 0) ? null : (100 * (real - estandar)) / estandar);

// ───────── R25 · Valor ─────────
/** El costo de la compra de ese mismo lote, o el último costo aprobado de su producto usado como referencia: no son la misma prueba. */
export type TipoCosto = 'lote' | 'referencia';
export interface Costo { precio_t: number; moneda: string; tipo: TipoCosto }
export interface Valuado { /** Un subtotal por moneda y por tipo de costo: ni se convierten ni se suman. */ importes: { tipo: TipoCosto; moneda: string; importe: number; kg: number }[]; /** Kilos con el costo de su propio lote. */ conLote: number; /** Kilos con un costo de referencia. */ conReferencia: number; pendiente: number; /** % de kilos con costo de su lote. null: no hay kilos que valorar. */ pctLote: number | null; pctReferencia: number | null }
/** Solo costos aprobados. Un costo cero o ausente deja los kilos pendientes: no valen cero ni se les extiende el costo de otros. */
export function valuar(xs: { kg: number; costo: Costo | null }[]): Valuado {
  const m = new Map<string, Valuado['importes'][number]>(), pos = xs.filter((x) => x.kg > 0), total = sumar(pos.map((x) => x.kg));
  for (const x of pos) if (x.costo && x.costo.precio_t > 0) { const c = x.costo, k = `${c.tipo} ${c.moneda}`, y = m.get(k) ?? { tipo: c.tipo, moneda: c.moneda, importe: 0, kg: 0 }; m.set(k, { ...y, importe: y.importe + x.kg * (c.precio_t / 1000), kg: y.kg + x.kg }); }
  const importes = [...m.values()].sort((a, b) => a.tipo.localeCompare(b.tipo) || a.moneda.localeCompare(b.moneda)), de = (t: TipoCosto) => limpio(sumar(importes.filter((i) => i.tipo === t).map((i) => i.kg))), conLote = de('lote'), conReferencia = de('referencia'), pct = (x: number) => (total > 0 ? (x / total) * 100 : null);
  return { importes, conLote, conReferencia, pendiente: limpio(total - conLote - conReferencia), pctLote: pct(conLote), pctReferencia: pct(conReferencia) };
}
