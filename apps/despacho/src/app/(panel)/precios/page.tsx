import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import type { PrecioRef } from '@/lib/precios';
import VistaPrecios, { type Producto } from './VistaPrecios';

export const dynamic = 'force-dynamic';

/** Módulo Precios (fase 1): lista y piso por producto e Incoterm, vencimientos, carga con vigencia e historial. */
export default async function PaginaPrecios({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <section className="tarjeta"><h1>Precios</h1><p>La lista de precios solo la ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section>;
  }
  const edita = permisos.autorizaPrecios;
  const hoy = hoyLaPaz();

  const [{ data: prodData }, { data: precData, error }, { data: tcData }] = await Promise.all([
    supabase.from('productos').select('id, nombre, presentacion').eq('activo', true).eq('tipo_material', 'terminado').order('nombre'),
    supabase.from('precios_referencia')
      .select('id, producto_id, incoterm, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_en, creado_por'),
    // El tipo de cambio sale de la tabla diaria que ya existe (Reportes → Costos); la ven quienes ven costos.
    permisos.veCostos
      ? supabase.from('tipos_cambio').select('fecha, bs_por_usd').order('fecha', { ascending: false }).limit(1)
      : Promise.resolve({ data: null }),
  ]);
  if (error) {
    return <section className="tarjeta"><h1>Precios</h1><div className="mensaje-error">No se pudo leer la lista de precios: {error.message}</div></section>;
  }
  const productos = (prodData ?? []) as Producto[];
  const precios = (precData ?? []) as PrecioRef[];
  // Quién cargó cada precio (para el historial).
  const ids = [...new Set(precios.map((p) => p.creado_por).filter(Boolean))] as string[];
  const { data: usData } = ids.length ? await supabase.from('usuarios').select('id, nombre').in('id', ids) : { data: [] };
  const nombres = Object.fromEntries(((usData ?? []) as { id: string; nombre: string | null }[]).map((u) => [u.id, u.nombre ?? '']));
  const tc = ((tcData ?? []) as { fecha: string; bs_por_usd: number }[])[0] ?? null;

  return <VistaPrecios productos={productos} precios={precios} nombres={nombres} tc={tc} edita={edita} veCostos={permisos.veCostos} hoy={hoy} sp={sp} />;
}
