/**
 * Tesorería (F1): qué tan comprobado está el saldo de cada cuenta. El libro es lo registrado; el extracto conciliado (bancos)
 * o el arqueo (cajas) es lo comprobado. No calcula saldos: compara los que ya guarda la base.
 */
import type { CuentaPropia } from './erp.ts';

export type Concil = { cuenta_id: string; mes: string; saldo_extracto: number | null; saldo_sistema: number | null; diferencia: number | null; cerrada_en: string | null; con_extracto?: boolean };
export type Arqueo = { caja: string; fecha: string; contado: number; saldo_sistema: number; diferencia: number; estado: string };
export type Comprobado = { valor: number | null; diferencia: number | null; fecha: string | null; situacion: string; tono: 'ok' | 'falta' };

const n = (v: unknown) => (v === null || v === undefined || v === '' ? null : Number(v));

/** Fin del mes conciliado (AAAA-MM-DD). */
const finDeMes = (mes: string) => { const [a, m] = mes.split('-').map(Number); return new Date(Date.UTC(a!, m!, 0)).toISOString().slice(0, 10); };

/**
 * Bancos: la última conciliación cerrada con su extracto. Cajas: el último arqueo no anulado de esa caja. La diferencia es
 * la de esa fecha: no se compara el saldo de hoy con un extracto viejo. Sin comprobación no se afirma que no hay diferencia.
 */
export function comprobacion(concil: Concil[], arqueos: Arqueo[]) {
  return (c: Pick<CuentaPropia, 'id' | 'clase' | 'nombre' | 'sin_conciliar'>): Comprobado => {
    if (c.clase === 'banco') {
      const u = concil.filter((k) => k.cuenta_id === c.id && k.cerrada_en && n(k.saldo_extracto) !== null).sort((a, b) => b.mes.localeCompare(a.mes))[0];
      if (!u) return { valor: null, diferencia: null, fecha: null, situacion: 'Falta conciliar', tono: 'falta' };
      const pendientes = Number(c.sin_conciliar) || 0;
      return { valor: n(u.saldo_extracto), diferencia: n(u.diferencia), fecha: finDeMes(u.mes), situacion: pendientes > 0 ? `${pendientes} ${pendientes === 1 ? 'movimiento' : 'movimientos'} por conciliar` : 'Conciliada', tono: pendientes > 0 ? 'falta' : 'ok' };
    }
    const a = arqueos.filter((x) => x.caja === c.nombre && !['anulado', 'rechazado'].includes(x.estado)).sort((x, y) => y.fecha.localeCompare(x.fecha))[0];
    if (!a) return { valor: null, diferencia: null, fecha: null, situacion: 'Falta contar', tono: 'falta' };
    const dif = n(a.diferencia);
    return { valor: n(a.contado), diferencia: dif, fecha: a.fecha, situacion: a.estado === 'por_aprobar' ? 'Diferencia por aprobar' : 'Contada', tono: a.estado === 'por_aprobar' ? 'falta' : 'ok' };
  };
}
