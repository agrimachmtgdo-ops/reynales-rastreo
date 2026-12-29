'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';

/** Contado rechazado y ajustes por peso (cuarta ronda). Las reglas viven en la base: 20280826000200 y 20280826000300. */
const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const uuid = (v: string | null) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);
const DESTINO = /^\/erp\/(ventas|ventas-locales(\?id=[0-9a-f-]{36})?|ventas\/conciliacion\?desde=\d{4}-\d{2}-\d{2}&hasta=\d{4}-\d{2}-\d{2}(&ver=todas)?)$/i;

async function llamar(f: FormData, rpc: string, args: Record<string, unknown>, ok: string): Promise<never> {
  const v = texto(f, 'volver');
  const d = v && DESTINO.test(v) ? v : '/erp/ventas';
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(rpc, args);
  revalidatePath('/erp', 'layout');
  revalidatePath('/porteria');
  redirect(`${d}${d.includes('?') ? '&' : '?'}${error ? 'error' : 'ok'}=${encodeURIComponent(error ? mensajeError(error) : ok)}`);
}

export async function autorizarContado(f: FormData) {
  return llamar(f, 'contado_autorizar', { p_clase: texto(f, 'clase'), p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo'), p_referencia: texto(f, 'referencia') },
    'Venta autorizada: puede cargarse y salir. Sigue por cobrar.');
}
export async function proponerAjustePeso(f: FormData) {
  return llamar(f, 'conciliacion_ajuste_proponer', { p_factura: uuid(texto(f, 'factura')), p_monto: Number(texto(f, 'monto')), p_documento: texto(f, 'documento'), p_motivo: texto(f, 'motivo') },
    'Ajuste registrado. Lo confirma el Gerente General.');
}
export async function decidirAjustePeso(f: FormData) {
  const aprobar = texto(f, 'decision') === 'confirmar';
  return llamar(f, 'conciliacion_ajuste_decidir', { p_id: uuid(texto(f, 'id')), p_aprobar: aprobar, p_motivo: texto(f, 'motivo') },
    aprobar ? 'Ajuste confirmado. La factura original no cambió.' : 'Ajuste rechazado: la diferencia sigue pendiente.');
}
