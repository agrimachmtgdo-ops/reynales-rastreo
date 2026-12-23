/** F8 · Costo por lote y línea, y presupuesto por centro: tipos, textos y lecturas. Los cálculos viven en la base (20280513000100). */
import type { Moneda } from './erp';
import { leerMonto } from './tesoreria';

export const COMPONENTES = [
  ['materia_prima', 'Materia prima'], ['aditivos', 'Aditivos'], ['energia', 'Energía'], ['mano_obra', 'Mano de obra'], ['envases', 'Envases'], ['mantenimiento', 'Mantenimiento'], ['indirectos', 'Gastos indirectos'],
] as const;
/** La materia prima no se carga a mano: sale del consumo y del precio aprobado de la soya. */
export const CARGABLES = COMPONENTES.filter(([k]) => k !== 'materia_prima');
export const nombreComponente = (k: string) => COMPONENTES.find(([c]) => c === k)?.[1] ?? k;
export const ORIGENES: Record<string, string> = { documento: 'Con documento', medido: 'Medido', estimado: 'Estimado' };
export const BASES: Record<string, string> = { aprobado: 'Precio aprobado', parcial: 'Falta el precio de una parte', referencia: 'Precio de referencia' };
export const AMBIENTES: Record<string, string> = { productivo: 'Productivo', piloto: 'De prueba', por_verificar: 'Por verificar' };

export type Componentes = Record<string, number>;
export type LoteMes = { id: string; codigo: string; producto: string | null; estado: string; kg: number; liberado: number; total: number; unitario: number | null; motivos: string[] };
export type Balance = { materia: number | null; aditivo: number | null; descarte_entra: number | null; terminado: number | null; descarte_sale: number | null; merma: number | null; turnos: number; sin_aprobar: number };
export type LineaMes = {
  id: string; nombre: string; kg: number; liberado: number; total: number; unitario: number | null; componentes: Componentes; motivos: string[]; sin_lote: number; balance: Balance; kwh: number | null; lotes: LoteMes[];
};
export type Cargo = {
  id: string; numero: number; centro: string; linea: string | null; lote: string | null; componente: string; origen: string; detalle: string; orden: string | null; compra: number | null; cantidad: number | null; unidad: string | null; moneda: Moneda; monto: number;
  tc: number | null; tc_fecha: string | null; monto_bs: number; estado: string; motivo: string | null; por: string | null; reparto_base: string | null; pendiente: boolean; repartos: { linea: string; monto_bs: number }[] | null;
};
export type Mes = {
  mes: string; cerrado: boolean; lineas: LineaMes[]; cargos: Cargo[]; materias: { producto: string; inicial: number; ingresos: number; consumo: number; ajustes: number; final: number }[];
  compras: { id: string; numero: number; fecha: string; proveedor: string; moneda: Moneda; libre: number }[];
};
export type CostoLote = {
  id: string; codigo: string; estado: string; producto: string | null; linea: string | null; kg: number; liberado: number; total: number; unitario: number | null; componentes: Componentes; motivos: string[]; pedido?: string;
  turnos: { id: string; fecha: string; estado: string; kg: number; terminado: number; materia: number; descarte: number }[];
  materia: { codigo: string; kg: number; bs_t: number | null; base: string | null; tc: number | null; bs: number | null }[]; envasados: { id: string; codigo: string; estado: string; kg: number }[];
};
export type FilaPresupuesto = { centro_id: string | null; centro: string; moneda: Moneda; presupuesto: number | null; comprometido: number; ejecutado: number; disponible: number | null; tramite: number; estimado: number };
export type Opciones = {
  hoy: string; gg: boolean; centros: { id: string; nombre: string; linea: string | null }[]; lineas: { id: string; nombre: string }[]; lotes: { id: string; nombre: string }[]; compras: { id: string; nombre: string; moneda: Moneda; libre: number }[];
};

/** Mes pedido en la dirección, o el actual. */
export const mesValido = (m: string | undefined, hoy: string) => (m && /^\d{4}-(0[1-9]|1[0-2])-01$/.test(m) ? m : `${hoy.slice(0, 7)}-01`);
export const sumarMeses = (mes: string, n: number) => {
  const total = Number(mes.slice(0, 4)) * 12 + Number(mes.slice(5, 7)) - 1 + n;
  return `${Math.floor(total / 12)}-${String((total % 12) + 1).padStart(2, '0')}-01`;
};
export const toneladas = (kg: number | null | undefined) => `${(Number(kg ?? 0) / 1000).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} t`;

/** Lo que todavía no recibió ningún lote: gastos comunes sin distribuir y gastos de una línea sin producción. */
export const porAsignar = (m: Mes) => ({
  comunes: m.cargos.filter((c) => c.pendiente).reduce((s, c) => s + Number(c.monto_bs), 0), sinLote: m.lineas.reduce((s, l) => s + Number(l.sin_lote), 0),
});
/** Definitivo, provisional o sin costo. Provisional es todo lo que tenga algún motivo pendiente. */
export const situacion = (x: { total: number; motivos: string[] }): ['Sin costo' | 'Provisional' | 'Definitivo', 'neutral' | 'espera' | 'ok'] =>
  Number(x.total) <= 0 ? ['Sin costo', 'neutral'] : x.motivos.length > 0 ? ['Provisional', 'espera'] : ['Definitivo', 'ok'];
/** Uso del presupuesto en porcentaje, o null si no hay presupuesto. */
export const uso = (f: Pick<FilaPresupuesto, 'presupuesto' | 'comprometido' | 'ejecutado'>) => (f.presupuesto && Number(f.presupuesto) > 0 ? Math.round(((Number(f.comprometido) + Number(f.ejecutado)) / Number(f.presupuesto)) * 100) : null);

/** Partes de un gasto común: los campos «parte_<línea>» del formulario. */
export const leerPartes = (campos: Iterable<[string, unknown]>) =>
  [...campos].filter(([k, v]) => k.startsWith('parte_') && typeof v === 'string' && v.trim() !== '').map(([k, v]) => ({ linea_id: k.slice(6), monto: leerMonto(v as string) ?? -1 }));
