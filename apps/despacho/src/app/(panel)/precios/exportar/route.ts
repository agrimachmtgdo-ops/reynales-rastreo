import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { formatoFecha } from '@/lib/pedidos';
import { estaVigente, type PrecioRef } from '@/lib/precios';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null) => (n == null ? '' : String(n).replace('.', ','));

/** Exporta la lista de precios con todo su historial (un renglón por precio). */
export async function GET() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) return new Response('Solo administración, gerencia y comercial ven los precios.', { status: 403 });
  const [{ data: prod }, { data, error }] = await Promise.all([
    supabase.from('productos').select('id, nombre, presentacion'),
    supabase.from('precios_referencia').select('id, producto_id, incoterm, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_en, creado_por'),
  ]);
  if (error) return new Response(`No se pudo exportar: ${error.message}`, { status: 500 });
  const productos = new Map(((prod ?? []) as { id: string; nombre: string; presentacion: string | null }[]).map((p) => [p.id, p]));
  const hoy = hoyLaPaz();
  const filas = ((data ?? []) as PrecioRef[])
    .map((p) => ({ p, prod: productos.get(p.producto_id) }))
    .sort((a, b) => (a.prod?.nombre ?? '').localeCompare(b.prod?.nombre ?? '') || a.p.incoterm.localeCompare(b.p.incoterm) || b.p.vigente_desde.localeCompare(a.p.vigente_desde));
  const encabezado = ['Producto', 'Presentación', 'Incoterm', 'Lista (USD/t)', 'Piso (USD/t)', 'Margen (USD/t)', 'Vigente desde', 'Vigente hasta', 'Estado', 'Motivo'];
  const lineas = filas.map(({ p, prod: x }) => [
    x?.nombre ?? '', x?.presentacion ?? '', p.incoterm, num(p.precio_lista), num(p.precio_piso),
    num(p.precio_lista != null && p.precio_piso != null ? p.precio_lista - p.precio_piso : null),
    formatoFecha(p.vigente_desde), p.vigente_hasta ? formatoFecha(p.vigente_hasta) : 'Sin fin',
    p.vigente_desde > hoy ? 'Próximo' : estaVigente(p, hoy) ? 'Vigente' : 'Vencido', p.nota ?? '',
  ].map(celda).join(';'));
  return new Response('﻿' + [encabezado.join(';'), ...lineas].join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="precios-${hoy}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}
