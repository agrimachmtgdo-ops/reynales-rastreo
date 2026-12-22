/**
 * Control documental de los pagos (20280507000100). La base decide qué falta, el nivel y el plazo; aquí se ordena y se resume.
 * Mientras Gerencia y Contabilidad no firmen la política, todo esto solo advierte.
 */
import type { Moneda } from './erp.ts';
import { centavos, deCentavos } from './centavos.ts';

export type Nivel = 'normal' | 'condicionado' | 'bloqueado';
export const NIVELES: Record<Nivel, { texto: string; tono: 'ok' | 'espera' | 'error'; explica: string }> = {
  normal: { texto: 'Documentación completa', tono: 'ok', explica: 'Tiene todo lo que pide su categoría.' },
  condicionado: { texto: 'Condicionado', tono: 'espera', explica: 'Necesita la autorización del Gerente General y regularizarse después.' },
  bloqueado: { texto: 'Bloqueado', tono: 'error', explica: 'Falta un documento crítico: ninguna excepción lo reemplaza.' },
};
export const ETAPAS = { registrar: 'Registrar la obligación', solicitar: 'Solicitar el pago', aprobar: 'Aprobar', ejecutar: 'Pagar', conciliar: 'Conciliar', cerrar: 'Cerrar el expediente' } as const;
export type Etapa = keyof typeof ETAPAS;

export interface DocPago {
  id: string; categoria: string; nivel: Nivel; faltan: string[]; autorizada: boolean; motivo: string | null; responsable: string | null;
  repetido: string | null; menor: 'menor' | 'fraccionada' | null; otros_anticipos: number | null;
}
export interface Regularizacion {
  pago_id: string; codigo: string; fecha: string; tercero_id: string; tercero: string; categoria: string; operacion: string; origen_tipo: string | null; origen_id: string | null;
  pendientes: { codigo: string; titulo: string; manual: boolean; si_falta: Exclude<Nivel, 'normal'> }[]; cumplidos: { codigo: string; referencia: string; en: string }[];
  moneda: Moneda; monto: number; urgente: boolean; responsable_id: string | null; responsable: string | null; autorizo: string | null; autorizado_en: string | null; motivo: string | null;
  limite: string; atraso: number; estado: 'pendiente' | 'vencido' | 'regularizado'; historial: { accion: string; detalle: string; en: string; quien: string | null }[];
}
export interface AnticipoPendiente { tercero_id: string; tercero: string; moneda: Moneda; documento: string; fecha: string; importe: number; saldo: number }
export interface Requisito { id: string; codigo: string; titulo: string; etapa: Etapa; si_falta: Exclude<Nivel, 'normal'>; activo: boolean }
export interface Politica {
  compra_menor_bs: number; dias_habiles: number; horas_urgente: number; dias_fraccion: number; compras_fraccion: number; gerencia: string | null; gerencia_en: string | null; contabilidad: string | null; contabilidad_en: string | null;
  vigente_desde: string | null; configura: boolean; cargo: string | null;
  categorias: { codigo: string; nombre: string; fuente: string | null; responsable: string; nota: string | null; centro_costo: string | null; requisitos: Requisito[] }[];
  historial: { accion: string; detalle: string; en: string; quien: string | null }[];
}
export interface OpcionesCompra { categorias: { codigo: string; nombre: string; centro_costo_id: string | null }[]; equipos: { id: string; nombre: string }[]; centros: { id: string; nombre: string }[]; usuarios: { id: string; nombre: string }[] }

export const VISTAS_REGULARIZACION: [string, string][] = [['', 'Pendientes'], ['vencido', 'Vencidas'], ['sin_responsable', 'Sin responsable'], ['regularizado', 'Regularizadas'], ['todas', 'Todas']];

/** Las monedas no se suman entre sí. */
export function porMoneda<T>(filas: T[], moneda: (x: T) => Moneda, valor: (x: T) => number): [Moneda, number][] {
  const t = new Map<Moneda, number>();
  for (const x of filas) t.set(moneda(x), (t.get(moneda(x)) ?? 0) + centavos(Number(valor(x) ?? 0)));
  return (['BOB', 'USD'] as Moneda[]).flatMap((m) => (t.get(m) ? [[m, deCentavos(t.get(m)!)] as [Moneda, number]] : []));
}

export function resumenRegularizacion(filas: Regularizacion[], anticipos: AnticipoPendiente[]) {
  const abiertas = filas.filter((f) => f.estado !== 'regularizado');
  const vencidas = abiertas.filter((f) => f.estado === 'vencido');
  return {
    abiertas: abiertas.length, importe: porMoneda(abiertas, (f) => f.moneda, (f) => f.monto),
    vencidas: vencidas.length, importeVencido: porMoneda(vencidas, (f) => f.moneda, (f) => f.monto),
    anticipos: anticipos.length, importeAnticipos: porMoneda(anticipos, (a) => a.moneda, (a) => a.saldo),
  };
}

export function filtrarRegularizacion(filas: Regularizacion[], f: { q?: string; ver?: string }): Regularizacion[] {
  const limpio = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  const q = limpio(f.q?.trim() ?? '');
  return filas.filter((x) => {
    if (q && !limpio(`${x.codigo} ${x.tercero} ${x.operacion} ${x.categoria} ${x.responsable ?? ''}`).includes(q)) return false;
    if (f.ver === 'todas') return true;
    if (f.ver === 'regularizado') return x.estado === 'regularizado';
    if (x.estado === 'regularizado') return false;
    return f.ver === 'vencido' ? x.estado === 'vencido' : f.ver === 'sin_responsable' ? !x.responsable_id : true;
  });
}

/** Lo que conviene mirar antes de aprobar un pago. Vacío: nada que avisar. */
export function avisosPago(d: DocPago | undefined, moneda: Moneda, dinero: (v: number, m: Moneda) => string): string[] {
  if (!d) return [];
  const a: string[] = [];
  if (Number(d.otros_anticipos ?? 0) > 0) a.push(`Ya tiene ${dinero(Number(d.otros_anticipos), moneda)} en anticipos sin aplicar`);
  if (d.repetido) a.push(`Posible pago repetido: igual a ${d.repetido}`);
  if (d.menor === 'fraccionada') a.push('Compras seguidas al mismo proveedor pasan el límite de compra menor');
  return a;
}
export const enMinuscula = (t: string) => t.charAt(0).toLowerCase() + t.slice(1);

/** Una racha de compras al mismo proveedor dentro de los días configurados. `posible` pide revisar; no afirma una irregularidad. */
export interface ComprasSeguidas {
  tercero_id: string; tercero: string; desde: string; hasta: string; operaciones: number; importe_bs: number; menores: number; menores_bs: number; posible: boolean;
  compras: { id: string; numero: number; fecha: string; moneda: Moneda; total: number; menor: boolean; responsable: string | null; registro: string | null; pendientes: string[] }[];
}
/** Quiénes compraron, sin repetir, y los documentos que faltan con la cantidad de compras a las que les faltan. */
export function resumenSeguidas(x: ComprasSeguidas): { responsables: string[]; pendientes: [string, number][] } {
  const n = new Map<string, number>();
  for (const c of x.compras) for (const p of c.pendientes) n.set(p, (n.get(p) ?? 0) + 1);
  return { responsables: [...new Set(x.compras.map((c) => c.responsable ?? c.registro).filter((r): r is string => !!r))], pendientes: [...n].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])) };
}
