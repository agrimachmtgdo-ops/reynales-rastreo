import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { FiltrosReporte, FilaReporte } from './reportes';

/** Llama a la función de solo lectura reporte_entregas con los filtros. */
export async function cargarReporte(f: FiltrosReporte): Promise<{ filas: FilaReporte[]; error?: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('reporte_entregas', {
    p_desde: f.desde, p_hasta: f.hasta,
    p_cliente: f.cliente ?? null, p_pais: f.pais ?? null, p_transportista: f.transportista ?? null,
  });
  if (error) return { filas: [], error: error.message };
  const filas = (data ?? []) as FilaReporte[];
  // El producto se toma de la misión (catálogo); si no tiene enlace, se muestra el texto anterior.
  const productoDe = new Map<string, { id: string | null; nombre: string | null }>();
  for (let i = 0; i < filas.length; i += 200) {
    const ids = filas.slice(i, i + 200).map((x) => x.id);
    const { data: misiones, error: errProd } = await supabase.from('misiones')
      .select('id, producto_id, tipo_carga, producto:productos(nombre, codigo)').in('id', ids);
    // Sin el producto, el filtro por producto daría un reporte vacío sin aviso (R1, QA-R8).
    if (errProd) return { filas: [], error: errProd.message };
    for (const m of (misiones ?? []) as unknown as { id: string; producto_id: string | null; tipo_carga: string | null; producto: { nombre: string; codigo: string | null } | null }[]) {
      productoDe.set(m.id, { id: m.producto_id, nombre: m.producto?.nombre ?? (m.tipo_carga ? `${m.tipo_carga} (sin catálogo)` : null) });
    }
  }
  const conProducto = filas.map((x) => ({ ...x, producto_id: productoDe.get(x.id)?.id ?? null, producto: productoDe.get(x.id)?.nombre ?? null }));
  return { filas: f.producto ? conProducto.filter((x) => x.producto_id === f.producto) : conProducto };
}

/**
 * Horas de frontera registradas por logística (aduana, entrega 5 de la ola 2): reemplazan a las
 * de las etapas cuando existen. Si la base aún no tiene la tabla, devuelve las filas sin cambios.
 */
export async function conFronteraRegistrada(filas: FilaReporte[]): Promise<FilaReporte[]> {
  const supabase = await crearClienteServidor();
  const misionDe = new Map<string, string>();
  for (const f of filas) for (const c of f.camiones) misionDe.set(c.id, f.id);
  const ids = [...misionDe.keys()];
  const porMision = new Map<string, { llegada: string | null; salida: string | null }>();
  for (let i = 0; i < ids.length; i += 200) {
    const { data, error } = await supabase.from('pasos_frontera').select('asignacion_id, llegada_en, salida_en').in('asignacion_id', ids.slice(i, i + 200));
    // Sin la tabla de aduana (entrega 5) se usan las etapas. Otro error no se oculta (R1, QA-R8).
    if (error && /pasos_frontera/.test(error.message)) return filas;
    if (error) throw new Error(`No se pudo leer la aduana: ${error.message}`);
    for (const p of (data ?? []) as { asignacion_id: string; llegada_en: string | null; salida_en: string | null }[]) {
      const m = misionDe.get(p.asignacion_id)!;
      const x = porMision.get(m) ?? { llegada: null, salida: null };
      if (p.llegada_en && (!x.llegada || p.llegada_en < x.llegada)) x.llegada = p.llegada_en;
      if (p.salida_en && (!x.salida || p.salida_en > x.salida)) x.salida = p.salida_en;
      porMision.set(m, x);
    }
  }
  return filas.map((f) => {
    const p = porMision.get(f.id);
    return p ? { ...f, llega_frontera: p.llegada ?? f.llega_frontera, cruza_frontera: p.salida ?? f.cruza_frontera } : f;
  });
}
