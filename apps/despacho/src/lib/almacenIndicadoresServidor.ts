import { detalleError } from '@/lib/errores';
import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { limitesPeriodo } from './salidasServidor';
import { ALERTAS_ALMACEN, leerMetas, leerTurnos, type AlertaAlmacen, type MetasAlmacen, type MotivoAlerta, type TurnosAlmacen } from './almacenIndicadores';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

export interface ExtrasAlmacen {
  metas: MetasAlmacen;
  turnos: TurnosAlmacen;
  alertas: AlertaAlmacen[];
  precintos: { usados: number; anulados: number; talonarios: { nombre: string; quedan: number; activo: boolean }[] };
  lotes: { retenidos: { n: number; kg: number }; porVencer: { n: number; kg: number }; vencidos: { n: number; kg: number }; crudos: number };
  error?: string;
}

const sumarDias = (f: string, d: number) => new Date(Date.parse(`${f}T00:00:00Z`) + d * 86_400_000).toISOString().slice(0, 10);

/**
 * Datos del reporte de almacén que no están en «Calidad de carga» (Fase D1): metas y turnos,
 * alertas de las Fases B y C del período, precintos y talonarios, y estado del stock de lotes.
 */
export async function cargarExtrasAlmacen(supabase: Cliente, desde: string, hasta: string, hoy: string): Promise<ExtrasAlmacen> {
  const { ini, fin } = limitesPeriodo(desde, hasta);
  const motivos = ALERTAS_ALMACEN.map((a) => a.motivo);
  const [conf, ev, usados, anulados, tal, stock, crudos] = await Promise.all([
    supabase.from('configuracion').select('clave, valor').in('clave', ['almacen_metas', 'almacen_turnos']),
    supabase.from('eventos')
      .select('asignacion_id, ocurrido_en, detalle, asignacion:asignaciones!inner(mision_id, transportista_id, vehiculo:vehiculos(placa), transportista:transportistas(razon_social), mision:misiones(codigo))')
      .eq('tipo', 'incidencia').in('detalle->>motivo', motivos)
      .gte('ocurrido_en', ini).lt('ocurrido_en', fin).order('ocurrido_en').limit(5000),
    supabase.from('precintos').select('id', { count: 'exact', head: true }).gte('creado_en', ini).lt('creado_en', fin),
    supabase.from('precintos').select('id', { count: 'exact', head: true }).eq('estado', 'anulado').gte('anulado_en', ini).lt('anulado_en', fin),
    supabase.rpc('resumen_talonarios'),
    supabase.from('lotes_producidos').select('estado, vence, saldo_kg').eq('clase', 'terminado').gt('saldo_kg', 0).limit(5000),
    supabase.from('pruebas_rojo_fenol').select('id', { count: 'exact', head: true }).eq('resultado', 'crudo').gte('creado_en', ini).lt('creado_en', fin),
  ]);
  const error = (conf.error ? detalleError(conf.error) : null) ?? (ev.error ? detalleError(ev.error) : null) ?? (usados.error ? detalleError(usados.error) : null) ?? (anulados.error ? detalleError(anulados.error) : null) ?? (tal.error ? detalleError(tal.error) : null)
    ?? (stock.error ? detalleError(stock.error) : null) ?? (crudos.error ? detalleError(crudos.error) : undefined);
  const valor = (k: string) => (conf.data ?? []).find((c) => c.clave === k)?.valor;

  type FilaEv = {
    asignacion_id: string; ocurrido_en: string; detalle: { motivo?: string } | null;
    asignacion: Uno<{ mision_id: string; transportista_id: string; vehiculo: Uno<{ placa: string }>; transportista: Uno<{ razon_social: string }>; mision: Uno<{ codigo: string }> }>;
  };
  const alertas: AlertaAlmacen[] = ((ev.data ?? []) as unknown as FilaEv[]).map((e) => {
    const a = uno(e.asignacion);
    return {
      motivo: (e.detalle?.motivo ?? '') as MotivoAlerta, ocurrido_en: e.ocurrido_en, asignacion_id: e.asignacion_id,
      mision_id: a?.mision_id ?? '', mision: uno(a?.mision ?? null)?.codigo ?? '—', placa: uno(a?.vehiculo ?? null)?.placa ?? '—',
      transportista_id: a?.transportista_id ?? 'sin', transportista: uno(a?.transportista ?? null)?.razon_social ?? '—',
    };
  });

  type Tal = { prefijo: string; desde: number; hasta: number; digitos: number; total: number; usados: number; anulados: number; activo: boolean };
  const talonarios = ((tal.data ?? []) as Tal[]).map((t) => ({
    nombre: `${t.prefijo}${String(t.desde).padStart(t.digitos, '0')} a ${t.prefijo}${String(t.hasta).padStart(t.digitos, '0')}`,
    quedan: Math.max(0, t.total - t.usados - t.anulados), activo: t.activo,
  }));

  const lotes = { retenidos: { n: 0, kg: 0 }, porVencer: { n: 0, kg: 0 }, vencidos: { n: 0, kg: 0 }, crudos: crudos.count ?? 0 };
  const limite = sumarDias(hoy, 30);
  for (const l of (stock.data ?? []) as { estado: string; vence: string | null; saldo_kg: number }[]) {
    const kg = Number(l.saldo_kg);
    if (['retenido', 'rechazado', 'en_reproceso'].includes(l.estado)) { lotes.retenidos.n += 1; lotes.retenidos.kg += kg; }
    if (l.vence && l.vence < hoy) { lotes.vencidos.n += 1; lotes.vencidos.kg += kg; }
    else if (l.vence && l.vence <= limite) { lotes.porVencer.n += 1; lotes.porVencer.kg += kg; }
  }

  return {
    metas: leerMetas(valor('almacen_metas')),
    turnos: leerTurnos(valor('almacen_turnos')),
    alertas,
    precintos: { usados: usados.count ?? 0, anulados: anulados.count ?? 0, talonarios },
    lotes,
    ...(error ? { error } : {}),
  };
}
