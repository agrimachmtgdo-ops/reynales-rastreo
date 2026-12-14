import type { Moneda } from './tesoreria.ts';

/** ERP · E6a · anticipos a proveedores y saldo unificado (reglas en 20280209000100_erp_e6a_anticipos.sql). */

export type EstadoAnticipo = 'por_aprobar' | 'entregado' | 'rechazado' | 'anulado';
export const ESTADO_ANTICIPO: Record<EstadoAnticipo, string> = {
  por_aprobar: 'Por aprobar', entregado: 'Entregado', rechazado: 'Rechazado', anulado: 'Anulado',
};

export interface AnticipoFila {
  anticipo_id: string; numero: string; tercero_id: string; tercero: string; finalidad: string; entrega_esperada: string | null; fecha: string;
  moneda: Moneda; monto: number; aplicado: number; devuelto: number; saldo: number; estado: EstadoAnticipo; dias_atraso: number | null;
  cuenta: string; medio: string; centro: string | null; aprobaciones_requeridas: number; aprobaciones: number; requiere_propietario: boolean;
  ya_aprobe: boolean; puedo_aprobar: boolean; registrado_por: string | null; libro_numero: string | null; libro_estado: string | null;
  motivo_cierre: string | null;
}

export type OrigenAnticipo = 'cxp' | 'acopio' | 'estiba' | 'cobranzas';
export const ORIGEN_ANTICIPO: Record<OrigenAnticipo, string> = {
  cxp: 'Por pagar', acopio: 'Acopio', estiba: 'Estiba', cobranzas: 'Cobranzas',
};

export interface UnificadoFila {
  origen: OrigenAnticipo; sentido: 'entregado' | 'recibido'; tercero: string; moneda: Moneda; saldo: number; detalle: string; ruta: string | null;
}

const num = (v: unknown) => Number(v ?? 0);

export function leerAnticipos(data: unknown): AnticipoFila[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    ...(r as unknown as AnticipoFila),
    monto: num(r.monto), aplicado: num(r.aplicado), devuelto: num(r.devuelto), saldo: num(r.saldo),
    aprobaciones: num(r.aprobaciones), aprobaciones_requeridas: num(r.aprobaciones_requeridas),
    dias_atraso: r.dias_atraso === null || r.dias_atraso === undefined ? null : num(r.dias_atraso),
  }));
}

export function leerUnificados(data: unknown): UnificadoFila[] {
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({ ...(r as unknown as UnificadoFila), saldo: num(r.saldo) }));
}

const r2 = (n: number) => Math.round(n * 100) / 100;

export interface ResumenAnticipos {
  entregados: { moneda: Moneda; saldo: number; anticipos: number; terceros: number }[];
  atrasado: { moneda: Moneda; saldo: number; anticipos: number }[];
  recibidos: { moneda: Moneda; saldo: number; clientes: number }[];
  porAprobar: number;
}

/** Tarjetas: entregado por aplicar (todos los orígenes), atrasado (solo Por pagar, que tiene fecha de entrega), recibidos y por aprobar. */
export function resumenAnticipos(unificados: UnificadoFila[], propios: AnticipoFila[]): ResumenAnticipos {
  const entregados = new Map<Moneda, { saldo: number; anticipos: number; terceros: Set<string> }>();
  const recibidos = new Map<Moneda, { saldo: number; clientes: Set<string> }>();
  for (const u of unificados) {
    if (u.sentido === 'entregado') {
      const g = entregados.get(u.moneda) ?? { saldo: 0, anticipos: 0, terceros: new Set<string>() };
      g.saldo = r2(g.saldo + u.saldo); g.anticipos += 1; g.terceros.add(u.tercero);
      entregados.set(u.moneda, g);
    } else {
      const g = recibidos.get(u.moneda) ?? { saldo: 0, clientes: new Set<string>() };
      g.saldo = r2(g.saldo + u.saldo); g.clientes.add(u.tercero);
      recibidos.set(u.moneda, g);
    }
  }
  const atrasado = new Map<Moneda, { saldo: number; anticipos: number }>();
  for (const a of propios) {
    if (a.estado !== 'entregado' || !a.dias_atraso || a.saldo <= 0) continue;
    const g = atrasado.get(a.moneda) ?? { saldo: 0, anticipos: 0 };
    g.saldo = r2(g.saldo + a.saldo); g.anticipos += 1;
    atrasado.set(a.moneda, g);
  }
  const orden = (a: { moneda: Moneda }, b: { moneda: Moneda }) => (a.moneda === b.moneda ? 0 : a.moneda === 'BOB' ? -1 : 1);
  return {
    entregados: [...entregados].map(([moneda, g]) => ({ moneda, saldo: g.saldo, anticipos: g.anticipos, terceros: g.terceros.size })).sort(orden),
    atrasado: [...atrasado].map(([moneda, g]) => ({ moneda, ...g })).sort(orden),
    recibidos: [...recibidos].map(([moneda, g]) => ({ moneda, saldo: g.saldo, clientes: g.clientes.size })).sort(orden),
    porAprobar: propios.filter((a) => a.estado === 'por_aprobar').length,
  };
}

/** Texto de aprobaciones de un anticipo: siempre dos personas; desde el límite, una es el propietario. */
export function textoAprobacionesAnticipo(a: Pick<AnticipoFila, 'aprobaciones' | 'aprobaciones_requeridas' | 'requiere_propietario'>): string {
  const base = `${a.aprobaciones} de ${a.aprobaciones_requeridas} aprobaciones`;
  return a.requiere_propietario ? `${base} · una del propietario` : base;
}

/** Cuánto proponer al aplicar: lo menor entre lo que queda del anticipo y lo que queda de la cuota. */
export function montoSugerido(saldoAnticipo: number, saldoCuota: number): number {
  return r2(Math.max(0, Math.min(saldoAnticipo, saldoCuota)));
}
