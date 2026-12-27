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
  hoy: string; /** Lo mismo que «utilizable» en el Resumen. */ utilizable: number; /** Media calendario de 30 días. null: sin registro. */ diario: number | null; dias: number; /** Kilos por día si los días sin registro fueron como los demás. null: no hay ninguno. */ prudente?: number | null; inciertos?: number;
  /** Lo que pide el plan con las fórmulas aprobadas. */ aprobado: Previsto[]; sinPlan: string | null; /** Lo que produce el plan vigente en las líneas que lo usan. */ plan: { linea: string; fecha: string; kg: number }[];
  /** Kilos por tonelada producida, según lo registrado, y la capacidad de catálogo de cada línea. */ lineas: { linea: string; kgt: number | null; nominal: number | null; factor: number | null }[];
  programados: Previsto[]; seguridad: number | null; /** Kilos por día que la planta generó, solo de referencia. */ genera: number; /** Consumo de cada día con registro, en orden. */ serie: number[]; /** Consumo sin declarar que pudo salir de aquí. */ pendiente: { min: number; max: number } | null;
}
export interface Supuestos { escenario: Escenario; horizonte: number; manual: number | null; /** Ajuste por época, en %. */ epoca: number; horas: number; /** null: el aprobado, si hay. */ seguridad: number | null; /** Días de entrega. null: no se sabe. */ entrega: number | null; /** Días para recibir y liberar. */ control: number; ingreso: number; ingresoFecha: string; /** Los arribos programados no dicen si están confirmados. */ programados: boolean; genera: number; /** De dónde salió lo que falta declarar. */ reparto: 'min' | 'max'; servicio: number; precio: number | null; moneda: 'USD' | 'BOB' }
export const SUPUESTOS: Supuestos = { escenario: 'historico', horizonte: 14, manual: null, epoca: 0, horas: 24, seguridad: null, entrega: null, control: 0, ingreso: 0, ingresoFecha: '', programados: false, genera: 0, reparto: 'max', servicio: 95, precio: null, moneda: 'USD' };
export interface Resultado {
  id: Escenario;   /** Por qué no se puede calcular. */ causa: string | null; como: string; hipotesis: boolean; diario: number; inicial: number; hasta: string | null; /** El plan termina antes que el horizonte: no se extiende. */ corto: boolean;
  sin: { p: Proyeccion; dias: DiaInsumo[]; compra: Compra } | null; con: { p: Proyeccion; dias: DiaInsumo[]; compra: Compra } | null; /** Kilos que entran en el horizonte según lo elegido. */ entra: number; seguridad: number | null; aprobada: boolean; punto: number | null; propuesta: { kg: number; plazos: number } | null; faltanDias: number; fondos: number | null;
}
const mas = (f: string, n: number) => new Date(Date.parse(f) + n * 86_400_000).toISOString().slice(0, 10);

/** Lo que se gasta cada día desde mañana. Los días sin plan quedan en cero: son parte del plan. */
export function demandaDe(b: BaseEsc, s: Supuestos): { dias: Previsto[]; causa: string | null; como: string; corto: boolean } {
  const no = (causa: string) => ({ dias: [], causa, como: '', corto: false }), h = Math.max(1, Math.min(365, Math.floor(s.horizonte))), fin = mas(b.hoy, h), k = 1 + (Number.isFinite(s.epoca) ? Math.max(-100, s.epoca) : 0) / 100, igual = (kg: number) => parejo(kg * k, b.hoy, h);
  const usan = b.lineas.filter((l) => l.kgt !== null && l.kgt > 0), delPlan = (ps: Previsto[]) => { const ultimo = ps.map((p) => p.fecha).sort().at(-1)!, tope = ultimo < fin ? ultimo : fin, m = new Map<string, number>(); for (const p of ps) m.set(p.fecha, (m.get(p.fecha) ?? 0) + p.kg * k); return { dias: parejo(0, b.hoy, h).filter((d) => d.fecha <= tope).map((d) => ({ fecha: d.fecha, kg: m.get(d.fecha) ?? 0 })), corto: ultimo < fin }; };
  switch (s.escenario) {
    case 'historico': return b.diario === null ? no('No hay consumos registrados en los últimos 30 días') : b.diario <= 0 ? no('No tuvo consumo en los últimos 30 días') : { dias: igual(b.diario), causa: null, como: `Media de ${b.dias} días calendario, la misma del Resumen${b.inciertos ? `. ${b.inciertos === 1 ? 'Un día no tiene' : `${b.inciertos} días no tienen`} registro y ${b.inciertos === 1 ? 'cuenta' : 'cuentan'} sin consumo: es el mínimo` : ''}`, corto: false };
    case 'aprobado': return !b.aprobado.length ? no(b.sinPlan ?? 'Sin plan') : { ...delPlan(b.aprobado), causa: null, como: 'Producción del plan ÷ rendimiento × su parte en la fórmula aprobada' };
    case 'vigente': { const kgt = new Map(usan.map((l) => [l.linea, l.kgt!])), ps = b.plan.filter((p) => kgt.has(p.linea)).map((p) => ({ fecha: p.fecha, kg: (p.kg / 1000) * kgt.get(p.linea)! })); return !b.plan.length ? no('No hay un plan vigente desde mañana para sus líneas') : !ps.length ? no('Falta el consumo registrado por tonelada de su línea') : { ...delPlan(ps), causa: null, como: 'Producción del plan × los kilos por tonelada que se registraron. No es la fórmula aprobada' }; }
    case 'maximo': { const con = usan.filter((l) => l.nominal); if (!con.length) return no(usan.length ? 'Su línea no tiene capacidad cargada' : 'Falta el consumo registrado por tonelada de su línea'); const hs = Math.max(0, Math.min(24, s.horas)); return { dias: igual(con.reduce((t, l) => t + (l.nominal! * (l.factor ?? 1) * hs * l.kgt!) / 1000, 0)), causa: null, como: `${con.map((l) => `${l.linea}: ${Math.round(l.nominal! * (l.factor ?? 1)).toLocaleString('es-BO')} kg por hora`).join('; ')}, ${hs} horas al día. Capacidad de catálogo, sin validar`, corto: false }; }
    default: return s.manual === null || !Number.isFinite(s.manual) || s.manual <= 0 ? no('Escriba los kilos por día') : { dias: igual(s.manual), causa: null, como: 'Consumo parejo que usted escribió', corto: false };
  }
}
/** Lo mismo, si los días sin registro tuvieron un consumo como los demás. Solo cambia algo cuando se usa el consumo registrado. null: no hay días sin registro. */
export const calcularPrudente = (b: BaseEsc, s: Supuestos): Resultado | null => (b.prudente && s.escenario === 'historico' ? calcular({ ...b, diario: b.prudente }, s) : null);
/** Con y sin lo que entra, sobre la misma serie de días: mismo saldo inicial, mismo consumo. */
export function calcular(b: BaseEsc, s: Supuestos): Resultado {
  const d = demandaDe(b, s), aprobada = s.seguridad === null && b.seguridad !== null, seguridad = s.seguridad ?? b.seguridad, inicial = limpio(b.utilizable - (b.pendiente ? b.pendiente[s.reparto] : 0)), plazo = s.entrega, total = plazo === null ? null : plazo + s.control, propuesta = total ? proponerSeguridad(b.serie, total, s.servicio) : null, faltanDias = Math.max(0, Math.max(MIN_HISTORIA, (total ?? 0) * 3) - b.serie.length), hipotesis = ESCENARIOS.find((e) => e.id === s.escenario)!.hipotesis || s.epoca !== 0;
  const base = { id: s.escenario, causa: d.causa, como: d.como, hipotesis, inicial, corto: d.corto, seguridad, aprobada, propuesta, faltanDias };
  if (d.causa || !d.dias.length) return { ...base, causa: d.causa ?? 'Sin días que proyectar', diario: 0, hasta: null, sin: null, con: null, entra: 0, punto: null, fondos: null };
  const hasta = d.dias.at(-1)!.fecha, diario = d.dias.reduce((t, x) => t + x.kg, 0) / d.dias.length, dentro = (x: Previsto) => x.fecha > b.hoy && x.fecha <= hasta, ingresos = [...(s.programados ? b.programados : []), ...(s.ingreso > 0 && s.ingresoFecha ? [{ fecha: s.ingresoFecha, kg: s.ingreso }] : [])].filter(dentro), genera = s.genera > 0 ? parejo(s.genera, b.hoy, d.dias.length) : [];
  const ver = (y: Previsto[]) => { const r = recorrerInsumo({ utilizable: inicial, demanda: d.dias, ingresos: y, genera, seguridad, hoy: b.hoy }); return { ...r, compra: compraDe(r.p, { hoy: b.hoy, plazo, control: s.control }) }; }, sin = ver([]), con = ver(ingresos);
  return { ...base, diario, hasta, sin, con, entra: ingresos.reduce((t, x) => t + x.kg, 0), punto: total === null || seguridad === null ? null : puntoReposicion(diario, total, seguridad), fondos: s.precio && s.precio > 0 ? limpio((con.p.comprar / 1000) * s.precio) : null };
}
