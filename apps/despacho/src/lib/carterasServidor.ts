import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import {
  carteraClientes, carteraProveedores, documentosPorPagar, type DocumentoPorPagar, type FacturaAbierta, type FilaCartera, type FilaErpCartera, type SaldoLibro,
} from '@/lib/carteras';
import { completas } from '@/lib/paginar';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
export type SaldoTerceroErp = SaldoLibro & { roles: string[]; soya_kg_sin_precio: number; soya_lotes_sin_precio: number; ultimo_movimiento: string | null };

/** `estricta`: si una lectura falla no se devuelve una cartera a medias, que se leería como saldo cero. La usa el panel gerencial. */
const exigir = (estricta: boolean, rs: { error: unknown }[]) => { if (estricta && rs.some((r) => r.error)) throw new Error('No se pudo leer la cartera.'); };

/** Cartera de proveedores con las mismas lecturas en Cuentas por pagar, en la ficha y en el Resumen financiero. */
export async function leerCarteraProveedores(supabase: Cliente, hoy: string, estricta = false): Promise<{ filas: FilaCartera[]; saldos: SaldoTerceroErp[]; documentos: DocumentoPorPagar[] }> {
  // Por páginas de 1.000 filas: si faltaran los pagos más antiguos, un flete o una estiba ya pagados volverían a figurar como deuda.
  const lista = (funcion: string, datos: object = {}) => completas<unknown>((d, h) => supabase.rpc(funcion, datos).order('numero', { ascending: false }).range(d, h));
  const [saldos, lotes, compras, fletes, estiba, pagos, f2] = await Promise.all([
    completas<unknown>((d, h) => supabase.rpc('erp_saldos').order('tercero_id').range(d, h)),
    lista('erp_soya_lotes'), lista('erp_compras_lista', { p_estado: null }), lista('erp_fletes_lista'), lista('erp_estiba_lista'), lista('erp_pagos_lista', { p_estado: 'pagado' }),
    supabase.rpc('fin_apertura_por_pagar'),
  ]);
  exigir(estricta, [saldos, lotes, compras, fletes, estiba, pagos]);
  type Docs = Parameters<typeof documentosPorPagar>[0];
  // Una base sin F2 no tiene la función: no hay documentos de apertura.
  const inicial = (f2.error ? null : f2.data) as Pick<Docs, 'apertura' | 'aplicados'> | null;
  const documentos = documentosPorPagar({
    apertura: inicial?.apertura, aplicados: inicial?.aplicados,
    lotes: (lotes.data ?? []) as Docs['lotes'], compras: (compras.data ?? []) as Docs['compras'], fletes: (fletes.data ?? []) as Docs['fletes'],
    estiba: (estiba.data ?? []) as Docs['estiba'], pagos: (pagos.data ?? []) as Docs['pagos'],
  });
  const terceros = (saldos.data ?? []) as SaldoTerceroErp[];
  return { filas: carteraProveedores(terceros, documentos, hoy), saldos: terceros, documentos };
}

export async function leerCarteraClientes(supabase: Cliente, hoy: string, estricta = false): Promise<FilaCartera[]> {
  const [facturas, cartera] = await Promise.all([
    completas<unknown>((d, h) => supabase.rpc('erp_facturas_lista', { p_tercero: null, p_abiertas: true }).order('fecha', { ascending: false }).order('id').range(d, h)),
    completas<unknown>((d, h) => supabase.rpc('erp_cartera').order('tercero_id').order('moneda').range(d, h)),
  ]);
  exigir(estricta, [facturas, cartera]);
  return carteraClientes((facturas.data ?? []) as FacturaAbierta[], (cartera.data ?? []) as FilaErpCartera[], hoy);
}
