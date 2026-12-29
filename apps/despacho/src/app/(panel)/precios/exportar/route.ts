import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { completas } from '@/lib/paginar';
import { formatoFecha } from '@/lib/pedidos';
import { estaVigente, etiquetaLugar, type Lugar, type PrecioRef } from '@/lib/precios';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null) => (n == null ? '' : String(n).replace('.', ','));

/** Exporta la lista de precios con todo su historial (un renglón por precio). */
async function generar() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) return new Response('Solo administración, gerencia y comercial ven los precios.', { status: 403 });
  const [{ data: prod, error: errorProductos }, { data, error: errorPrecios }, { data: ubi, error: errorLugares }] = await Promise.all([
    completas((d, h) => supabase.from('productos').select('id, nombre, presentacion').order('id').range(d, h)),
    completas((d, h) => supabase.from('precios_referencia').select('id, producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_en, creado_por').order('id').range(d, h)),
    completas((d, h) => supabase.from('ubicaciones').select('id, nombre, ciudad, pais, tipo, activo').order('id').range(d, h)),
  ]);
  const error = errorPrecios ?? errorProductos ?? errorLugares;
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: 500 });
  const productos = new Map(((prod ?? []) as { id: string; nombre: string; presentacion: string | null }[]).map((p) => [p.id, p]));
  const lugares = new Map(((ubi ?? []) as Lugar[]).map((u) => [u.id, etiquetaLugar(u)]));
  const lugar = (p: PrecioRef) => (p.lugar_id ? lugares.get(p.lugar_id) ?? '' : '');
  const hoy = hoyLaPaz();
  const filas = ((data ?? []) as PrecioRef[])
    .map((p) => ({ p, prod: productos.get(p.producto_id) }))
    .sort((a, b) => (a.prod?.nombre ?? '').localeCompare(b.prod?.nombre ?? '') || a.p.incoterm.localeCompare(b.p.incoterm) || lugar(a.p).localeCompare(lugar(b.p)) || b.p.vigente_desde.localeCompare(a.p.vigente_desde));
  const encabezado = ['Producto', 'Presentación', 'Incoterm', 'Lugar de entrega', 'Lista (USD/t)', 'Piso (USD/t)', 'Margen (USD/t)', 'Vigente desde', 'Vigente hasta', 'Estado', 'Motivo'];
  const lineas = filas.map(({ p, prod: x }) => [
    x?.nombre ?? '', x?.presentacion ?? '', p.incoterm, lugar(p), num(p.precio_lista), num(p.precio_piso),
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

export const GET = descarga(generar);
