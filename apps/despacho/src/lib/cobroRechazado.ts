import { fechaBo } from './fechas.ts';

/** Decisión 7 · lo que entrega erp_cobro_rechazo_ver para la ficha de un cobro. */
export type RechazoCobro = {
  estado: string; puede: boolean; cerrado: boolean; ingreso: string; hoy: string; desde: string; cuenta: string | null; conciliado: boolean;
  moneda: 'BOB' | 'USD'; recibido: number; importe: number; motivo: string | null; referencia: string | null;
  rechazado_en: string | null; rechazado_por: string | null; fecha_efectiva: string | null;
  facturas: { id: string; numero: string; monto: number }[];
};

const mesDe = (iso: string) => `${iso.slice(5, 7)}/${iso.slice(0, 4)}`;

/** La frase que se lee antes de rechazar. */
export function explicacionRechazo(r: Pick<RechazoCobro, 'cerrado' | 'ingreso'>): string {
  return r.cerrado
    ? `El mes de ${mesDe(r.ingreso)} está cerrado y no cambia: el dinero sale de la cuenta y la deuda del cliente vuelve con la fecha efectiva del rechazo.`
    : 'El dinero sale de la cuenta y la deuda del cliente vuelve con la fecha efectiva del rechazo.';
}

/** Lo que quedó hecho, en un cobro ya rechazado. */
export function resultadoRechazo(r: Pick<RechazoCobro, 'fecha_efectiva' | 'ingreso' | 'cerrado'>): string {
  if (!r.fecha_efectiva) return 'El rechazo no dejó movimiento en la cuenta: el dinero no había entrado o el registro se corrigió el mismo día.';
  return `El ingreso queda en su fecha, ${fechaBo(r.ingreso)}${r.cerrado ? ' (mes cerrado, sin cambios)' : ''}; el dinero salió de la cuenta y la deuda volvió el ${fechaBo(r.fecha_efectiva)}.`;
}
