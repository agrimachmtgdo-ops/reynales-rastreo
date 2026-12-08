import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { BLOQUE, salidasDeTramo } from './salidasServidor';
import { datosDelMes, type CumplimientoServicio, type DatosServicio, type EntregaServicio, type Tramo, type ViajeServicio } from './evaluacion';
import type { FilaReporte } from './reportes';
import { periodoMes } from './tendencia';

type Uno<T> = T | T[] | null;
const uno = <T,>(x: Uno<T>): T | null => (Array.isArray(x) ? x[0] ?? null : x);
const amable = (m: string) => (m.includes('Could not find the function') ? 'falta aplicar una migración de reportes en Supabase.' : m);

/** Lo pedido y presentado en fábrica por transportista (reporte_transportistas). */
async function cargarCumplimientoServicio(desde: string, hasta: string): Promise<{ lista: CumplimientoServicio[]; error?: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('reporte_transportistas', { p_desde: desde, p_hasta: hasta });
  if (error) return { lista: [], error: amable(error.message) };
  const d = (data ?? {}) as { transportistas?: CumplimientoServicio[] };
  return {
    lista: (d.transportistas ?? []).map((t) => ({
      ...t, asignados: Number(t.asignados) || 0, llegaron: Number(t.llegaron) || 0, con_hora: Number(t.con_hora) || 0,
      puntuales: Number(t.puntuales) || 0, ausencias: Number(t.ausencias) || 0,
    })),
  };
}

/**
 * Viajes (por fecha de salida) y entregas (por fecha de entrega) de un período, con inspecciones,
 * señal y prueba de entrega. Lee con las reglas de acceso del personal: almacén también puede.
 */
async function cargarViajesYEntregas(desde: string, hasta: string): Promise<{ viajes: ViajeServicio[]; entregas: EntregaServicio[]; error?: string }> {
  const supabase = await crearClienteServidor();
  const vacio = { viajes: [], entregas: [] };
  const [s1, s2, rep, conf] = await Promise.all([
    salidasDeTramo(supabase, desde, hasta, 1),
    salidasDeTramo(supabase, desde, hasta, 2),
    supabase.rpc('reporte_entregas', { p_desde: desde, p_hasta: hasta, p_cliente: null, p_pais: null, p_transportista: null }),
    supabase.from('configuracion').select('valor').eq('clave', 'entrega_tolerancia_pct').maybeSingle(),
  ]);
  const error = s1.error ?? s2.error ?? (rep.error ? amable(rep.error.message) : undefined);
  if (error) return { ...vacio, error };
  const tolerancia = Number(conf.data?.valor ?? 0.5);

  // Viajes: camiones que salieron en el período, con sus inspecciones (tramo 1).
  const salida = new Map([...s1.salidas, ...s2.salidas]);
  const ids = [...salida.keys()];
  const viajes: ViajeServicio[] = [];
  for (let i = 0; i < ids.length; i += BLOQUE) {
    const bloque = ids.slice(i, i + BLOQUE);
    const [asig, insp] = await Promise.all([
      supabase.from('asignaciones')
        .select('id, tramo, mision_id, transportista_id, etapa, vehiculo:vehiculos(placa), transportista:transportistas(razon_social), mision:misiones(codigo)')
        .in('id', bloque).neq('etapa', 'cancelado'),
      supabase.from('inspecciones_camion').select('asignacion_id, resultado, motivo, realizada_en').in('asignacion_id', bloque).order('realizada_en'),
    ]);
    const e = asig.error ?? insp.error;
    if (e) return { ...vacio, error: e.message };
    const inspDe = new Map<string, { resultado: string; motivo: string | null }[]>();
    for (const x of (insp.data ?? []) as { asignacion_id: string; resultado: string; motivo: string | null }[]) {
      inspDe.set(x.asignacion_id, [...(inspDe.get(x.asignacion_id) ?? []), x]);
    }
    type Fila = { id: string; tramo: number | null; mision_id: string; transportista_id: string; vehiculo: Uno<{ placa: string }>; transportista: Uno<{ razon_social: string }>; mision: Uno<{ codigo: string }> };
    for (const a of (asig.data ?? []) as unknown as Fila[]) {
      const tramo: Tramo = (a.tramo ?? 1) > 1 ? 2 : 1;
      const lista = tramo === 1 ? inspDe.get(a.id) ?? [] : [];
      const rechazo = lista.find((x) => x.resultado === 'rechazado');
      viajes.push({
        id: a.id, tramo, transportista_id: a.transportista_id, transportista: uno(a.transportista)?.razon_social ?? '—',
        salida: salida.get(a.id)!, mision_id: a.mision_id, mision: uno(a.mision)?.codigo ?? '—', placa: uno(a.vehiculo)?.placa ?? '—',
        inspeccionado: lista.length > 0, rechazado: !!rechazo, motivo_rechazo: rechazo?.motivo ?? null,
      });
    }
  }

  // Entregas: camiones de las misiones entregadas en el período, con su señal y su prueba de entrega.
  const filas = (rep.data ?? []) as FilaReporte[];
  const base = filas.flatMap((f) => f.camiones.map((c) => ({ f, c })));
  const pruebaDe = new Map<string, { novedad: string; kg_despachados: number | null; kg_recibidos: number }>();
  const idsEntrega = base.map((x) => x.c.id);
  for (let i = 0; i < idsEntrega.length; i += BLOQUE) {
    const { data, error: e } = await supabase.from('pruebas_entrega').select('asignacion_id, novedad, kg_despachados, kg_recibidos').in('asignacion_id', idsEntrega.slice(i, i + BLOQUE));
    // Sin la prueba de entrega (migración sin aplicar), el indicador queda sin medir; otro error se muestra (R1, QA-R8).
    if (e && /pruebas_entrega/.test(e.message)) break;
    if (e) return { ...vacio, error: e.message };
    for (const p of (data ?? []) as { asignacion_id: string; novedad: string; kg_despachados: number | null; kg_recibidos: number }[]) pruebaDe.set(p.asignacion_id, p);
  }
  const entregas: EntregaServicio[] = base.map(({ f, c }) => {
    const p = pruebaDe.get(c.id);
    const desp = Number(p?.kg_despachados ?? 0);
    const falta = p ? desp - Number(p.kg_recibidos) : 0;
    const conNovedad = !!p && (p.novedad !== 'sin_novedad' || (desp > 0 && falta > 0 && (falta / desp) * 100 > tolerancia));
    return {
      id: c.id, tramo: (Number(c.tramo) || 1) > 1 ? 2 : 1, transportista_id: c.transportista_id, transportista: c.transportista,
      entrega: f.entrega, mision_id: f.id, mision: f.codigo, placa: c.placa,
      minutos_viaje: c.minutos_viaje == null ? null : Number(c.minutos_viaje),
      minutos_sin_senal: c.minutos_sin_senal == null ? null : Number(c.minutos_sin_senal),
      prueba: p ? (conNovedad ? 'con_novedad' : 'sin_novedad') : null,
      novedad: p ? (p.novedad === 'sin_novedad' && conNovedad ? 'faltante' : p.novedad) : null,
    };
  });
  return { viajes, entregas };
}

/** Todo lo que pide el puntaje de servicio de un período. */
export async function cargarServicio(desde: string, hasta: string): Promise<{ datos: DatosServicio; error?: string }> {
  const [c, v] = await Promise.all([cargarCumplimientoServicio(desde, hasta), cargarViajesYEntregas(desde, hasta)]);
  return { datos: { cumplimiento: c.lista, viajes: v.viajes, entregas: v.entregas }, error: v.error ?? c.error };
}

/** Datos de servicio de varios meses (AAAA-MM), uno por mes, para la tendencia. */
export async function cargarServicioPorMes(meses: string[]): Promise<{ porMes: Map<string, DatosServicio>; error?: string }> {
  const periodos = meses.map((m) => ({ mes: m, ...periodoMes(m) }));
  const [crudo, ...cumplimientos] = await Promise.all([
    cargarViajesYEntregas(periodos[0]!.desde, periodos[periodos.length - 1]!.hasta),
    ...periodos.map((p) => cargarCumplimientoServicio(p.desde, p.hasta)),
  ]);
  const porMes = new Map(periodos.map((p, i) => [p.mes, datosDelMes(crudo, cumplimientos[i]!.lista, p.mes)]));
  return { porMes, error: crudo.error ?? cumplimientos.find((c) => c.error)?.error };
}
