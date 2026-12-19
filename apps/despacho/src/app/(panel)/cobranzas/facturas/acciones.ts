'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerNumero } from '@/lib/numeros';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function mensaje(error: { code?: string; message: string }) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    return 'Falta aplicar en Supabase la migración de Ventas E4a (20280205000100_erp_e4a_facturas.sql).';
  }
  return mensajeError(error);
}

function refrescar() {
  revalidatePath('/cobranzas', 'layout');
  revalidatePath('/pedidos', 'layout');
}

export interface DatosFactura {
  pedido_id: string; cuotas: string[]; envios: string[]; numero: string; fecha: string; monto: number;
  vence_el: string | null; dex_numero: string | null; dex_fecha: string | null; archivo_ruta: string | null; nota: string | null;
}

/** E4a · Registra la factura del pedido: se une a las cuotas que ya existen (nunca crea deuda nueva). */
export async function registrarFacturaVenta(d: DatosFactura): Promise<{ ok: boolean; mensaje: string }> {
  if (!d.numero?.trim()) return { ok: false, mensaje: 'Escriba el número de la factura.' };
  if (!d.fecha) return { ok: false, mensaje: 'Escriba la fecha de la factura.' };
  if (!(d.monto > 0)) return { ok: false, mensaje: 'Escriba el monto de la factura.' };
  if (d.dex_fecha && !d.dex_numero) return { ok: false, mensaje: 'Escriba el número del DEX.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_factura_venta', {
    p: {
      pedido_id: d.pedido_id, cuotas: d.cuotas, envios: d.envios, numero: d.numero.trim(), fecha: d.fecha, monto: d.monto,
      vence_el: d.vence_el, dex_numero: d.dex_numero, dex_fecha: d.dex_fecha, archivo_ruta: d.archivo_ruta, nota: d.nota,
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: `Factura ${d.numero.trim()} registrada y unida a las cuotas del pedido.` };
}

/** Completa el DEX (o la nota) de una factura vigente. */
export async function completarFactura(doc: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const dex = texto(f, 'dex_numero');
  if (!dex) return { ok: false, mensaje: 'Escriba el número del DEX.', campo: 'dex_numero', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('completar_factura_venta', { p_doc: doc, p: { dex_numero: dex, dex_fecha: texto(f, 'dex_fecha') } });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'DEX guardado.' };
}

/** Anula una factura: sus cuotas vuelven a «por facturar» y conservan sus pagos. */
export async function anularFactura(doc: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 10) return { ok: false, mensaje: 'Explique el motivo (al menos 10 letras).', campo: 'motivo', errorCampo: 'Al menos 10 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_factura_venta', { p_doc: doc, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: 'Factura anulada: sus cuotas quedan por facturar.' };
}

/** Registra una nota de crédito sobre una factura: queda POR APROBAR (gerencia, otra persona). */
export async function registrarNotaCredito(_: Resultado | null, f: FormData): Promise<Resultado> {
  const factura = texto(f, 'factura_id');
  const numero = texto(f, 'numero');
  const fecha = texto(f, 'fecha');
  const motivo = texto(f, 'motivo_nota');
  const monto = leerNumero(texto(f, 'monto'));
  if (!factura) return { ok: false, mensaje: 'Elija la factura.', campo: 'factura_id', errorCampo: 'Dato obligatorio.' };
  if (!numero) return { ok: false, mensaje: 'Escriba el número de la nota de crédito.', campo: 'numero', errorCampo: 'Dato obligatorio.' };
  if (!fecha) return { ok: false, mensaje: 'Escriba la fecha de la nota de crédito.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!motivo) return { ok: false, mensaje: 'Elija el motivo.', campo: 'motivo_nota', errorCampo: 'Dato obligatorio.' };
  if (monto == null || Number.isNaN(monto) || monto <= 0) return { ok: false, mensaje: 'Escriba el monto.', campo: 'monto', errorCampo: 'Número mayor que cero.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_nota_credito', {
    p: { factura_id: factura, numero, fecha, motivo, monto, nota: texto(f, 'nota') },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: `Nota de crédito ${numero} registrada: queda por aprobar por gerencia.` };
}

/** Gerencia aprueba o rechaza una nota de crédito (no puede ser quien la registró). */
export async function resolverNota(doc: string, aprobar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nota = texto(f, 'nota');
  if (!aprobar && (!nota || nota.length < 5)) return { ok: false, mensaje: 'Explique por qué la rechaza.', campo: 'nota', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('resolver_nota_credito', { p_doc: doc, p_aprobar: aprobar, p_nota: nota });
  if (error) return { ok: false, mensaje: mensaje(error) };
  refrescar();
  return { ok: true, mensaje: aprobar ? 'Nota de crédito aprobada: baja la deuda de la factura.' : 'Nota de crédito rechazada.' };
}
