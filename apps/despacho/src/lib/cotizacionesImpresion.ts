import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { COLUMNAS_FICHA, type FichaEspecificacion } from '@/lib/fichas';
import { enLetras } from '@/lib/estiba';
import type { Cotizacion, Descuento } from '@/lib/cotizaciones';

export interface CotizacionImpresa extends Cotizacion {
  ficha_id: string | null;
  cliente: { razon_social: string; nit_ruc: string | null; pais: string | null; direccion: string | null } | null;
  producto: { nombre: string; nombre_documentos: string | null; partida_arancelaria: string | null; presentacion: string | null } | null;
  lugar: { nombre: string; ciudad: string | null; pais: string | null; tipo: string | null } | null;
}

const PAISES: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile', AR: 'Argentina', BR: 'Brasil', PY: 'Paraguay' };
export const nombrePais = (p: string | null | undefined) => (p ? PAISES[p.toUpperCase()] ?? p : '');

/** «03 de diciembre de 2026». */
export const fechaLarga = (iso: string) => {
  const d = iso.length === 10 ? new Date(`${iso}T12:00:00Z`) : new Date(iso);
  return d.toLocaleDateString('es-BO', { timeZone: 'America/La_Paz', day: '2-digit', month: 'long', year: 'numeric' });
};

/** «once mil cuatrocientos cincuenta y cinco 00/100 dólares estadounidenses». */
export function montoEnLetras(monto: number, moneda: 'USD' | 'BOB'): string {
  const centavos = Math.round(Math.abs(monto) * 100);
  const nombre = moneda === 'USD' ? 'dólares estadounidenses' : 'bolivianos';
  return `${enLetras(Math.floor(centavos / 100))} ${String(centavos % 100).padStart(2, '0')}/100 ${nombre}`;
}

/** Cotización con todo lo que necesitan la proforma y el contrato impresos (respeta quién ve precios). */
export async function cargarCotizacionImpresa(id: string) {
  const supabase = await crearClienteServidor();
  const [{ data }, { data: desc }, { data: exportadorActual }] = await Promise.all([
    supabase.from('cotizaciones')
      .select('*, cliente:clientes(razon_social, nit_ruc, pais, direccion), producto:productos(nombre, nombre_documentos, partida_arancelaria, presentacion), lugar:ubicaciones(nombre, ciudad, pais, tipo)')
      .eq('id', id).maybeSingle(),
    supabase.from('cotizacion_descuentos').select('concepto, tipo, valor').eq('cotizacion_id', id).order('orden'),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
  ]);
  const c = data as CotizacionImpresa | null;
  if (!c) return null;
  // La ficha que se guardó al emitir; en un borrador (o una proforma anterior a V1b), la vigente del producto.
  const consulta = supabase.from('fichas_especificacion').select(COLUMNAS_FICHA);
  const { data: ficha } = c.ficha_id ? await consulta.eq('id', c.ficha_id).maybeSingle() : await consulta.eq('producto_id', c.producto_id).eq('vigente', true).maybeSingle();
  return {
    c,
    descuentos: ((desc ?? []) as Descuento[]).map((d) => ({ ...d, valor: Number(d.valor) })),
    // Los datos congelados al emitir mandan; los campos que se agregaron después (ABA, documentos) salen de la configuración actual.
    exportador: { ...((exportadorActual ?? {}) as Record<string, string>), ...((c.exportador ?? {}) as Record<string, string>) },
    ficha: (ficha ?? null) as FichaEspecificacion | null,
  };
}
