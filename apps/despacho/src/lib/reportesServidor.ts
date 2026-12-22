import { detalleError } from '@/lib/errores';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { filtrarPrograma, type FiltrosReporte, type FilaReporte } from './reportes';

/** Llama a la función de solo lectura reporte_entregas con los filtros. */
export async function cargarReporte(f: FiltrosReporte): Promise<{ filas: FilaReporte[]; error?: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('reporte_entregas', {
    p_desde: f.desde, p_hasta: f.hasta,
    p_cliente: f.cliente ?? null, p_pais: f.pais ?? null, p_transportista: f.transportista ?? null,
  });
  if (error) return { filas: [], error: detalleError(error) };
  const filas = (data ?? []) as FilaReporte[];
  // El producto se toma de la misión (catálogo); si no tiene enlace, se muestra el texto anterior.
  const productoDe = new Map<string, { id: string | null; nombre: string | null }>();
  for (let i = 0; i < filas.length; i += 200) {
    const ids = filas.slice(i, i + 200).map((x) => x.id);
    const { data: misiones, error: errProd } = await supabase.from('misiones')
      .select('id, producto_id, tipo_carga, producto:productos(nombre, codigo)').in('id', ids);
    // Sin el producto, el filtro por producto daría un reporte vacío sin aviso (R1, QA-R8).
    if (errProd) return { filas: [], error: detalleError(errProd) };
    for (const m of (misiones ?? []) as unknown as { id: string; producto_id: string | null; tipo_carga: string | null; producto: { nombre: string; codigo: string | null } | null }[]) {
      productoDe.set(m.id, { id: m.producto_id, nombre: m.producto?.nombre ?? (m.tipo_carga ? `${m.tipo_carga} (sin catálogo)` : null) });
    }
  }
  const conProducto = filas.map((x) => ({ ...x, producto_id: productoDe.get(x.id)?.id ?? null, producto: productoDe.get(x.id)?.nombre ?? null }));
  const porProducto = f.producto ? conProducto.filter((x) => x.producto_id === f.producto) : conProducto;
  return { filas: filtrarPrograma(porProducto, f.programa) };
}
