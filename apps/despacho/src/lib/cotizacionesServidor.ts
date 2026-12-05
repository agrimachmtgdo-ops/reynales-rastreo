import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { opcionesPedido } from '@/lib/pedidosServidor';
import type { PrecioReferencia, ProductoCotizable } from '@/componentes/FormularioCotizacion';
import { hoyLaPaz } from '@/lib/cotizaciones';

/** Todo lo que necesita el formulario de cotización: clientes propios, productos con NANDINA y ficha, precios, T/C y configuración. */
export async function opcionesCotizacion() {
  const supabase = await crearClienteServidor();
  const [{ clientes, ubicaciones }, { data: prods }, { data: fichas }, { data: precios }, { data: tc }, { data: validez }, { data: recargo }, { data: siguiente }, { data: feriados },
    { data: contactos }, { data: tipos }, { data: exportador }] =
    await Promise.all([
      opcionesPedido(),
      supabase.from('productos').select('id, nombre, codigo, presentacion, partida_arancelaria').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
      supabase.from('fichas_tecnicas').select('producto_id, version').eq('vigente', true),
      supabase.from('precios_referencia').select('producto_id, precio_lista, precio_piso, incoterm, lugar_id, vigente_desde, vigente_hasta')
        .lte('vigente_desde', hoyLaPaz()).or(`vigente_hasta.is.null,vigente_hasta.gte.${hoyLaPaz()}`),
      // Valor vigente HOY (la lectura del BCB de la noche ya trae el de mañana).
      supabase.rpc('tipo_cambio_del_dia', { p_fecha: hoyLaPaz() }),
      supabase.rpc('config_comercial', { p_clave: 'cotizacion_validez_dias_habiles' }),
      supabase.rpc('config_comercial', { p_clave: 'recargo_recojo' }),
      supabase.rpc('siguiente_numero_proforma'),
      supabase.from('feriados').select('fecha').gte('fecha', new Date(Date.now() - 86400000).toISOString().slice(0, 10)),
      supabase.from('clientes').select('id, contacto'),
      supabase.from('ubicaciones').select('id, tipo, ciudad').eq('activo', true),
      supabase.rpc('config_comercial', { p_clave: 'exportador' }),
    ]);
  const contacto = new Map(((contactos ?? []) as { id: string; contacto: string | null }[]).map((c) => [c.id, c.contacto]));
  // En EXW y FCA la entrega es en planta: se propone la fábrica de la ciudad del exportador (Yacuiba), o la primera fábrica.
  const ciudad = ((exportador ?? {}) as Record<string, string>).lugar_emision?.trim().toLowerCase();
  const fabricas = ((tipos ?? []) as { id: string; tipo: string; ciudad: string | null }[]).filter((u) => u.tipo === 'fabrica');
  const plantaId = (fabricas.find((u) => ciudad && u.ciudad?.trim().toLowerCase() === ciudad) ?? fabricas[0])?.id ?? null;
  const ficha = new Map(((fichas ?? []) as { producto_id: string; version: string }[]).map((f) => [f.producto_id, f.version]));
  const productos: ProductoCotizable[] = ((prods ?? []) as Omit<ProductoCotizable, 'ficha'>[]).map((p) => ({ ...p, ficha: ficha.get(p.id) ?? null }));
  // Precio vigente hoy por producto, Incoterm y lugar de entrega (clave «producto|INCOTERM|lugar»).
  const preciosPorProducto: Record<string, PrecioReferencia> = {};
  for (const p of (precios ?? []) as (PrecioReferencia & { producto_id: string; lugar_id: string | null })[]) {
    preciosPorProducto[`${p.producto_id}|${p.incoterm}|${p.lugar_id ?? ''}`] = p;
  }
  const r = (recargo ?? {}) as { pct_semana?: number; tope_pct?: number };
  return {
    clientes: clientes.map((c) => ({ id: c.id, nombre: c.razon_social, contacto: contacto.get(c.id) ?? null })),
    plantaId,
    lugares: ubicaciones.map((u) => ({ id: u.id, nombre: `${u.nombre}${u.ciudad && u.ciudad !== u.nombre ? ` (${u.ciudad})` : ''} · ${u.pais}` })),
    productos,
    precios: preciosPorProducto,
    tipoCambio: Number(tc) > 0 ? Number(tc) : null,
    validez: Number(validez ?? 2) || 2,
    recargo: { pct_semana: Number(r.pct_semana ?? 1), tope_pct: Number(r.tope_pct ?? 10) },
    siguienteNumero: (siguiente as string | null) ?? '—',
    feriados: ((feriados ?? []) as { fecha: string }[]).map((f) => f.fecha),
  };
}
