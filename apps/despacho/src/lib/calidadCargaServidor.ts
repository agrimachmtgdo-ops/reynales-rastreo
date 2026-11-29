import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { TOLERANCIA_LOTES_PCT } from './lotes';
import type { CamionFabrica, EntregaFaltante, InspeccionPeriodo } from './calidadCarga';

/** Etapas que significan que el camión ya salió de fábrica. */
const SALIO = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'];
const BLOQUE = 200;

const sumarDia = (f: string) => new Date(Date.parse(`${f}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);
/** Límites del período en hora de Bolivia (UTC-4). */
const limites = (desde: string, hasta: string) => ({ ini: `${desde}T00:00:00-04:00`, fin: `${sumarDia(hasta)}T00:00:00-04:00` });

type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

interface FilaAsignacion {
  id: string; mision_id: string; etapa: string; transportista_id: string;
  llegada_fabrica: string | null; inicio_carga: string | null; fin_carga: string | null; precinto: string | null;
  liberado_en: string | null; liberado_motivo: string | null; kg_lotes: number | null; toneladas_cargadas: number | null;
  vehiculo: Uno<{ placa: string }>; transportista: Uno<{ razon_social: string }>;
  mision: Uno<{ codigo: string; cliente: Uno<{ razon_social: string }> }>;
}

const numero = (v: unknown, defecto: number) => {
  const n = Number(v);
  return Number.isFinite(n) && n >= 0 ? n : defecto;
};

/**
 * Datos de calidad de carga de un período (fechas de Bolivia): camiones que salieron de fábrica,
 * inspecciones hechas y entregas con faltante. Lee las tablas con las reglas de acceso del personal.
 */
export async function cargarCalidadCarga(desde: string, hasta: string): Promise<{
  camiones: CamionFabrica[]; inspecciones: InspeccionPeriodo[]; entregas: EntregaFaltante[];
  toleranciaLotes: number; toleranciaEntrega: number; inspeccionObligatoria: boolean; error?: string;
}> {
  const supabase = await crearClienteServidor();
  const { ini, fin } = limites(desde, hasta);
  const vacio = { camiones: [], inspecciones: [], entregas: [], toleranciaLotes: TOLERANCIA_LOTES_PCT, toleranciaEntrega: 0.5, inspeccionObligatoria: false };

  const [conf, evPeriodo, insp, pruebas] = await Promise.all([
    supabase.from('configuracion').select('clave, valor').in('clave', ['lotes_tolerancia_pct', 'entrega_tolerancia_pct', 'inspeccion_obligatoria']),
    supabase.from('eventos').select('asignacion_id, asignacion:asignaciones!inner(tramo)')
      .eq('tipo', 'cambio_etapa').in('etapa_nueva', SALIO).eq('asignacion.tramo', 1)
      .gte('ocurrido_en', ini).lt('ocurrido_en', fin).limit(5000),
    supabase.from('inspecciones_camion')
      .select('id, asignacion_id, realizada_en, resultado, puntos, motivo, carga_anterior, inspector_nombre, asignacion:asignaciones(mision_id, transportista_id, vehiculo:vehiculos(placa), transportista:transportistas(razon_social), mision:misiones(codigo))')
      .gte('realizada_en', ini).lt('realizada_en', fin).order('realizada_en').limit(5000),
    supabase.from('pruebas_entrega')
      .select('asignacion_id, registrada_en, novedad, kg_despachados, kg_recibidos, asignacion:asignaciones(mision_id, transportista:transportistas(razon_social), mision:misiones(codigo, cliente:clientes(razon_social)))')
      .gte('registrada_en', ini).lt('registrada_en', fin).limit(5000),
  ]);
  const error = conf.error ?? evPeriodo.error ?? insp.error ?? pruebas.error;
  if (error) return { ...vacio, error: error.message };

  const valor = (k: string) => (conf.data ?? []).find((c) => c.clave === k)?.valor;
  const toleranciaLotes = numero(valor('lotes_tolerancia_pct'), TOLERANCIA_LOTES_PCT) || TOLERANCIA_LOTES_PCT;
  const toleranciaEntrega = numero(valor('entrega_tolerancia_pct'), 0.5);
  const inspeccionObligatoria = String(valor('inspeccion_obligatoria')) === 'true';

  // Salida = primer avance del camión fuera de «programado». Un camión que salió antes del período
  // y cambió de etapa dentro de él no se cuenta.
  const candidatos = [...new Set((evPeriodo.data ?? []).map((e) => e.asignacion_id as string))];
  const salida = new Map<string, string>();
  const filas: FilaAsignacion[] = [];
  const inspDeCamion = new Map<string, { realizada_en: string; resultado: 'aprobado' | 'rechazado' }[]>();
  for (let i = 0; i < candidatos.length; i += BLOQUE) {
    const ids = candidatos.slice(i, i + BLOQUE);
    const [ev, asig, ins] = await Promise.all([
      supabase.from('eventos').select('asignacion_id, ocurrido_en').eq('tipo', 'cambio_etapa').in('etapa_nueva', SALIO).in('asignacion_id', ids),
      supabase.from('asignaciones')
        .select('id, mision_id, etapa, transportista_id, llegada_fabrica, inicio_carga, fin_carga, precinto, liberado_en, liberado_motivo, kg_lotes, toneladas_cargadas, vehiculo:vehiculos(placa), transportista:transportistas(razon_social), mision:misiones(codigo, cliente:clientes(razon_social))')
        .in('id', ids).neq('etapa', 'cancelado'),
      supabase.from('inspecciones_camion').select('asignacion_id, realizada_en, resultado').in('asignacion_id', ids).order('realizada_en'),
    ]);
    const e = ev.error ?? asig.error ?? ins.error;
    if (e) return { ...vacio, error: e.message };
    for (const x of ev.data ?? []) {
      const prev = salida.get(x.asignacion_id);
      if (!prev || x.ocurrido_en < prev) salida.set(x.asignacion_id, x.ocurrido_en);
    }
    filas.push(...((asig.data ?? []) as unknown as FilaAsignacion[]));
    for (const x of (ins.data ?? []) as { asignacion_id: string; realizada_en: string; resultado: 'aprobado' | 'rechazado' }[]) {
      inspDeCamion.set(x.asignacion_id, [...(inspDeCamion.get(x.asignacion_id) ?? []), { realizada_en: x.realizada_en, resultado: x.resultado }]);
    }
  }
  const iniMs = Date.parse(ini);
  const finMs = Date.parse(fin);
  const camiones: CamionFabrica[] = filas
    .filter((a) => { const s = salida.get(a.id); return !!s && Date.parse(s) >= iniMs && Date.parse(s) < finMs; })
    .map((a) => {
      const m = uno(a.mision);
      return {
        id: a.id, mision_id: a.mision_id, mision: m?.codigo ?? '—', cliente: uno(m?.cliente ?? null)?.razon_social ?? '—',
        transportista_id: a.transportista_id, transportista: uno(a.transportista)?.razon_social ?? '—', placa: uno(a.vehiculo)?.placa ?? '—',
        etapa: a.etapa, salida: salida.get(a.id)!, llegada_fabrica: a.llegada_fabrica, inicio_carga: a.inicio_carga, fin_carga: a.fin_carga,
        precinto: a.precinto, liberado_en: a.liberado_en, liberado_motivo: a.liberado_motivo,
        kg_lotes: a.kg_lotes == null ? null : Number(a.kg_lotes),
        toneladas_cargadas: a.toneladas_cargadas == null ? null : Number(a.toneladas_cargadas),
        inspecciones: inspDeCamion.get(a.id) ?? [],
      };
    })
    .sort((a, b) => a.salida.localeCompare(b.salida));

  type FilaInsp = {
    id: string; asignacion_id: string; realizada_en: string; resultado: 'aprobado' | 'rechazado'; puntos: Record<string, boolean>;
    motivo: string | null; carga_anterior: string | null; inspector_nombre: string | null;
    asignacion: Uno<{ mision_id: string; transportista_id: string; vehiculo: Uno<{ placa: string }>; transportista: Uno<{ razon_social: string }>; mision: Uno<{ codigo: string }> }>;
  };
  const inspecciones: InspeccionPeriodo[] = ((insp.data ?? []) as unknown as FilaInsp[]).map((i) => {
    const a = uno(i.asignacion);
    return {
      id: i.id, asignacion_id: i.asignacion_id, realizada_en: i.realizada_en, resultado: i.resultado, puntos: i.puntos ?? {},
      motivo: i.motivo, carga_anterior: i.carga_anterior, inspector: i.inspector_nombre,
      mision_id: a?.mision_id ?? '', mision: uno(a?.mision ?? null)?.codigo ?? '—',
      transportista_id: a?.transportista_id ?? 'sin', transportista: uno(a?.transportista ?? null)?.razon_social ?? '—',
      placa: uno(a?.vehiculo ?? null)?.placa ?? '—',
    };
  });

  // Entregas con faltante: novedad «faltante» o recibido por debajo de lo despachado más allá de la tolerancia.
  type FilaPrueba = {
    asignacion_id: string; registrada_en: string; novedad: string; kg_despachados: number | null; kg_recibidos: number;
    asignacion: Uno<{ mision_id: string; transportista: Uno<{ razon_social: string }>; mision: Uno<{ codigo: string; cliente: Uno<{ razon_social: string }> }> }>;
  };
  const conFaltante = ((pruebas.data ?? []) as unknown as FilaPrueba[]).filter((p) => {
    const desp = Number(p.kg_despachados ?? 0);
    const falta = desp - Number(p.kg_recibidos);
    return p.novedad === 'faltante' || (desp > 0 && falta > 0 && (falta / desp) * 100 > toleranciaEntrega);
  });
  const misionesFaltante = [...new Set(conFaltante.map((p) => uno(p.asignacion)?.mision_id).filter((x): x is string => !!x))];
  const lotesDeMision = new Map<string, { lote: string; producto: string }[]>();
  for (let i = 0; i < misionesFaltante.length; i += BLOQUE) {
    const { data, error: e } = await supabase.from('cargas_lote')
      .select('lote, producto:productos(nombre), asignacion:asignaciones!inner(mision_id, tramo)')
      .eq('asignacion.tramo', 1).in('asignacion.mision_id', misionesFaltante.slice(i, i + BLOQUE));
    if (e) return { ...vacio, error: e.message };
    for (const l of (data ?? []) as unknown as { lote: string; producto: Uno<{ nombre: string }>; asignacion: Uno<{ mision_id: string }> }[]) {
      const k = uno(l.asignacion)?.mision_id;
      if (k) lotesDeMision.set(k, [...(lotesDeMision.get(k) ?? []), { lote: l.lote, producto: uno(l.producto)?.nombre ?? '—' }]);
    }
  }
  const entregas: EntregaFaltante[] = conFaltante.map((p) => {
    const a = uno(p.asignacion);
    const m = uno(a?.mision ?? null);
    return {
      asignacion_id: p.asignacion_id, mision_id: a?.mision_id ?? '', mision: m?.codigo ?? '—', cliente: uno(m?.cliente ?? null)?.razon_social ?? '—',
      transportista: uno(a?.transportista ?? null)?.razon_social ?? '—', registrada_en: p.registrada_en, novedad: p.novedad,
      kg_despachados: Number(p.kg_despachados ?? 0), kg_recibidos: Number(p.kg_recibidos),
      lotes: lotesDeMision.get(a?.mision_id ?? '') ?? [],
    };
  }).sort((a, b) => a.registrada_en.localeCompare(b.registrada_en));

  return { camiones, inspecciones, entregas, toleranciaLotes, toleranciaEntrega, inspeccionObligatoria };
}
