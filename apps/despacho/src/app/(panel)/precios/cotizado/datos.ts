import { detalleError } from '@/lib/errores';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { nombresComerciales } from '@/lib/pedidosServidor';
import { hoyLaPaz, normalizarLineas, precioNeto } from '@/lib/cotizaciones';
import { completas, exactamenteTodas } from '@/lib/paginar';
import { cotizadoFrenteALista, type GrupoCotizado, type LineaCotizada, type PrecioRef } from '@/lib/precios';

export interface DatosCotizado {
  mes: string;
  total: GrupoCotizado | null;
  /** USD cotizados (neto × toneladas). */
  usd: number;
  porProducto: (GrupoCotizado & { nombre: string })[];
  porComercial: (GrupoCotizado & { nombre: string })[];
  /** Cotizaciones en bolivianos del mes (no se comparan con la lista en USD). */
  enBolivianos: number;
  soloPropias: boolean;
}

type Fila = { id: string; estado: string; incoterm: string; lugar_id: string | null; moneda: string; comercial_id: string | null; emitida_en: string; lineas: unknown[] };

/** «2026-11» válido o el mes actual (La Paz). */
export const mesValido = (m: string | undefined) => (m && /^\d{4}-(0[1-9]|1[0-2])$/.test(m) ? m : hoyLaPaz().slice(0, 7));
const mesSiguiente = (m: string) => {
  const [a, mm] = m.split('-').map(Number) as [number, number];
  return mm === 12 ? `${a + 1}-01` : `${a}-${String(mm + 1).padStart(2, '0')}`;
};
const diaLaPaz = (t: string) => new Date(t).toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

/**
 * Cotizaciones emitidas en el mes (sin borradores ni versiones reemplazadas) frente a la lista vigente el día de emisión.
 * El comercial ve solo las suyas. Devuelve null si el usuario no ve precios. Se leen todas, en páginas; si una falla, se dice
 * y no se muestra un reporte incompleto. `exacta`: para un archivo.
 */
export async function leerCotizado(mesPedido: string | undefined, exacta = false): Promise<DatosCotizado | { error: string } | null> {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) return null;
  const mes = mesValido(mesPedido);
  const soloPropias = permisos.soloClientesPropios || (permisos.esComercial && !permisos.autorizaPrecios);
  // La Paz es UTC−4 todo el año: el mes local empieza a las 04:00 UTC del día 1.
  const comercial = soloPropias ? (await supabase.auth.getUser()).data.user?.id ?? '00000000-0000-0000-0000-000000000000' : null;
  const elegir = (columnas: string, conteo?: { count: 'exact'; head: true }) => {
    const c = supabase.from('cotizaciones').select(columnas, conteo)
      .gte('emitida_en', `${mes}-01T04:00:00Z`).lt('emitida_en', `${mesSiguiente(mes)}-01T04:00:00Z`)
      .not('estado', 'in', '(borrador,reemplazada)');
    return comercial ? c.eq('comercial_id', comercial) : c;
  };
  const leer = (d: number, h: number) => elegir('id, estado, incoterm, lugar_id, moneda, comercial_id, emitida_en, lineas:cotizacion_lineas(id, orden, producto_id, presentacion, toneladas, tolerancia_pct, precio_base, precio_piso, ficha_id, pedido_id, descuentos:cotizacion_descuentos(concepto, tipo, valor, orden))')
    .order('emitida_en').order('id').range(d, h).returns<Fila[]>();
  const [{ filas, error }, { data: prec, error: errorPrecios }, { data: prods, error: errorProductos }, comerciales] = await Promise.all([
    exacta ? exactamenteTodas(leer, () => elegir('id', { count: 'exact', head: true })) : completas(leer).then((r) => ({ filas: r.data ?? [], error: r.error ? detalleError(r.error) : undefined })),
    completas((d, h) => supabase.from('precios_referencia').select('id, producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_en, creado_por').order('id').range(d, h)),
    completas((d, h) => supabase.from('productos').select('id, nombre').order('id').range(d, h)),
    nombresComerciales(),
  ]);
  const falla = error ?? (errorPrecios ? detalleError(errorPrecios) : errorProductos ? detalleError(errorProductos) : null);
  if (falla) return { error: falla };
  const precios = (prec ?? []) as PrecioRef[];
  const nombreProd = new Map(((prods ?? []) as { id: string; nombre: string }[]).map((p) => [p.id, p.nombre]));
  const lineas: LineaCotizada[] = filas.filter((c) => c.moneda === 'USD').flatMap((c) => normalizarLineas(c.lineas).map((l) => ({
    cotizacion_id: c.id, comercial_id: c.comercial_id, aprobada: c.estado === 'aprobada', incoterm: c.incoterm, lugar_id: c.lugar_id,
    fecha: diaLaPaz(c.emitida_en), producto_id: l.producto_id, toneladas: l.toneladas,
    neto: precioNeto(l.precio_base, l.descuentos), piso: l.precio_piso,
  })));
  const total = cotizadoFrenteALista(lineas, precios, () => 'total')[0] ?? null;
  return {
    mes,
    total,
    usd: lineas.reduce((t, l) => t + l.neto * l.toneladas, 0),
    porProducto: cotizadoFrenteALista(lineas, precios, (l) => `${l.producto_id}|${l.incoterm}`)
      .map((g) => { const [p, i] = g.clave.split('|'); return { ...g, nombre: `${nombreProd.get(p!) ?? 'Producto'} · ${i}` }; })
      .sort((a, b) => b.toneladas - a.toneladas),
    porComercial: cotizadoFrenteALista(lineas, precios, (l) => l.comercial_id ?? '')
      .map((g) => ({ ...g, nombre: g.clave ? comerciales.get(g.clave) ?? 'Comercial' : 'Sin comercial' }))
      .sort((a, b) => b.cotizaciones - a.cotizaciones),
    enBolivianos: filas.filter((c) => c.moneda !== 'USD').length,
    soloPropias,
  };
}
