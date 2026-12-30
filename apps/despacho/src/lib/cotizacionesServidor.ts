import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { completas } from '@/lib/paginar';
import { opcionesPedido } from '@/lib/pedidosServidor';
import type { ContactoCotizable, PrecioReferencia, ProductoCotizable } from '@/componentes/FormularioCotizacion';
import { direccionConCiudad, hoyLaPaz } from '@/lib/cotizaciones';

type ClienteServidor = Awaited<ReturnType<typeof crearClienteServidor>>;

/**
 * C1 · Tipo de cambio con el que se emite una cotización: el mismo criterio que emitir_cotizacion y
 * fijar_emision_cotizacion en la base (la fila de tipos_cambio con fecha hasta hoy). Sin fila, null: en Bs no se
 * puede emitir. No se usa tipo_cambio_del_dia, que nunca devuelve vacío (cae al primero cargado o a 6,96).
 */
export async function tipoCambioParaEmitir(supabase: ClienteServidor, fecha = hoyLaPaz()): Promise<number | null> {
  const { data } = await supabase.from('tipos_cambio').select('bs_por_usd').lte('fecha', fecha)
    .order('fecha', { ascending: false }).limit(1).maybeSingle();
  const tc = Number((data as { bs_por_usd: number | string } | null)?.bs_por_usd);
  return tc > 0 ? tc : null;
}

/** Todo lo que necesita el formulario de cotización: clientes propios, productos con NANDINA y ficha, precios, T/C y configuración. */
export async function opcionesCotizacion() {
  const supabase = await crearClienteServidor();
  const [{ clientes, ubicaciones }, { data: prods }, { data: fichas }, { data: precios }, { data: tc }, { data: validez }, { data: recargo }, { data: siguiente }, { data: feriados },
    { data: contactos }, { data: tipos }, { data: lista }, { data: equipo }, { data: claims }] =
    await Promise.all([
      opcionesPedido(),
      supabase.from('productos').select('id, nombre, codigo, presentacion, partida_arancelaria').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
      supabase.from('fichas_tecnicas').select('producto_id, version').eq('vigente', true),
      completas((d, h) => supabase.from('precios_referencia').select('producto_id, precio_lista, precio_piso, incoterm, lugar_id, vigente_desde, vigente_hasta')
        .lte('vigente_desde', hoyLaPaz()).or(`vigente_hasta.is.null,vigente_hasta.gte.${hoyLaPaz()}`).order('id').range(d, h)),
      // Valor vigente HOY con el mismo criterio que la base al emitir (la lectura del BCB de la noche ya trae el de mañana).
      tipoCambioParaEmitir(supabase).then((tc) => ({ data: tc })),
      supabase.rpc('config_comercial', { p_clave: 'cotizacion_validez_dias_habiles' }),
      supabase.rpc('config_comercial', { p_clave: 'recargo_recojo' }),
      supabase.rpc('siguiente_numero_proforma'),
      supabase.from('feriados').select('fecha').gte('fecha', new Date(Date.now() - 86400000).toISOString().slice(0, 10)),
      // Ficha con ciudad: «*» trae la ciudad si la base ya tiene la columna (sin ella, la consulta no falla).
      supabase.from('clientes').select('*'),
      supabase.from('ubicaciones').select('id, tipo, ciudad').eq('activo', true),
      // F8 · Contactos de cada cliente (para elegirlos de la lista) y quién puede aprobar.
      supabase.from('clientes_contactos').select('id, cliente_id, nombre, cargo, puede_aprobar').order('principal', { ascending: false }).order('nombre'),
      // F7 · Equipo comercial para el responsable del seguimiento, y el usuario actual (responsable sugerido).
      supabase.rpc('wa_equipo'),
      supabase.auth.getClaims(),
    ]);
  const contacto = new Map(((contactos ?? []) as { id: string; contacto: string | null }[]).map((c) => [c.id, c.contacto]));
  const direccion = new Map(((contactos ?? []) as { id: string; direccion: string | null; ciudad?: string | null }[]).map((c) => [c.id, direccionConCiudad(c.direccion, c.ciudad)]));
  const tipoDe = new Map(((tipos ?? []) as { id: string; tipo: string }[]).map((u) => [u.id, u.tipo]));
  const ficha = new Map(((fichas ?? []) as { producto_id: string; version: string }[]).map((f) => [f.producto_id, f.version]));
  const productos: ProductoCotizable[] = ((prods ?? []) as Omit<ProductoCotizable, 'ficha'>[]).map((p) => ({ ...p, ficha: ficha.get(p.id) ?? null }));
  // Precio vigente hoy por producto, Incoterm y lugar de entrega (clave «producto|INCOTERM|lugar»).
  const preciosPorProducto: Record<string, PrecioReferencia> = {};
  for (const p of (precios ?? []) as (PrecioReferencia & { producto_id: string; lugar_id: string | null })[]) {
    preciosPorProducto[`${p.producto_id}|${p.incoterm}|${p.lugar_id ?? ''}`] = p;
  }
  const r = (recargo ?? {}) as { pct_semana?: number; tope_pct?: number };
  return {
    clientes: clientes.map((c) => ({ id: c.id, nombre: c.razon_social, contacto: contacto.get(c.id) ?? null, direccion: direccion.get(c.id) ?? null })),
    lugares: ubicaciones.map((u) => ({ id: u.id, tipo: tipoDe.get(u.id) ?? null, pais: u.pais, nombre: `${u.nombre}${u.ciudad && u.ciudad !== u.nombre ? ` (${u.ciudad})` : ''} · ${u.pais}` })),
    productos,
    precios: preciosPorProducto,
    tipoCambio: tc,
    validez: Number(validez ?? 2) || 2,
    recargo: { pct_semana: Number(r.pct_semana ?? 1), tope_pct: Number(r.tope_pct ?? 10) },
    siguienteNumero: (siguiente as string | null) ?? '—',
    feriados: ((feriados ?? []) as { fecha: string }[]).map((f) => f.fecha),
    contactos: ((lista ?? []) as ContactoCotizable[]),
    equipo: ((equipo ?? []) as { id: string; nombre: string }[]).map((m) => ({ id: m.id, nombre: m.nombre })),
    usuarioActual: (claims?.claims.sub as string | undefined) ?? null,
  };
}
