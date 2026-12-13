import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { ordenarFefo } from '@/lib/lotesProducidos';
import type { LoteDisponible } from '@/componentes/CargarDesdeInventario';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/**
 * Lotes con saldo para cargar, primero el que vence antes (B3). Trae los de todos los productos para poder
 * elegir primero el producto; `delPedido` marca el producto de la misión y, si es un producto base, sus variantes
 * (Plan de producción P0: Soya en grano → C-1, C-2, C-3).
 */
export async function cargarDisponibles(supabase: Cliente, productoId: string | null): Promise<{ lotes: LoteDisponible[]; bloqueo: boolean; delPedido: string[] }> {
  const { data: variantes } = productoId
    ? await supabase.from('productos').select('id').eq('producto_base_id', productoId)
    : { data: [] as { id: string }[] };
  const consulta = supabase.from('lotes_producidos')
    .select('id, producto_id, codigo, fecha_produccion, vence, presentacion, estado, saldo_unidades, saldo_kg, nave, producto:productos(nombre)')
    .eq('clase', 'terminado').gt('saldo_kg', 0).limit(500);
  const delPedido = productoId ? [productoId, ...(variantes ?? []).map((v) => v.id)] : [];
  const [{ data }, { data: cfg }] = await Promise.all([
    consulta,
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_bloquear_no_liberado').maybeSingle(),
  ]);
  const lotes = ordenarFefo(((data ?? []) as unknown as (LoteDisponible & { producto: { nombre: string } | null })[])
    .map((l) => ({ ...l, producto_nombre: l.producto?.nombre ?? '' })));
  // Liberados primero; dentro de cada grupo, por vencimiento.
  lotes.sort((a, b) => Number(b.estado === 'liberado') - Number(a.estado === 'liberado'));
  return { lotes, bloqueo: (cfg as { valor: unknown } | null)?.valor === true, delPedido };
}
