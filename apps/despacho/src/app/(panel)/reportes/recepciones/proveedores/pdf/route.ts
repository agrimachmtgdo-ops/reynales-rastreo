import { descarga } from '@/lib/supabase/server';
import { datosExportacion } from '@/lib/recepcionesExportar';
import { pdfRankingProveedores, pdfResumenProveedor, respuestaPdf } from '@/lib/pdf/RecepcionesPdf';
import { baseProveedores } from '@/lib/recepcionesReportes';
import { armarCastigos } from '@/lib/recepciones';
import { formatoHora } from '@/lib/tipos';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

/**
 * PDF de Proveedores: con un solo proveedor elegido, el «Resumen del proveedor» (con firmas y la tabla aplicada);
 * con varios o ninguno, el ranking por peso líquido.
 */
async function generar(peticion: Request) {
  const d = await datosExportacion(peticion.url);
  if (!d.ok) return d.respuesta;
  const base = baseProveedores(d.filas, d.f, d.opciones.productos);
  const emitido = formatoHora(new Date().toISOString());
  const descargar = new URL(peticion.url).searchParams.has('descargar');
  if (d.f.proveedores.length === 1) {
    const productos = [...new Map(base.map((r) => [r.producto_id, r.producto?.nombre ?? '—'])).entries()];
    const { data } = productos.length
      ? await d.supabase.from('castigos_recepcion').select('producto_id, rubro, tramos, maximo, obligatorio').in('producto_id', productos.map(([id]) => id))
      : { data: [] };
    const filas = (data ?? []) as { producto_id: string; rubro: string; tramos: unknown; maximo: number | null; obligatorio: boolean }[];
    const tablas = productos.map(([id, producto]) => ({ producto, castigos: armarCastigos(filas.filter((x) => x.producto_id === id)) })).filter((x) => x.castigos.length);
    const proveedor = d.opciones.proveedores.find((p) => p.id === d.f.proveedores[0]);
    const pdf = await pdfResumenProveedor({ titulo: 'Resumen del proveedor', filtros: d.filtros, autor: d.autor, emitido }, proveedor, base, tablas);
    const nombre = (proveedor?.codigo ?? 'proveedor').replace(/[^A-Za-z0-9-]/g, '');
    return respuestaPdf(pdf, `resumen-${nombre}-${d.f.desde}-al-${d.f.hasta}.pdf`, descargar);
  }
  const pdf = await pdfRankingProveedores({ titulo: 'Recepciones por proveedor', filtros: d.filtros, autor: d.autor, emitido }, base);
  return respuestaPdf(pdf, `proveedores-recepcion-${d.f.desde}-al-${d.f.hasta}.pdf`, descargar);
}

export const GET = descarga(generar);
