import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { COLUMNAS_PROPUESTA, type PrecioRef, type PropuestaPrecio } from '@/lib/precios';
import { leerEstado } from '@/lib/tipoCambio';
import { leerEstadoMercado } from '@/lib/mercado';
import { leerPisoFrenteCosto } from '@/lib/costoCierre';
import VistaPrecios, { type Lugar, type Producto } from './VistaPrecios';

export const dynamic = 'force-dynamic';

/** Módulo Precios: lista y piso por producto, Incoterm y lugar, vencimientos, carga con vigencia, historial y propuestas del comercial. */
export default async function PaginaPrecios({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Precios</h1><p>La lista de precios solo la ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const edita = permisos.autorizaPrecios;
  const hoy = hoyLaPaz();

  const [{ data: prodData, error: errorProductos }, { data: precData, error: errorPrecios }, { data: tcData }, { data: propData }, { data: mercadoData }, { data: ubiData }] = await Promise.all([
    completas((d, h) => supabase.from('productos').select('id, nombre, presentacion').eq('activo', true).eq('tipo_material', 'terminado').order('nombre').order('id').range(d, h)),
    completas((d, h) => supabase.from('precios_referencia')
      .select('id, producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_en, creado_por').order('id').range(d, h)),
    // Tipo de cambio del día (módulo Tipo de cambio, lectura automática del BCB).
    supabase.rpc('estado_tipo_cambio'),
    // Fase 2: si la migración de propuestas todavía no está aplicada, la consulta falla y la pantalla sigue sin propuestas.
    supabase.from('precios_propuestas').select(COLUMNAS_PROPUESTA).order('propuesto_en', { ascending: false }).limit(500),
    // Mercado M1: estado de la lectura semanal de la SUNAT (sin la migración, falla y no hay aviso).
    supabase.rpc('estado_mercado'),
    // M4a: el precio es por Incoterm y lugar de entrega.
    supabase.from('ubicaciones').select('id, nombre, ciudad, pais, tipo, activo').order('nombre'),
  ]);
  const error = errorPrecios ?? errorProductos;
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Precios</h1><div className="mensaje-error">No se pudo leer la lista de precios: {detalleError(error)}</div></section></>;
  }
  const productos = (prodData ?? []) as Producto[];
  const lugares = (ubiData ?? []) as Lugar[];
  const precios = (precData ?? []) as PrecioRef[];
  const propuestas = ((propData ?? []) as PropuestaPrecio[]).map((x) => ({
    ...x,
    precio_lista: x.precio_lista != null ? Number(x.precio_lista) : null,
    precio_piso: x.precio_piso != null ? Number(x.precio_piso) : null,
  }));
  // Quién cargó cada precio y quién propuso o respondió (para el historial).
  const ids = [...new Set([...precios.map((p) => p.creado_por), ...propuestas.flatMap((x) => [x.propuesto_por, x.resuelto_por])].filter(Boolean))] as string[];
  const { data: usData } = ids.length ? await supabase.from('usuarios').select('id, nombre').in('id', ids) : { data: [] };
  const nombres = Object.fromEntries(((usData ?? []) as { id: string; nombre: string | null }[]).map((u) => [u.id, u.nombre ?? '']));
  // Etapa 2B · Piso FCA en planta frente al último costo de cierre aprobado (solo administración y gerencia).
  // Sin la migración o sin permiso: sin aviso.
  const pisoCosto = permisos.veCostoPlanta
    ? (((await supabase.rpc('piso_frente_costo')).data ?? []) as Record<string, unknown>[]).map(leerPisoFrenteCosto)
    : [];
  const tc = leerEstado(tcData);
  const mercado = leerEstadoMercado(mercadoData);

  return (
    <>
    <AvisoLectura />
    <VistaPrecios productos={productos} lugares={lugares} precios={precios} propuestas={propuestas} nombres={nombres} tc={tc} mercado={mercado} edita={edita}
      propone={permisos.esComercial && !edita} esAdmin={permisos.esAdmin} veCostos={permisos.veCostos} veCostoPlanta={permisos.veCostoPlanta} pisoCosto={pisoCosto} hoy={hoy} sp={sp} />
    </>
  );
}
