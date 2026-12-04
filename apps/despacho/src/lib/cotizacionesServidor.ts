import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { opcionesPedido } from '@/lib/pedidosServidor';
import type { PrecioReferencia, ProductoCotizable } from '@/componentes/FormularioCotizacion';
import { hoyLaPaz } from '@/lib/cotizaciones';

/** Todo lo que necesita el formulario de cotización: clientes propios, productos con NANDINA y ficha, precios, T/C y configuración. */
export async function opcionesCotizacion() {
  const supabase = await crearClienteServidor();
  const [{ clientes, ubicaciones }, { data: prods }, { data: fichas }, { data: precios }, { data: tc }, { data: validez }, { data: recargo }, { data: siguiente }, { data: feriados }] =
    await Promise.all([
      opcionesPedido(),
      supabase.from('productos').select('id, nombre, codigo, presentacion, partida_arancelaria').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
      supabase.from('fichas_tecnicas').select('producto_id, version').eq('vigente', true),
      supabase.from('precios_referencia').select('producto_id, precio_lista, precio_piso, incoterm, vigente_desde, vigente_hasta')
        .lte('vigente_desde', hoyLaPaz()).or(`vigente_hasta.is.null,vigente_hasta.gte.${hoyLaPaz()}`),
      supabase.from('tipos_cambio').select('bs_por_usd').order('fecha', { ascending: false }).limit(1).maybeSingle(),
      supabase.rpc('config_comercial', { p_clave: 'cotizacion_validez_dias_habiles' }),
      supabase.rpc('config_comercial', { p_clave: 'recargo_recojo' }),
      supabase.rpc('siguiente_numero_proforma'),
      supabase.from('feriados').select('fecha').gte('fecha', new Date(Date.now() - 86400000).toISOString().slice(0, 10)),
    ]);
  const ficha = new Map(((fichas ?? []) as { producto_id: string; version: string }[]).map((f) => [f.producto_id, f.version]));
  const productos: ProductoCotizable[] = ((prods ?? []) as Omit<ProductoCotizable, 'ficha'>[]).map((p) => ({ ...p, ficha: ficha.get(p.id) ?? null }));
  // Precio vigente hoy por producto e Incoterm (clave «producto|INCOTERM»).
  const preciosPorProducto: Record<string, PrecioReferencia> = {};
  for (const p of (precios ?? []) as (PrecioReferencia & { producto_id: string })[]) preciosPorProducto[`${p.producto_id}|${p.incoterm}`] = p;
  const r = (recargo ?? {}) as { pct_semana?: number; tope_pct?: number };
  return {
    clientes: clientes.map((c) => ({ id: c.id, nombre: c.razon_social })),
    lugares: ubicaciones.map((u) => ({ id: u.id, nombre: `${u.nombre}${u.ciudad && u.ciudad !== u.nombre ? ` (${u.ciudad})` : ''} · ${u.pais}` })),
    productos,
    precios: preciosPorProducto,
    tipoCambio: tc ? Number((tc as { bs_por_usd: number }).bs_por_usd) : null,
    validez: Number(validez ?? 2) || 2,
    recargo: { pct_semana: Number(r.pct_semana ?? 1), tope_pct: Number(r.tope_pct ?? 10) },
    siguienteNumero: (siguiente as string | null) ?? '—',
    feriados: ((feriados ?? []) as { fecha: string }[]).map((f) => f.fecha),
  };
}
