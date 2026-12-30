import { detalleError } from '@/lib/errores';
import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import {
  finDiaBolivia, resumenPorProducto, type ClaseResumen, type FiltrosResumen, type MovResumen, type ProductoResumen, type ResultadoResumen,
} from './resumenProductoLotes';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
const PAGINA = 1000;

/**
 * Lee los movimientos de los lotes de la clase hasta el fin del período y arma el resumen por producto.
 * Si el período llega a hoy, compara el saldo calculado con el saldo actual de los lotes (control «cuadra»).
 */
export async function cargarResumenProducto(supabase: Cliente, f: FiltrosResumen, hoy: string): Promise<{ resultado: ResultadoResumen; productos: ProductoResumen[]; comparado: boolean; error: string | null }> {
  const { data: prods } = await supabase.from('productos').select('id, nombre, producto_base_id').order('nombre');
  const productos: ProductoResumen[] = ((prods ?? []) as { id: string; nombre: string; producto_base_id: string | null }[])
    .map((p) => ({ id: p.id, nombre: p.nombre, base: p.producto_base_id }));
  const movs: MovResumen[] = [];
  let error: string | null = null;
  // La API entrega hasta 1.000 filas por consulta: se lee por páginas (tope 50.000 movimientos).
  for (let desde = 0; desde < 50000; desde += PAGINA) {
    const r = await supabase.from('movimientos_lote')
      .select('id, lote_id, tipo, kg, unidades, creado_en, lote:lotes_producidos!movimientos_lote_lote_id_fkey!inner(producto_id, presentacion)')
      // Un traslado entre sectores son dos filas que suman cero: no es entrada ni salida del producto.
      .eq('lote.clase', f.clase satisfies ClaseResumen).neq('tipo', 'traslado')
      .lt('creado_en', finDiaBolivia(f.hasta)).order('creado_en', { ascending: true }).order('id').range(desde, desde + PAGINA - 1);
    if (r.error) { error = detalleError(r.error); break; }
    const filas = (r.data ?? []) as unknown as MovResumen[];
    movs.push(...filas);
    if (filas.length < PAGINA) break;
  }
  let saldos: Map<string, number> | null = null;
  const comparado = f.hasta >= hoy && !error;
  if (comparado) {
    const { data: lotes, error: e2 } = await supabase.from('lotes_producidos').select('producto_id, saldo_kg').eq('clase', f.clase).limit(10000);
    if (e2) error = detalleError(e2);
    else {
      saldos = new Map();
      for (const l of (lotes ?? []) as { producto_id: string; saldo_kg: number }[]) saldos.set(l.producto_id, (saldos.get(l.producto_id) ?? 0) + Number(l.saldo_kg));
    }
  }
  return { resultado: resumenPorProducto(movs, productos, f, saldos), productos, comparado: saldos != null, error };
}
