/** F7 · Previsión de efectivo. La base entrega saldo inicial y movimientos previstos (tes_prevision); aquí se arma el saldo de cada día o semana. */
import { leerMonto } from './erp.ts';

export type Moneda = 'BOB' | 'USD';
export type Previsto = {
  fecha: string | null; vence: string | null; sentido: 'entrada' | 'salida'; moneda: Moneda; monto: number | string; concepto: string | null; titular: string | null;
  clase: 'saldo' | 'cheque' | 'pago' | 'prestamo' | 'compromiso' | 'estimacion'; origen_tipo: string; origen_id: string; probable: boolean;
  /** De dónde viene o a dónde va: clientes, proveedores, productores, prestamos, desembolsos o el tipo del compromiso. */
  rubro?: string; /** Parte de capital de una cuota de préstamo. */ capital?: number | string | null;
};
export type Clave = 'conservador' | 'base' | 'optimista';
export type Supuestos = {
  cobros_pct: number; cobros_atraso: number; estimaciones: 'ninguna' | 'salidas' | 'todas'; vencido_pagar: boolean; vencido_cobrar_pct: number; vencido_cobrar_dias: number; ajustado_en?: string | null;
};
export type Prevision = {
  hoy: string; dias: number; hasta: string; tc: { valor: number; fecha: string } | null; paga: boolean; gg: boolean; escenarios: Partial<Record<Clave, Supuestos>>; inicial: Record<Moneda, number>; caja_chica: number; sin_apertura: number;
  minimos: Partial<Record<Moneda, number>>; flujo: Previsto[]; despues: { moneda: Moneda; sentido: 'entrada' | 'salida'; monto: number }[]; fuera: Previsto[];
};
export type Tramo = { desde: string; hasta: string; inicial: number; entra: number; sale: number; final: number; minimo: number; diaMinimo: string; filas: Previsto[] };
export type Resumen = { inicial: number; entra: number; sale: number; final: number; minimo: number; diaMinimo: string; bajoMinimo: string | null;
  /** Lo que falta para no quedar bajo cero, lo que falta para no bajar del mínimo fijado y lo que sobra por encima de ese mínimo en el peor día. */
  deficit: number; necesidad: number; excedente: number; /** Cuántas veces lo disponible más lo que entra cubre lo que sale. */ cobertura: number | null;
  deuda: { total: number; capital: number } };

export const CLASES: Record<Previsto['clase'], string> = {
  saldo: 'Saldo pendiente', cheque: 'Cheque en cartera', pago: 'Pago en trámite', prestamo: 'Préstamo', compromiso: 'Compromiso', estimacion: 'Estimación',
};

const cent = (n: number | string) => Math.round(Number(n) * 100);
export const sumarDias = (f: string, n: number) => {
  const d = new Date(`${f}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};

const NEUTRO = { cobros_pct: 100, cobros_atraso: 0, vencido_pagar: false, vencido_cobrar_pct: 0, vencido_cobrar_dias: 0 };
/** Sin ajustes de Gerencia, los escenarios solo difieren en qué cuentan: ningún porcentaje ni atraso se supone. */
const DE_FABRICA: Record<Clave, Supuestos> = {
  conservador: { ...NEUTRO, estimaciones: 'salidas', vencido_pagar: true }, base: { ...NEUTRO, estimaciones: 'ninguna' }, optimista: { ...NEUTRO, estimaciones: 'todas' },
};
export const supuestos = (p: Prevision, clave: Clave): Supuestos => ({ ...DE_FABRICA[clave], ...(clave === 'base' ? {} : p.escenarios?.[clave]) });
export const vencido = (p: Prevision, f: Previsto) => f.vence !== null && f.vence < p.hoy;

/** Movimientos que cuenta un escenario. Solo cambia la simulación: ni el documento ni su vencimiento se tocan. Lo que no tiene fecha nunca entra. */
export function filasDe(p: Prevision, moneda: Moneda, clave: Clave = 'base'): Previsto[] {
  const e = supuestos(p, clave);
  const parte = (f: Previsto, pct: number, fecha: string): Previsto[] => {
    const c = Math.round((cent(f.monto) * Number(pct)) / 100);
    return c > 0 && fecha <= p.hasta ? [{ ...f, monto: c / 100, fecha }] : [];
  };
  const cuenta = (f: Previsto) => f.moneda === moneda && (f.clase !== 'estimacion' || e.estimaciones === 'todas' || (e.estimaciones === 'salidas' && f.sentido === 'salida'));
  const deCliente = (f: Previsto) => f.sentido === 'entrada' && (f.clase === 'saldo' || f.clase === 'cheque');
  return [
    ...p.flujo.filter((f) => f.fecha && cuenta(f)).flatMap((f) => (deCliente(f) ? parte(f, e.cobros_pct, sumarDias(f.fecha!, Number(e.cobros_atraso))) : [f])),
    ...p.fuera.filter((f) => vencido(p, f) && cuenta(f)).flatMap((f) => (
      f.sentido === 'salida' ? (e.vencido_pagar ? parte(f, 100, p.hoy) : []) : deCliente(f) ? parte(f, e.vencido_cobrar_pct, sumarDias(p.hoy, Number(e.vencido_cobrar_dias))) : [])),
  ];
}

/** Un tramo por día (7 o 30 días) o por semana de siete días desde hoy (13 semanas). El saldo más bajo se busca al cierre de cada día, no solo al final del tramo. */
export function tramos(p: Prevision, moneda: Moneda, clave: Clave = 'base'): Tramo[] {
  const largo = p.dias > 31 ? 7 : 1;
  const filas = filasDe(p, moneda, clave);
  const salida: Tramo[] = [];
  let saldo = cent(p.inicial[moneda] ?? 0);
  for (let i = 0; i < p.dias; i += largo) {
    const desde = sumarDias(p.hoy, i);
    const hasta = sumarDias(p.hoy, Math.min(i + largo, p.dias) - 1);
    const inicial = saldo;
    let entra = 0, sale = 0, minimo = Infinity, diaMinimo = desde;
    for (let d = desde; d <= hasta; d = sumarDias(d, 1)) {
      for (const f of filas) if (f.fecha === d) {
        const c = cent(f.monto);
        if (f.sentido === 'entrada') { entra += c; saldo += c; } else { sale += c; saldo -= c; }
      }
      if (saldo < minimo) { minimo = saldo; diaMinimo = d; }
    }
    salida.push({ desde, hasta, inicial: inicial / 100, entra: entra / 100, sale: sale / 100, final: saldo / 100, minimo: minimo / 100, diaMinimo, filas: filas.filter((f) => f.fecha! >= desde && f.fecha! <= hasta) });
  }
  return salida;
}

/** Totales del período y primer día en que el saldo queda por debajo del mínimo fijado (o de cero si no hay mínimo). */
export function resumen(p: Prevision, moneda: Moneda, clave: Clave = 'base'): Resumen {
  const t = tramos(p, moneda, clave);
  const limite = Number(p.minimos[moneda] ?? 0);
  const bajo = t.find((x) => x.minimo < limite);
  const peor = t.reduce((a, x) => (x.minimo < a.minimo ? x : a), t[0]!);
  let bajoMinimo: string | null = null;
  if (bajo) {
    // Dentro de la semana, el primer día que cruza el límite (no el más bajo).
    let saldo = cent(bajo.inicial);
    for (let d = bajo.desde; d <= bajo.hasta && !bajoMinimo; d = sumarDias(d, 1)) {
      for (const f of bajo.filas) if (f.fecha === d) saldo += f.sentido === 'entrada' ? cent(f.monto) : -cent(f.monto);
      if (saldo < cent(limite)) bajoMinimo = d;
    }
  }
  const entra = t.reduce((a, x) => a + cent(x.entra), 0), sale = t.reduce((a, x) => a + cent(x.sale), 0), holgura = cent(peor.minimo) - cent(limite);
  const cuotas = t.flatMap((x) => x.filas).filter((f) => f.clase === 'prestamo');
  return {
    inicial: t[0]!.inicial, entra: entra / 100, sale: sale / 100, final: t[t.length - 1]!.final, minimo: peor.minimo, diaMinimo: peor.diaMinimo, bajoMinimo,
    deficit: Math.max(0, -cent(peor.minimo)) / 100, necesidad: Math.max(0, -holgura) / 100, excedente: Math.max(0, holgura) / 100,
    cobertura: sale > 0 ? (cent(t[0]!.inicial) + entra) / sale : null,
    deuda: { total: cuotas.reduce((a, f) => a + cent(f.monto), 0) / 100, capital: cuotas.reduce((a, f) => a + cent(f.capital ?? 0), 0) / 100 },
  };
}

/** Lo vencido y lo que no tiene fecha: cuánto es y cómo quedaría el peor día si se pagara hoy. Se muestra siempre, en cualquier escenario. */
export function aparte(p: Prevision, moneda: Moneda) {
  const suma = (s: 'entrada' | 'salida', v: boolean) => p.fuera.filter((f) => f.moneda === moneda && f.sentido === s && vencido(p, f) === v && f.clase !== 'estimacion').reduce((a, f) => a + cent(f.monto), 0);
  const pagar = suma('salida', true), pagarSinFecha = suma('salida', false);
  const minimo = cent(resumen(p, moneda).minimo);
  return {
    cobrar: suma('entrada', true) / 100, cobrarSinFecha: suma('entrada', false) / 100, pagar: pagar / 100, pagarSinFecha: pagarSinFecha / 100,
    minimo: minimo / 100, minimoPagando: (minimo - pagar) / 100, minimoTodo: (minimo - pagar - pagarSinFecha) / 100,
  };
}

export const RUBROS: Record<string, string> = {
  clientes: 'Cobros de clientes', desembolsos: 'Préstamos por recibir', proveedores: 'Pagos a proveedores', productores: 'Pagos a productores', prestamos: 'Cuotas de préstamos',
  sueldos: 'Sueldos', impuestos: 'Impuestos', servicios: 'Servicios', inversion: 'Inversiones', ventas: 'Ventas esperadas', otros: 'Otros compromisos',
};
export function porRubro(p: Prevision, moneda: Moneda, clave: Clave = 'base') {
  const filas = filasDe(p, moneda, clave);
  return Object.entries(RUBROS).map(([k, texto]) => {
    const suma = (s: string) => filas.filter((f) => (f.rubro && f.rubro in RUBROS ? f.rubro : 'otros') === k && f.sentido === s).reduce((a, f) => a + cent(f.monto), 0) / 100;
    return { rubro: k, texto, entra: suma('entrada'), sale: suma('salida') };
  }).filter((x) => x.entra || x.sale);
}

/** Previsto frente a lo que pasó, semana por semana, hasta hoy. La diferencia acumulada dice cuánto mejor o peor quedó la caja. */
export function comparar(p: Prevision, realizado: { fecha: string; moneda: Moneda; entrada: number | string; salida: number | string }[], hoy: string, moneda: Moneda) {
  let acumulada = 0;
  return tramos(p, moneda).filter((t) => t.desde <= hoy).map((t) => {
    const suyos = realizado.filter((r) => r.moneda === moneda && r.fecha >= t.desde && r.fecha <= t.hasta);
    const suma = (k: 'entrada' | 'salida') => suyos.reduce((a, r) => a + cent(r[k]), 0) / 100;
    const entro = suma('entrada'), salio = suma('salida'), diferencia = cent(entro) - cent(salio) - cent(t.entra) + cent(t.sale);
    acumulada += diferencia;
    return { desde: t.desde, hasta: t.hasta, enCurso: t.hasta >= hoy, preveEntra: t.entra, preveSale: t.sale, entro, salio, diferencia: diferencia / 100, acumulada: acumulada / 100 };
  });
}

export type Cuota = { vence: string; capital: number; interes: number; seguro: number; comision: number; otros: number };

/** Plan de pagos pegado del documento del banco: una cuota por línea, «DD/MM/AAAA capital interés seguro comisión otros», separados por espacio, tabulación o punto y coma. */
export function leerCuotas(texto: string): { cuotas: Cuota[]; error: string | null } {
  const cuotas: Cuota[] = [];
  const lineas = texto.split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
  if (!lineas.length) return { cuotas, error: 'Escriba las cuotas, una por línea.' };
  if (lineas.length > 360) return { cuotas, error: 'El plan admite hasta 360 cuotas.' };
  for (const [i, l] of lineas.entries()) {
    const [f, ...n] = l.split(/[\s;]+/).filter(Boolean);
    const m = /^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(f ?? '');
    const vence = m ? `${m[3]}-${m[2]!.padStart(2, '0')}-${m[1]!.padStart(2, '0')}` : '';
    const dia = new Date(`${vence}T00:00:00Z`);
    if (!m || Number.isNaN(dia.getTime()) || dia.toISOString().slice(0, 10) !== vence) return { cuotas: [], error: `Línea ${i + 1}: la fecha va como DD/MM/AAAA.` };
    const v = n.map(leerMonto);
    if (!v.length || v.length > 5 || v.some((x) => x === null || x < 0)) return { cuotas: [], error: `Línea ${i + 1}: escriba capital, interés, seguro, comisión y otros cargos.` };
    cuotas.push({ vence, capital: v[0]!, interes: v[1] ?? 0, seguro: v[2] ?? 0, comision: v[3] ?? 0, otros: v[4] ?? 0 });
  }
  return { cuotas, error: null };
}
