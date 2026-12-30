/**
 * Ventas al contado cuyo cobro se rechazó y siguen impagas (cuarta ronda). El bloqueo lo hace la base (20280826000200) al cargar y al salir:
 * aquí solo se arma lo que se lee en pantalla.
 */
import { fechaBo } from './fechas.ts';
import { monto } from './tesoreria.ts';
import { kg1 } from './ultimoSaco.ts';

export interface ContadoRechazado {
  clase: 'nota' | 'venta'; id: string; codigo: string; estado: string; rige: boolean; bloqueada: boolean; rechazado_en?: string; cliente: string; pedido_id?: string;
  /** Los importes y el motivo solo llegan a quien ve ventas. */
  falta?: number; moneda: string; cobro?: number; motivo?: string; camiones?: string[]; puede_autorizar?: boolean;
  autorizacion?: { numero: number; por?: string; en: string; motivo: string; referencia: string; usos: number };
}

export const dinero = (n: number, moneda: string) => monto(Number(n), moneda === 'USD' ? 'USD' : 'BOB');

export function textoContado(c: ContadoRechazado): { tono: 'impide' | 'avisa'; titulo: string; lineas: string[] } {
  const cobro = `${c.cobro ? `El cobro C-${c.cobro}` : 'Su cobro'} se rechazó${c.rechazado_en ? ` el ${fechaBo(c.rechazado_en)}` : ''}${c.motivo ? ` («${c.motivo}»)` : ''}${c.falta ? ` y faltan ${dinero(c.falta, c.moneda)}` : ' y sigue impaga'}.`;
  if (c.autorizacion) {
    const a = c.autorizacion;
    return { tono: 'avisa', titulo: 'Cobro rechazado: sale con autorización de Gerencia', lineas: [cobro, `Autorización ${a.numero} de ${a.por ?? 'Gerencia'}, ${fechaBo(a.en)}: ${a.motivo}. Respaldo: ${a.referencia}.`] };
  }
  if (!c.rige) return { tono: 'avisa', titulo: 'Cobro rechazado e impago', lineas: [cobro, 'Se rechazó antes de esta regla: no se bloquea, pero hay que regularizarla.'] };
  if (c.estado === 'salio') return { tono: 'avisa', titulo: 'Cobro rechazado después de salir', lineas: [cobro, 'La mercadería ya salió: administración la cobra.'] };
  return { tono: 'impide', titulo: 'No se carga ni sale: cobro rechazado e impago',
    lineas: [cobro, 'Administración registra el nuevo cobro en ERP › Cobros. Cuando el Gerente General lo confirme por todo lo que falta, se habilita sola; un pago parcial no alcanza.', 'Para no esperar, Gerencia la autoriza con motivo y referencia.'] };
}

/* ── Conciliación de peso, inventario, factura, estibaje y comprobante (20280826000300) ── */

export type UnidadVenta = 'saco' | 'kg' | 't' | 'mixta';
export const UNIDAD: Record<UnidadVenta, string> = { saco: 'Por saco', kg: 'Por kilo', t: 'Por tonelada', mixta: 'Por saco y por kilo' };
export interface AjustePeso {
  id: string; numero: number; via: 'nota_credito' | 'factura_complementaria'; monto: number; documento: string | null; motivo: string; estado: 'propuesto' | 'confirmado' | 'rechazado' | 'anulado';
  propuso: string | null; registrado_en: string; decidio: string | null; motivo_decision: string | null; nota_credito: number | null;
}
export interface FilaConciliacion {
  clase: 'local' | 'camion'; id: string; factura_id: string | null; factura: string | null; documento: string; cliente: string; fecha: string; estado: string; camiones: string | null; unidad: UnidadVenta;
  sacos: number | null; kg_nominal: number | null; kg_real: number | null; kg_inventario: number | null; saco_dif_kg: number | null; facturado: number | null; moneda: string | null; kg_facturado: number | null;
  estiba_sacos: number | null; estiba_importe: number | null; comprobante_sacos: number | null; comprobante_kg: number | null; devuelto_kg: number | null; aviso: string | null;
  ajuste_pendiente: number; ajustado: number; diferencias: string[]; ajustes: AjustePeso[];
}
export const cuadra = (f: Pick<FilaConciliacion, 'diferencias'>) => f.diferencias.length === 0;
export const enEspera = (f: Pick<FilaConciliacion, 'ajustes'>) => f.ajustes.find((a) => a.estado === 'propuesto') ?? null;
/** Quién debe a quién por el peso. null: nada pendiente. */
export function sentido(f: Pick<FilaConciliacion, 'ajuste_pendiente' | 'moneda'>): { texto: string; monto: string; aFavor: boolean } | null {
  const n = Number(f.ajuste_pendiente);
  if (Math.abs(n) <= 0.009) return null;
  return { texto: n < 0 ? 'A favor del cliente' : 'Falta cobrar', monto: dinero(Math.abs(n), f.moneda ?? 'BOB'), aFavor: n < 0 };
}
export const VIA = { nota_credito: 'Nota de crédito', factura_complementaria: 'Factura complementaria' } as const;
export const kilos = (n: number | null | undefined) => (n == null ? '—' : kg1(n));
