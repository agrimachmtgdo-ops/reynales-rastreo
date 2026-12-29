import 'server-only';
import { leerUltimosSacos } from './ultimoSacoServidor';
import { leerContadoRechazados } from './contadoImpagoServidor';
import type { ContadoRechazado } from './contadoImpago';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { ordenarFefo } from '@/lib/lotesProducidos';
import { lotesObjetados } from '@/lib/calidadSalidasServidor';
import type { LotePorCargar } from '@/lib/calidadSalidas';
import type { LoteDisponible } from '@/componentes/CargarDesdeInventario';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

/** Lo libre y lo reservado para el pedido de ese camión. Si la consulta falla no se inventa: el reparto automático se queda sin saldo. */
export async function libresParaCargar(supabase: Cliente, asignacionId: string): Promise<(lote: string) => { libre_kg: number; propio_kg: number }> {
  const { data } = await supabase.rpc('exi_para_cargar', { p_asignacion: asignacionId });
  const por = new Map(((data ?? []) as { lote_id: string; libre_kg: number; propio_kg: number }[]).map((x) => [x.lote_id, x]));
  return (lote) => ({ libre_kg: Number(por.get(lote)?.libre_kg ?? 0), propio_kg: Number(por.get(lote)?.propio_kg ?? 0) });
}

/**
 * Lotes con saldo para cargar, primero el que vence antes (B3). Trae los de todos los productos para poder
 * elegir primero el producto; `delPedido` marca el producto de la misión y, si es un producto base, sus variantes
 * (Plan de producción P0: Soya en grano → C-1, C-2, C-3).
 */
export async function cargarDisponibles(supabase: Cliente, productoId: string | null, asignacionId: string): Promise<{ lotes: LoteDisponible[]; bloqueo: boolean; delPedido: string[]; calidad: LotePorCargar[] | null; ultimos: Record<string, number> | null; contado: ContadoRechazado | undefined }> {
  const { data: variantes } = productoId
    ? await supabase.from('productos').select('id').eq('producto_base_id', productoId)
    : { data: [] as { id: string }[] };
  const consulta = supabase.from('lotes_producidos')
    .select('id, producto_id, codigo, fecha_produccion, vence, presentacion, estado, saldo_unidades, saldo_kg, nave, producto:productos(nombre)')
    .eq('clase', 'terminado').gt('saldo_kg', 0).limit(500);
  const delPedido = productoId ? [productoId, ...(variantes ?? []).map((v) => v.id)] : [];
  const [{ data }, { data: cfg }, libres, calidad, ultimos, contado] = await Promise.all([
    consulta,
    supabase.from('configuracion').select('valor').eq('clave', 'lotes_bloquear_no_liberado').maybeSingle(),
    libresParaCargar(supabase, asignacionId),
    // Qué objeta Calidad de cada lote, qué falta y si tiene excepción para este camión.
    lotesObjetados(supabase, { asignacion: asignacionId }),
    leerUltimosSacos(supabase),
    // Venta al contado de este camión con el cobro rechazado: no se le suma carga.
    leerContadoRechazados(supabase),
  ]);
  const lotes = ordenarFefo(((data ?? []) as unknown as (LoteDisponible & { producto: { nombre: string } | null })[])
    .map((l) => ({ ...l, producto_nombre: l.producto?.nombre ?? '', ...libres(l.id) })));
  // Liberados primero; dentro de cada grupo, por vencimiento.
  lotes.sort((a, b) => Number(b.estado === 'liberado') - Number(a.estado === 'liberado'));
  return { lotes, bloqueo: (cfg as { valor: unknown } | null)?.valor === true, delPedido, calidad, ultimos, contado: contado.find((c) => c.camiones?.includes(asignacionId)) };
}
