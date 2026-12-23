/** F7 · Previsión de efectivo. La base entrega saldo inicial y movimientos previstos (tes_prevision); aquí se arma el saldo de cada día o semana. */
import { leerMonto } from './erp.ts';

export type Moneda = 'BOB' | 'USD';
export type Previsto = {
  fecha: string | null; vence: string | null; sentido: 'entrada' | 'salida'; moneda: Moneda; monto: number | string; concepto: string | null; titular: string | null;
  clase: 'saldo' | 'cheque' | 'pago' | 'prestamo' | 'compromiso' | 'estimacion'; origen_tipo: string; origen_id: string; probable: boolean;
};
export type Prevision = {
  hoy: string; dias: number; hasta: string; tc: number | null; paga: boolean; inicial: Record<Moneda, number>; caja_chica: number; sin_apertura: number;
  minimos: Partial<Record<Moneda, number>>; flujo: Previsto[]; despues: { moneda: Moneda; sentido: 'entrada' | 'salida'; monto: number }[]; fuera: Previsto[];
};
export type Tramo = { desde: string; hasta: string; inicial: number; entra: number; sale: number; final: number; minimo: number; diaMinimo: string; filas: Previsto[] };
export type Resumen = { inicial: number; entra: number; sale: number; final: number; minimo: number; diaMinimo: string; bajoMinimo: string | null };

export const CLASES: Record<Previsto['clase'], string> = {
  saldo: 'Saldo pendiente', cheque: 'Cheque en cartera', pago: 'Pago en trámite', prestamo: 'Préstamo', compromiso: 'Compromiso', estimacion: 'Estimación',
};

const cent = (n: number | string) => Math.round(Number(n) * 100);
export const sumarDias = (f: string, n: number) => {
  const d = new Date(`${f}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};

/** Un tramo por día (7 o 30 días) o por semana de siete días desde hoy (13 semanas). El saldo más bajo se busca al cierre de cada día, no solo al final del tramo. */
export function tramos(p: Prevision, moneda: Moneda, ampliado = false): Tramo[] {
  const largo = p.dias > 31 ? 7 : 1;
  const filas = p.flujo.filter((f) => f.moneda === moneda && f.fecha && (ampliado || f.clase !== 'estimacion'));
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
export function resumen(p: Prevision, moneda: Moneda, ampliado = false): Resumen {
  const t = tramos(p, moneda, ampliado);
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
  return {
    inicial: t[0]!.inicial, entra: t.reduce((a, x) => a + cent(x.entra), 0) / 100, sale: t.reduce((a, x) => a + cent(x.sale), 0) / 100,
    final: t[t.length - 1]!.final, minimo: peor.minimo, diaMinimo: peor.diaMinimo, bajoMinimo,
  };
}

/** Previsto frente a lo que pasó, semana por semana, hasta hoy. */
export function comparar(p: Prevision, realizado: { fecha: string; moneda: Moneda; entrada: number | string; salida: number | string }[], hoy: string, moneda: Moneda) {
  return tramos(p, moneda).filter((t) => t.desde <= hoy).map((t) => {
    const suyos = realizado.filter((r) => r.moneda === moneda && r.fecha >= t.desde && r.fecha <= t.hasta);
    const suma = (k: 'entrada' | 'salida') => suyos.reduce((a, r) => a + cent(r[k]), 0) / 100;
    return { desde: t.desde, hasta: t.hasta, enCurso: t.hasta >= hoy, preveEntra: t.entra, preveSale: t.sale, entro: suma('entrada'), salio: suma('salida') };
  });
}

export type Cuota = { vence: string; capital: number; interes: number; cargos: number };

/** Plan de pagos pegado del documento del banco: una cuota por línea, «DD/MM/AAAA capital interés cargos», separados por espacio, tabulación o punto y coma. */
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
    if (!v.length || v.length > 3 || v.some((x) => x === null || x < 0)) return { cuotas: [], error: `Línea ${i + 1}: escriba capital, interés y cargos.` };
    cuotas.push({ vence, capital: v[0]!, interes: v[1] ?? 0, cargos: v[2] ?? 0 });
  }
  return { cuotas, error: null };
}
