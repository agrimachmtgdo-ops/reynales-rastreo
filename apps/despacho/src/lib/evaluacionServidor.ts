import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { BLOQUE, salidasDeTramo } from './salidasServidor';
import {
  datosDelMes, MOTIVOS_INCIDENCIA, responsableSugerido,
  type Control, type CumplimientoServicio, type DatosServicio, type Responsable, type Tramo, type ViajeServicio,
} from './evaluacion';
import type { FilaReporte } from './reportes';
import { periodoMes } from './tendencia';

type Uno<T> = T | T[] | null;
const uno = <T,>(x: Uno<T>): T | null => (Array.isArray(x) ? x[0] ?? null : x);
const amable = (m: string) => (m.includes('Could not find the function') ? 'falta aplicar una migración de reportes en Supabase.' : m);
/** Tabla o columna que aún no existe (migración sin aplicar): el dato queda sin medir, sin error. */
const falta = (m: string) => /does not exist|Could not find|schema cache/i.test(m);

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

type Prueba = { asignacion_id: string; novedad: string; kg_esperados: number | null; kg_recibidos: number | null; precinto_estado: string | null };

/**
 * Viajes de un período (por fecha de salida, tramo 1 desde fábrica y tramo 2 desde el transbordo) con
 * todo lo que mide el puntaje: inspección, llegada al final del tramo frente a lo estimado al salir,
 * bloqueos, señal, control de lo recibido con su responsable, e incidencias.
 */
async function cargarViajesServicio(desde: string, hasta: string): Promise<{ viajes: ViajeServicio[]; error?: string }> {
  const supabase = await crearClienteServidor();
  const [s1, s2, rep, conf] = await Promise.all([
    salidasDeTramo(supabase, desde, hasta, 1),
    salidasDeTramo(supabase, desde, hasta, 2),
    supabase.rpc('reporte_entregas', { p_desde: desde, p_hasta: hasta, p_cliente: null, p_pais: null, p_transportista: null }),
    supabase.from('configuracion').select('valor').eq('clave', 'entrega_tolerancia_pct').maybeSingle(),
  ]);
  const error = s1.error ?? s2.error ?? (rep.error ? amable(rep.error.message) : undefined);
  if (error) return { viajes: [], error };
  const tolerancia = Number(conf.data?.valor ?? 0.5);
  // Señal y fin del viaje de cada camión de las misiones entregadas (misma regla que Operación).
  const senal = new Map(((rep.data ?? []) as FilaReporte[]).flatMap((f) => f.camiones.map((c) => [c.id, c] as const)));

  const salida = new Map([...s1.salidas, ...s2.salidas]);
  const ids = [...salida.keys()];
  const viajes: ViajeServicio[] = [];
  for (let i = 0; i < ids.length; i += BLOQUE) {
    const bloque = ids.slice(i, i + BLOQUE);
    const [asig, insp, pe, rt, resp, inc, bloq] = await Promise.all([
      supabase.from('asignaciones')
        .select('id, tramo, mision_id, transportista_id, etapa, eta_hasta, llegada_transbordo, llegada_destino, vehiculo:vehiculos(placa), transportista:transportistas(razon_social), mision:misiones(codigo)')
        .in('id', bloque).neq('etapa', 'cancelado'),
      supabase.from('inspecciones_camion').select('asignacion_id, resultado, motivo, realizada_en').in('asignacion_id', bloque).order('realizada_en'),
      supabase.from('pruebas_entrega').select('asignacion_id, novedad, kg_esperados:kg_despachados, kg_recibidos, precinto_estado').in('asignacion_id', bloque),
      supabase.from('recepciones_transbordo').select('asignacion_id, novedad, kg_esperados, kg_recibidos, precinto_estado').in('asignacion_id', bloque),
      supabase.from('responsables_novedad').select('origen, asignacion_id, responsable').in('asignacion_id', bloque),
      supabase.from('eventos').select('asignacion_id, detalle').eq('tipo', 'incidencia').in('asignacion_id', bloque),
      supabase.from('bloqueo_camiones').select('asignacion_id, desde, hasta').in('asignacion_id', bloque),
    ]);
    const e = asig.error ?? insp.error ?? pe.error ?? rt.error ?? inc.error;
    if (e) return { viajes: [], error: e.message };
    const inspDe = new Map<string, { resultado: string; motivo: string | null }[]>();
    for (const x of (insp.data ?? []) as { asignacion_id: string; resultado: string; motivo: string | null }[]) {
      inspDe.set(x.asignacion_id, [...(inspDe.get(x.asignacion_id) ?? []), x]);
    }
    const entregaDe = new Map(((pe.data ?? []) as Prueba[]).map((p) => [p.asignacion_id, p]));
    const recepcionDe = new Map(((rt.data ?? []) as Prueba[]).map((p) => [p.asignacion_id, p]));
    // Responsable confirmado por logística (R3a); sin la migración, cuenta la sugerencia.
    const confirmado = new Map<string, Responsable>();
    if (!resp.error) for (const r of (resp.data ?? []) as { origen: string; asignacion_id: string; responsable: Responsable }[]) confirmado.set(`${r.origen}:${r.asignacion_id}`, r.responsable);
    else if (!falta(resp.error.message)) return { viajes: [], error: resp.error.message };
    const incDe = new Map<string, string[]>();
    for (const x of (inc.data ?? []) as { asignacion_id: string; detalle: { motivo?: string } | null }[]) {
      const m = x.detalle?.motivo;
      if (m && MOTIVOS_INCIDENCIA.includes(m)) incDe.set(x.asignacion_id, [...new Set([...(incDe.get(x.asignacion_id) ?? []), m])]);
    }
    // Bloqueos (M3c): horas detenido por camión. Sin la migración, no se descuenta nada.
    const bloqueoDe = new Map<string, number>();
    if (!bloq.error) {
      for (const b of (bloq.data ?? []) as { asignacion_id: string; desde: string; hasta: string | null }[]) {
        const h = Math.max(0, (Date.parse(b.hasta ?? new Date().toISOString()) - Date.parse(b.desde)) / 3_600_000);
        bloqueoDe.set(b.asignacion_id, (bloqueoDe.get(b.asignacion_id) ?? 0) + h);
      }
    }

    type Fila = {
      id: string; tramo: number | null; mision_id: string; transportista_id: string; eta_hasta: string | null;
      llegada_transbordo: string | null; llegada_destino: string | null;
      vehiculo: Uno<{ placa: string }>; transportista: Uno<{ razon_social: string }>; mision: Uno<{ codigo: string }>;
    };
    for (const a of (asig.data ?? []) as unknown as Fila[]) {
      const tramo: Tramo = (a.tramo ?? 1) > 1 ? 2 : 1;
      const lista = tramo === 1 ? inspDe.get(a.id) ?? [] : [];
      const rechazo = lista.find((x) => x.resultado === 'rechazado');
      const rep1 = senal.get(a.id);
      // Control de lo recibido: la recepción en el transbordo (tramo intermedio) o la prueba de entrega.
      const origen = recepcionDe.has(a.id) ? 'transbordo' : entregaDe.has(a.id) ? 'entrega' : null;
      const p = origen === 'transbordo' ? recepcionDe.get(a.id)! : origen === 'entrega' ? entregaDe.get(a.id)! : null;
      const conf = origen ? confirmado.get(`${origen}:${a.id}`) : undefined;
      const sugerido = p ? responsableSugerido(p.novedad, p.kg_esperados == null ? null : Number(p.kg_esperados),
        p.kg_recibidos == null ? null : Number(p.kg_recibidos), p.precinto_estado, tolerancia) : null;
      const control: Control | null = p ? conf ?? sugerido ?? 'ok' : null;
      viajes.push({
        id: a.id, tramo, transportista_id: a.transportista_id, transportista: uno(a.transportista)?.razon_social ?? '—',
        salida: salida.get(a.id)!, mision_id: a.mision_id, mision: uno(a.mision)?.codigo ?? '—', placa: uno(a.vehiculo)?.placa ?? '—',
        inspeccionado: lista.length > 0, rechazado: !!rechazo, motivo_rechazo: rechazo?.motivo ?? null,
        llegada: a.llegada_transbordo ?? a.llegada_destino ?? rep1?.fin ?? null,
        eta_hasta: a.eta_hasta,
        horas_bloqueo: bloqueoDe.get(a.id) ?? 0,
        minutos_viaje: rep1?.minutos_viaje == null ? null : Number(rep1.minutos_viaje),
        minutos_sin_senal: rep1?.minutos_sin_senal == null ? null : Number(rep1.minutos_sin_senal),
        control, novedad: p?.novedad ?? null, confirmado: !!conf,
        incidencias: incDe.get(a.id) ?? [],
      });
    }
  }
  return { viajes };
}

/** Todo lo que pide el puntaje de servicio de una ventana. */
export async function cargarServicio(desde: string, hasta: string): Promise<{ datos: DatosServicio; error?: string }> {
  const [c, v] = await Promise.all([cargarCumplimientoServicio(desde, hasta), cargarViajesServicio(desde, hasta)]);
  return { datos: { cumplimiento: c.lista, viajes: v.viajes }, error: v.error ?? c.error };
}

/** Datos de servicio de varios meses (AAAA-MM), uno por mes: solo informativo en la ficha. */
export async function cargarServicioPorMes(meses: string[]): Promise<{ porMes: Map<string, DatosServicio>; error?: string }> {
  const periodos = meses.map((m) => ({ mes: m, ...periodoMes(m) }));
  const [crudo, ...cumplimientos] = await Promise.all([
    cargarViajesServicio(periodos[0]!.desde, periodos[periodos.length - 1]!.hasta),
    ...periodos.map((p) => cargarCumplimientoServicio(p.desde, p.hasta)),
  ]);
  const porMes = new Map(periodos.map((p, i) => [p.mes, datosDelMes(crudo.viajes, cumplimientos[i]!.lista, p.mes)]));
  return { porMes, error: crudo.error ?? cumplimientos.find((c) => c.error)?.error };
}
