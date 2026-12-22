import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { COLUMNAS_ANALISIS, COLUMNAS_ANALISIS_C0, ESTADOS_ANALISIS_VIGENTES, leerEstadoMercado, leerResumenMercado, SEMANAS_GRAFICO, type AnalisisMercado } from '@/lib/mercado';
import { consultarPermisos } from '@/lib/permisosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import VistaMercado from './VistaMercado';

export const dynamic = 'force-dynamic';

/** Precios → Mercado (M3): precios de importación en el Perú (SUNAT) frente a nuestra lista, y el análisis semanal de la IA. */
export default async function PaginaMercado({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Precios</h1><p>El mercado lo ven administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const edita = permisos.autorizaPrecios;
  const propone = permisos.esComercial && !edita;
  const semanas = SEMANAS_GRAFICO.includes(Number(sp.semanas) as (typeof SEMANAS_GRAFICO)[number]) ? Number(sp.semanas) : 8;
  const hoy = hoyLaPaz();

  const [{ data: resData, error: resError }, { data: estData }, { data: anData }, { data: cliData }, { count: porAprobar }] = await Promise.all([
    supabase.rpc('mercado_resumen', { p_semanas: semanas, p_todas: true }),
    supabase.rpc('estado_mercado'),
    supabase.from('mercado_analisis').select(COLUMNAS_ANALISIS).in('estado', [...ESTADOS_ANALISIS_VIGENTES])
      .order('semana_hasta', { ascending: false }).limit(8),
    supabase.from('clientes').select('nit_ruc'),
    edita
      ? supabase.from('precios_propuestas').select('id', { count: 'exact', head: true }).eq('estado', 'pendiente')
      : Promise.resolve({ count: 0 }),
  ]);
  const resumen = leerResumenMercado(resData);
  const estado = leerEstadoMercado(estData);
  const analisisTodos = (anData ?? []) as AnalisisMercado[];
  // Un análisis de prueba o reemplazado se ve solo con su enlace (para compararlo con el vigente).
  if (sp.analisis && /^[0-9a-f-]{36}$/.test(sp.analisis) && !analisisTodos.some((a) => a.id === sp.analisis)) {
    const { data: extra } = await supabase.from('mercado_analisis').select(COLUMNAS_ANALISIS).eq('id', sp.analisis).maybeSingle();
    if (extra) analisisTodos.push(extra as AnalisisMercado);
  }
  // Secciones por producto y costo (C0): aparte, para que la página siga si la migración aún no está aplicada.
  if (analisisTodos.length > 0) {
    const { data: c0 } = await supabase.from('mercado_analisis').select(COLUMNAS_ANALISIS_C0).in('id', analisisTodos.map((a) => a.id));
    const porId = new Map(((c0 ?? []) as Pick<AnalisisMercado, 'id' | 'productos' | 'costo_usd' | 'costo_completo'>[]).map((x) => [x.id, x]));
    for (const a of analisisTodos) {
      const x = porId.get(a.id);
      if (x) {
        a.productos = Array.isArray(x.productos) ? x.productos : [];
        a.costo_usd = x.costo_usd == null ? null : Number(x.costo_usd);
        a.costo_completo = x.costo_completo ?? null;
      }
    }
  }
  const revisores = [...new Set(analisisTodos.map((a) => a.revisado_por).filter(Boolean))] as string[];
  const { data: usData } = revisores.length ? await supabase.from('usuarios').select('id, nombre').in('id', revisores) : { data: [] };
  const nombres = Object.fromEntries(((usData ?? []) as { id: string; nombre: string | null }[]).map((u) => [u.id, u.nombre ?? '']));
  const rucsClientes = new Set(((cliData ?? []) as { nit_ruc: string | null }[]).map((c) => (c.nit_ruc ?? '').replace(/\D/g, '')).filter(Boolean));

  return (
    <>
    <AvisoLectura />
    <VistaMercado resumen={resumen} resError={resError ? detalleError(resError) : null} estado={estado} analisisTodos={analisisTodos} nombres={nombres}
      rucsClientes={rucsClientes} semanas={semanas} sp={sp} edita={edita} propone={propone} porAprobar={porAprobar ?? 0} hoy={hoy} />
    </>
  );
}
