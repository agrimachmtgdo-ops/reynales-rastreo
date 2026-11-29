import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { BLOQUE, SALIO, salidasDeFabrica } from './salidasServidor';
import type { CamionTiempos } from './tiemposEsperas';

type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

/**
 * Camiones de las misiones cuyo primer camión salió de fábrica en el período (fechas de Bolivia),
 * con las horas de cada paso. Lee con las reglas de acceso de la base.
 */
export async function cargarTiempos(desde: string, hasta: string): Promise<{ camiones: CamionTiempos[]; migracion: boolean; error?: string }> {
  const supabase = await crearClienteServidor();
  const sal = await salidasDeFabrica(supabase, desde, hasta);
  if (sal.error) return { camiones: [], migracion: true, error: sal.error };

  // Misiones de los camiones que salieron.
  const idsSalida = [...sal.salidas.keys()];
  const idsMision = new Set<string>();
  for (let i = 0; i < idsSalida.length; i += BLOQUE) {
    const { data, error } = await supabase.from('asignaciones').select('mision_id').in('id', idsSalida.slice(i, i + BLOQUE));
    if (error) return { camiones: [], migracion: true, error: error.message };
    for (const a of data ?? []) idsMision.add(a.mision_id as string);
  }

  type FilaAsig = {
    id: string; mision_id: string; tramo: number | null; transportista_id: string;
    llegada_fabrica: string | null; inicio_carga: string | null; fin_carga: string | null; llegada_destino?: string | null;
    vehiculo: Uno<{ placa: string }>; transportista: Uno<{ razon_social: string }>;
    mision: Uno<{ codigo: string; cliente_id: string; cliente: Uno<{ razon_social: string }> }>;
  };
  const camposBase = 'id, mision_id, tramo, transportista_id, llegada_fabrica, inicio_carga, fin_carga, vehiculo:vehiculos(placa), transportista:transportistas(razon_social), mision:misiones(codigo, cliente_id, cliente:clientes(razon_social))';
  const filas: FilaAsig[] = [];
  let migracion = true;
  const lista = [...idsMision];
  for (let i = 0; i < lista.length; i += BLOQUE) {
    const ids = lista.slice(i, i + BLOQUE);
    let r: { data: unknown[] | null; error: { message: string } | null } =
      await supabase.from('asignaciones').select(`${camposBase}, llegada_destino`).in('mision_id', ids).neq('etapa', 'cancelado');
    // Sin la migración de la entrega 3 todavía: se muestra todo menos la llegada a destino.
    if (r.error && /llegada_destino/.test(r.error.message)) {
      migracion = false;
      r = await supabase.from('asignaciones').select(camposBase).in('mision_id', ids).neq('etapa', 'cancelado');
    }
    if (r.error) return { camiones: [], migracion, error: r.error.message };
    filas.push(...((r.data ?? []) as unknown as FilaAsig[]));
  }
  // Solo misiones visibles (comercial ve solo sus clientes).
  const visibles = filas.filter((a) => uno(a.mision));

  const eventos = new Map<string, { etapa: string; ocurrido_en: string }[]>();
  const ids = visibles.map((a) => a.id);
  for (let i = 0; i < ids.length; i += BLOQUE) {
    const { data, error } = await supabase.from('eventos').select('asignacion_id, etapa_nueva, ocurrido_en')
      .in('asignacion_id', ids.slice(i, i + BLOQUE)).eq('tipo', 'cambio_etapa').order('ocurrido_en');
    if (error) return { camiones: [], migracion, error: error.message };
    for (const e of (data ?? []) as { asignacion_id: string; etapa_nueva: string | null; ocurrido_en: string }[]) {
      if (!e.etapa_nueva) continue;
      eventos.set(e.asignacion_id, [...(eventos.get(e.asignacion_id) ?? []), { etapa: e.etapa_nueva, ocurrido_en: e.ocurrido_en }]);
    }
  }
  const primero = (id: string, etapas: string[]) => eventos.get(id)?.find((e) => etapas.includes(e.etapa))?.ocurrido_en ?? null;
  const ultimoTramo = new Map<string, number>();
  for (const a of visibles) ultimoTramo.set(a.mision_id, Math.max(ultimoTramo.get(a.mision_id) ?? 1, a.tramo ?? 1));

  return {
    migracion,
    camiones: visibles.map((a) => {
      const m = uno(a.mision)!;
      return {
        id: a.id, mision_id: a.mision_id, mision: m.codigo, cliente_id: m.cliente_id, cliente: uno(m.cliente)?.razon_social ?? '—',
        transportista_id: a.transportista_id, transportista: uno(a.transportista)?.razon_social ?? '—', placa: uno(a.vehiculo)?.placa ?? '—',
        tramo: a.tramo ?? 1, ultimoTramo: (a.tramo ?? 1) === ultimoTramo.get(a.mision_id),
        llegada_fabrica: a.llegada_fabrica, inicio_carga: a.inicio_carga, fin_carga: a.fin_carga,
        salida: primero(a.id, SALIO), llega_frontera: primero(a.id, ['en_frontera']), cruza_frontera: primero(a.id, ['cruzo_frontera']),
        llegada_destino: a.llegada_destino ?? null, entrega: primero(a.id, ['entregado']),
      };
    }),
  };
}
