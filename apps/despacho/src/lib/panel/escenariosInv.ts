/**
 * Panel gerencial · Materiales y abastecimiento (01.03-B): qué pasa con un material si se gasta de una u otra forma. Son cuentas de lectura: lo que se escribe en la pantalla es un
 * supuesto y no se guarda. Usa las mismas fórmulas del Resumen (reglasInv.ts). Corre igual en el servidor, en la pantalla y en las pruebas.
 */
import { MIN_HISTORIA, compraDe, limpio, parejo, proponerSeguridad, puntoReposicion, recorrerInsumo, type Compra, type DiaInsumo, type Previsto, type Proyeccion } from './reglasInv.ts';

export type Escenario = 'historico' | 'aprobado' | 'vigente' | 'maximo' | 'manual';
export const ESCENARIOS: { id: Escenario; texto: string; hipotesis: boolean }[] = [
  { id: 'historico', texto: 'Consumo registrado', hipotesis: false }, { id: 'aprobado', texto: 'Plan con fórmula aprobada', hipotesis: false }, { id: 'vigente', texto: 'Plan vigente con el consumo registrado', hipotesis: true }, { id: 'maximo', texto: 'Capacidad máxima', hipotesis: true }, { id: 'manual', texto: 'Consumo que yo escriba', hipotesis: true },
];
export const HORIZONTES = [14, 30, 60, 90] as const;
/** Lo que el ERP sabe de un material para proyectarlo. */
export interface BaseEsc {
  hoy: string; /** Lo mismo que «utilizable» en el Resumen: lo que habría si Calidad libera lo pendiente. */ utilizable: number; /** De eso, lo que tiene uso autorizado y dictamen. Sin dato: no hay diferencia o no se pudo comprobar. */ confirmado?: number | null; /** Media calendario de 30 días. null: sin registro. */ diario: number | null; dias: number; /** Kilos por día si los días sin registro fueron como los demás. null: no hay ninguno. */ prudente?: number | null; inciertos?: number;
  /** Lo que pide el plan con las fórmulas aprobadas. */ aprobado: Previsto[]; sinPlan: string | null; /** Lo que produce el plan vigente en las líneas que lo usan. */ plan: { linea: string; fecha: string; kg: number }[];
  /** Kilos por tonelada producida, según lo registrado, y la capacidad de catálogo de cada línea. */ lineas: { linea: string; kgt: number | null; nominal: number | null; factor: number | null }[];
  programados: Previsto[]; seguridad: number | null; /** Kilos por día que la planta generó, solo de referencia. */ genera: number; /** Consumo de cada día con registro, en orden. */ serie: number[]; /** Consumo sin declarar que pudo salir de aquí. */ pendiente: { min: number; max: number } | null;
}
/** Con qué saldo se empieza: solo lo confirmado para producir, o también lo que Calidad tiene que decidir. */
export type Saldo = 'confirmado' | 'potencial';
export interface Supuestos { saldo: Saldo; escenario: Escenario; horizonte: number; manual: number | null; /** Ajuste por época, en %. */ epoca: number; horas: number; /** null: el aprobado, si hay. */ seguridad: number | null; /** Días de entrega. null: no se sabe. */ entrega: number | null; /** Días para recibir y liberar. */ control: number; ingreso: number; ingresoFecha: string; /** Los arribos programados no dicen si están confirmados. */ programados: boolean; genera: number; /** De dónde salió lo que falta declarar. */ reparto: 'min' | 'max'; servicio: number; precio: number | null; moneda: 'USD' | 'BOB'; /** Kilos que Calidad liberaría, para ver qué faltaría comprar. null: la mitad del mínimo. No cambia los escenarios. */ libera: number | null }
export const SUPUESTOS: Supuestos = { saldo: 'confirmado', escenario: 'historico', horizonte: 14, manual: null, epoca: 0, horas: 24, seguridad: null, entrega: null, control: 0, ingreso: 0, ingresoFecha: '', programados: false, genera: 0, reparto: 'max', servicio: 95, precio: null, moneda: 'USD', libera: null };
export interface Resultado {
  id: Escenario; /** Por qué no se puede calcular. */ causa: string | null; como: string; hipotesis: boolean; diario: number; inicial: number; hasta: string | null; /** El plan termina antes que el horizonte: no se extiende. */ corto: boolean;
  sin: { p: Proyeccion; dias: DiaInsumo[]; compra: Compra } | null; con: { p: Proyeccion; dias: DiaInsumo[]; compra: Compra } | null; /** Kilos que entran en el horizonte según lo elegido. */ entra: number; seguridad: number | null; aprobada: boolean; punto: number | null; propuesta: { kg: number; plazos: number } | null; faltanDias: number; fondos: number | null;
}
const mas = (f: string, n: number) => new Date(Date.parse(f) + n * 86_400_000).toISOString().slice(0, 10);

/** Lo que se gasta cada día desde mañana. Los días sin plan quedan en cero: son parte del plan. */
export function demandaDe(b: BaseEsc, s: Supuestos): { dias: Previsto[]; causa: string | null; como: string; corto: boolean } {
  const no = (causa: string) => ({ dias: [], causa, como: '', corto: false }), h = Math.max(1, Math.min(365, Math.floor(s.horizonte))), fin = mas(b.hoy, h), k = 1 + (Number.isFinite(s.epoca) ? Math.max(-100, s.epoca) : 0) / 100, igual = (kg: number) => parejo(kg * k, b.hoy, h);
  const usan = b.lineas.filter((l) => l.kgt !== null && l.kgt > 0), delPlan = (ps: Previsto[]) => { const ultimo = ps.map((p) => p.fecha).sort().at(-1)!, tope = ultimo < fin ? ultimo : fin, m = new Map<string, number>(); for (const p of ps) m.set(p.fecha, (m.get(p.fecha) ?? 0) + p.kg * k); return { dias: parejo(0, b.hoy, h).filter((d) => d.fecha <= tope).map((d) => ({ fecha: d.fecha, kg: m.get(d.fecha) ?? 0 })), corto: ultimo < fin }; };
  switch (s.escenario) {
    case 'historico': return b.diario === null ? no('No hay consumos registrados en los últimos 30 días') : b.diario <= 0 ? no(`Sin consumo registrado en los últimos 30 días${b.inciertos ? `; ${b.inciertos === 1 ? 'un día pendiente' : `${b.inciertos} días pendientes`} de comprobación` : ''}`) : { dias: igual(b.diario), causa: null, como: `Media de ${b.dias} días calendario, la misma del Resumen${b.inciertos ? `. ${b.inciertos === 1 ? 'Un día no tiene registro y está pendiente' : `${b.inciertos} días no tienen registro y están pendientes`} de comprobación: es el mínimo` : ''}`, corto: false };
    case 'aprobado': return !b.aprobado.length ? no(b.sinPlan ?? 'Sin plan') : { ...delPlan(b.aprobado), causa: null, como: 'Producción del plan ÷ rendimiento × su parte en la fórmula aprobada' };
    case 'vigente': { const kgt = new Map(usan.map((l) => [l.linea, l.kgt!])), ps = b.plan.filter((p) => kgt.has(p.linea)).map((p) => ({ fecha: p.fecha, kg: (p.kg / 1000) * kgt.get(p.linea)! })); return !b.plan.length ? no('No hay un plan vigente desde mañana para sus líneas') : !ps.length ? no('Falta el consumo registrado por tonelada de su línea') : { ...delPlan(ps), causa: null, como: 'Producción del plan × los kilos por tonelada que se registraron. No es la fórmula aprobada' }; }
    case 'maximo': { const con = usan.filter((l) => l.nominal); if (!con.length) return no(usan.length ? 'Su línea no tiene capacidad cargada' : 'Falta el consumo registrado por tonelada de su línea'); const hs = Math.max(0, Math.min(24, s.horas)); return { dias: igual(con.reduce((t, l) => t + (l.nominal! * (l.factor ?? 1) * hs * l.kgt!) / 1000, 0)), causa: null, como: `${con.map((l) => `${l.linea}: ${Math.round(l.nominal! * (l.factor ?? 1)).toLocaleString('es-BO')} kg por hora`).join('; ')}, ${hs} horas al día. Capacidad de catálogo, sin validar`, corto: false }; }
    default: return s.manual === null || !Number.isFinite(s.manual) || s.manual <= 0 ? no('Escriba los kilos por día') : { dias: igual(s.manual), causa: null, como: 'Consumo parejo que usted escribió', corto: false };
  }
}
/** Lo mismo, si los días sin registro tuvieron un consumo como los demás. Solo cambia algo cuando se usa el consumo registrado. null: no hay días sin registro. */
export const calcularPrudente = (b: BaseEsc, s: Supuestos): Resultado | null => (b.prudente && s.escenario === 'historico' ? calcular({ ...b, diario: b.prudente }, s) : null);
/** ¿Hay kilos que esperan una decisión de Calidad? Si no, los dos escenarios son el mismo. */
export const difieren = (b: BaseEsc): boolean => b.confirmado != null && b.utilizable - b.confirmado > 0.0005;
/** Lo confirmado no baja de cero por un consumo sin declarar: ese consumo pudo salir de lo que falta validar. */
const inicialDe = (b: BaseEsc, s: Supuestos): number => { const p = b.pendiente ? b.pendiente[s.reparto] : 0; return s.saldo === 'confirmado' && difieren(b) ? limpio(Math.max(0, b.confirmado! - p)) : limpio(b.utilizable - p); };
export interface DosEsc { /** false: es el mismo resultado. */ difieren: boolean; confirmado: { r: Resultado; alto: Resultado | null }; potencial: { r: Resultado; alto: Resultado | null } }
/** Los dos escenarios a la vez: mismo consumo, mismos días y mismos supuestos; solo cambia el saldo inicial. */
export function dosEscenarios(b: BaseEsc, s: Supuestos): DosEsc { const de = (saldo: Saldo) => { const y = { ...s, saldo }; return { r: calcular(b, y), alto: calcularPrudente(b, y) }; }; return { difieren: difieren(b), confirmado: de('confirmado'), potencial: de('potencial') }; }
/** Con y sin lo que entra, sobre la misma serie de días: mismo saldo inicial, mismo consumo. */
export function calcular(b: BaseEsc, s: Supuestos, /** Kilos que se suman al empezar. */ extra = 0): Resultado {
  const d = demandaDe(b, s), aprobada = s.seguridad === null && b.seguridad !== null, seguridad = s.seguridad ?? b.seguridad, inicial = limpio(inicialDe(b, s) + extra), plazo = s.entrega, total = plazo === null ? null : plazo + s.control, propuesta = total ? proponerSeguridad(b.serie, total, s.servicio) : null, faltanDias = Math.max(0, Math.max(MIN_HISTORIA, (total ?? 0) * 3) - b.serie.length), hipotesis = ESCENARIOS.find((e) => e.id === s.escenario)!.hipotesis || s.epoca !== 0;
  const base = { id: s.escenario, causa: d.causa, como: d.como, hipotesis, inicial, corto: d.corto, seguridad, aprobada, propuesta, faltanDias };
  if (d.causa || !d.dias.length) return { ...base, causa: d.causa ?? 'Sin días que proyectar', diario: 0, hasta: null, sin: null, con: null, entra: 0, punto: null, fondos: null };
  const hasta = d.dias.at(-1)!.fecha, diario = d.dias.reduce((t, x) => t + x.kg, 0) / d.dias.length, dentro = (x: Previsto) => x.fecha > b.hoy && x.fecha <= hasta, ingresos = [...(s.programados ? b.programados : []), ...(s.ingreso > 0 && s.ingresoFecha ? [{ fecha: s.ingresoFecha, kg: s.ingreso }] : [])].filter(dentro), genera = s.genera > 0 ? parejo(s.genera, b.hoy, d.dias.length) : [];
  const ver = (y: Previsto[]) => { const r = recorrerInsumo({ utilizable: inicial, demanda: d.dias, ingresos: y, genera, seguridad, hoy: b.hoy }); return { ...r, compra: compraDe(r.p, { hoy: b.hoy, plazo, control: s.control }) }; }, sin = ver([]), con = ver(ingresos);
  return { ...base, diario, hasta, sin, con, entra: ingresos.reduce((t, x) => t + x.kg, 0), punto: total === null || seguridad === null ? null : puntoReposicion(diario, total, seguridad), fondos: s.precio && s.precio > 0 ? limpio((con.p.comprar / 1000) * s.precio) : null };
}
/** Cuánto de lo pendiente tiene que liberar Calidad para no comprar. No es todo lo pendiente: es lo que a lo confirmado le falta para llegar a cada día. */
export interface Liberacion {
  /** Lo pendiente que se puede contar: sin lo que ya se gastó y falta declarar. */ puede: number; /** Lo menos que hay que liberar. Si no alcanza, es todo lo que hay. */ minimo: number; /** Con ese mínimo no hace falta comprar. */ alcanza: boolean;
  /** Día en que hacen falta los primeros kilos: la misma regla de una compra. */ fecha: string | null; /** Cuánto tiene que estar liberado, sumado, desde cada día. */ pasos: Previsto[]; /** Compra si no libera nada. */ contingencia: number; /** Compra aunque libere todo. */ resto: number;
}
export interface LiberacionEsc { r: Liberacion; /** Si hubo consumo en los días sin registro. */ alto: Liberacion | null; /** Los kilos de la liberación parcial. */ libera: number; supuesta: boolean; parcial: { r: Resultado; alto: Resultado | null } }
function liberar(b: BaseEsc, s: Supuestos): Liberacion | null {
  const y = { ...s, saldo: 'confirmado' as const }, c = calcular(b, y); if (!c.con) return null;
  const puede = limpio(Math.max(0, inicialDe(b, { ...s, saldo: 'potencial' }) - c.inicial)), contingencia = c.con.p.comprar, minimo = Math.min(puede, contingencia), piso = c.seguridad ?? 0, necesaria = c.con.compra.necesaria, pasos: Previsto[] = [];
  const sumar = (fecha: string, kg: number) => { const x = limpio(Math.min(minimo, kg)); if (x > (pasos.at(-1)?.kg ?? 0)) pasos.push({ fecha, kg: x }); };
  if (minimo > 0) { sumar(b.hoy, piso - c.inicial); for (const d of c.con.dias) sumar(d.fecha, piso - d.saldo); if (pasos[0] && necesaria && necesaria < pasos[0].fecha) pasos[0].fecha = necesaria; }
  return { puede, minimo, alcanza: contingencia <= puede, fecha: pasos[0]?.fecha ?? null, pasos, contingencia, resto: limpio(contingencia - minimo) };
}
/** null: Calidad no tiene nada por decidir, o no hay con qué proyectar. */
export function liberacionDe(b: BaseEsc, s: Supuestos): LiberacionEsc | null {
  if (!difieren(b)) return null; const r = liberar(b, s), alta = b.prudente && s.escenario === 'historico' ? { ...b, diario: b.prudente } : null, alto = alta && liberar(alta, s); if (!r) return null;
  const libera = s.libera === null ? Math.round((alto ?? r).minimo * 5) / 10 : Math.min(r.puede, Math.max(0, s.libera)), y = { ...s, saldo: 'confirmado' as const };
  return { r, alto, libera, supuesta: s.libera === null, parcial: { r: calcular(b, y, libera), alto: alta && calcular(alta, y, libera) } };
}
