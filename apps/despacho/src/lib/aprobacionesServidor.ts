import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
export type Aprobacion = {
  clase: string; id: string; numero: number | string; tercero: string; descripcion: string; moneda: 'BOB' | 'USD'; monto: number;
  registrado_por: string | null; registrado_en: string; nivel: string; puedo_aprobar: boolean;
};

/** Pantalla donde vive cada documento que espera firma. */
const ENLACE: Record<string, string> = {
  soya_precio: '/erp/soya', soya_ajuste: '/erp/soya', compra: '/erp/compras', flete: '/erp/fletes', estiba: '/erp/estiba', pago: '/erp/pagos',
  venta: '/erp/ventas', cobro: '/erp/tesoreria/cobros', nota_credito: '/erp/cobros',
  saldo_inicial: '/erp/cuentas', cambio: '/erp/cuentas', rendicion: '/erp/caja-chica', arqueo: '/erp/caja-chica',
  ajuste_cierre: '/erp/cierre', cxc_inicial: '/erp/cobros', nota_venta: '/erp/ventas-locales', devolucion_vl: '/erp/ventas-locales',
};

/** Avisos que no se aprueban en la bandeja: llevan a su pantalla (20280329000100). */
export const AVISOS_FIRMA: Record<string, { enlace: (id: string) => string; boton: string }> = {
  compra_parcial: { enlace: (id) => `/erp/compras/${id}`, boton: 'Revisar' },
  conciliacion: { enlace: () => '/erp/conciliacion?vista=por_firmar', boton: 'Revisar y firmar' },
  conciliacion_devuelta: { enlace: (id) => `/erp/conciliacion?id=${id}`, boton: 'Corregir' },
};
export const enlaceAprobacion = (a: Pick<Aprobacion, 'clase' | 'id'>) => AVISOS_FIRMA[a.clase]?.enlace(a.id) ?? ENLACE[a.clase] ?? '/erp/firmas';

/**
 * Todo lo que espera firma en el ERP, en una sola lista: la usan Aprobaciones, el Resumen financiero y Mi trabajo de hoy,
 * para que las tres digan lo mismo. Cada parte (ventas, caja, cierre, venta local) falta sin error si su migración no está.
 */
export async function leerAprobaciones(supabase: Cliente): Promise<Aprobacion[]> {
  const [base, ventas, caja, cierre, vl] = await Promise.all([
    supabase.rpc('erp_pendientes'), supabase.rpc('erp_pendientes_ventas'), supabase.rpc('erp_pendientes_caja'), supabase.rpc('erp_pendientes_cierre'),
    // Venta local (VL1): notas con descuento mayor al permitido o crédito fuera del límite, y devoluciones.
    supabase.rpc('vl_por_aprobar'),
  ]);
  const ventaLocal: Aprobacion[] = ((vl.data ?? []) as { clase: string; id: string; codigo: string; cliente: string; detalle: string; monto: number;
    registrado_por: string | null; registrado_en: string; puedo_aprobar: boolean }[]).map((x) => ({
    clase: x.clase === 'nota' ? 'nota_venta' : 'devolucion_vl', id: x.id, numero: x.codigo, tercero: x.cliente,
    descripcion: x.detalle, moneda: 'BOB', monto: x.monto, registrado_por: x.registrado_por, registrado_en: x.registrado_en,
    nivel: 'Gerencia', puedo_aprobar: x.puedo_aprobar,
  }));
  return [...[base, ventas, caja, cierre].flatMap((r) => (r.data ?? []) as Aprobacion[]), ...ventaLocal]
    .sort((a, b) => Number(b.puedo_aprobar) - Number(a.puedo_aprobar) || a.registrado_en.localeCompare(b.registrado_en));
}
