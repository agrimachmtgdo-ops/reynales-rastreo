import { detalleError } from '@/lib/errores';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { BLOQUE, salidaDeEventos, salidasDeFabrica } from './salidasServidor';
import { todasLasFilas } from './paginar';
import type { CamionTiempos } from './tiemposEsperas';

type Uno<T> = T | T[] | null;
type PasoFrontera = { canal: string | null; llegada_en: string | null; levante_en: string | null; salida_en: string | null; frontera: string | null };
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
    if (error) return { camiones: [], migracion: true, error: detalleError(error) };
    for (const a of data ?? []) idsMision.add(a.mision_id as string);
  }

  type FilaAsig = {
    id: string; mision_id: string; tramo: number | null; transportista_id: string;
    llegada_fabrica: string | null; inicio_carga: string | null; fin_carga: string | null; llegada_destino?: string | null; llegada_transbordo?: string | null;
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
      await supabase.from('asignaciones').select(`${camposBase}, llegada_destino, llegada_transbordo`).in('mision_id', ids).neq('etapa', 'cancelado');
    // Sin la migración de la entrega 3 todavía: se muestra todo menos la llegada a destino.
    if (r.error && /llegada_destino/.test(r.error.message)) {
      migracion = false;
      r = await supabase.from('asignaciones').select(camposBase).in('mision_id', ids).neq('etapa', 'cancelado');
    }
    if (r.error) return { camiones: [], migracion, error: detalleError(r.error) };
    filas.push(...((r.data ?? []) as unknown as FilaAsig[]));
  }
  // Solo misiones visibles (comercial ve solo sus clientes).
  const visibles = filas.filter((a) => uno(a.mision));

  const eventos = new Map<string, { etapa: string; ocurrido_en: string; frontera: string | null }[]>();
  const ids = visibles.map((a) => a.id);
  for (let i = 0; i < ids.length; i += BLOQUE) {
    // En páginas: 200 camiones pueden tener más de 1.000 cambios de etapa (R1, QA-R8).
    const { filas: data, error } = await todasLasFilas((d, h) => supabase.from('eventos').select('asignacion_id, etapa_nueva, ocurrido_en, detalle')
      .in('asignacion_id', ids.slice(i, i + BLOQUE)).eq('tipo', 'cambio_etapa').order('ocurrido_en').order('id').range(d, h));
    if (error) return { camiones: [], migracion, error };
    for (const e of data as unknown as { asignacion_id: string; etapa_nueva: string | null; ocurrido_en: string; detalle: { frontera?: string } | null }[]) {
      if (!e.etapa_nueva) continue;
      eventos.set(e.asignacion_id, [...(eventos.get(e.asignacion_id) ?? []), { etapa: e.etapa_nueva, ocurrido_en: e.ocurrido_en, frontera: e.detalle?.frontera ?? null }]);
    }
  }
  // Aduana por paso de frontera (entrega 5). Sin la migración todavía, no se usa.
  const pasos = new Map<string, PasoFrontera>();
  for (let i = 0; i < ids.length; i += BLOQUE) {
    const { data, error } = await supabase.from('pasos_frontera')
      .select('asignacion_id, canal, llegada_en, levante_en, salida_en, frontera:ubicaciones(nombre)')
      .in('asignacion_id', ids.slice(i, i + BLOQUE)).order('creado_en');
    // Sin la migración de aduana (entrega 5) no hay tabla: se sigue sin pasos. Otro error se muestra (R1, QA-R8).
    if (error && /pasos_frontera/.test(error.message)) break;
    if (error) return { camiones: [], migracion, error: detalleError(error) };
    for (const p of (data ?? []) as unknown as (Omit<PasoFrontera, 'frontera'> & { asignacion_id: string; frontera: Uno<{ nombre: string }> })[]) {
      // Un camión cruza una sola frontera en su tramo: se usa el primer paso registrado.
      if (!pasos.has(p.asignacion_id)) pasos.set(p.asignacion_id, { ...p, frontera: uno(p.frontera)?.nombre ?? null });
    }
  }
  const primero = (id: string, etapas: string[]) => eventos.get(id)?.find((e) => etapas.includes(e.etapa))?.ocurrido_en ?? null;
  const ultimoTramo = new Map<string, number>();
  for (const a of visibles) ultimoTramo.set(a.mision_id, Math.max(ultimoTramo.get(a.mision_id) ?? 1, a.tramo ?? 1));

  return {
    migracion,
    camiones: visibles.map((a) => {
      const m = uno(a.mision)!;
      const paso = pasos.get(a.id);
      const enFrontera = eventos.get(a.id)?.find((e) => e.etapa === 'en_frontera' || e.etapa === 'cruzo_frontera');
      return {
        id: a.id, mision_id: a.mision_id, mision: m.codigo, cliente_id: m.cliente_id, cliente: uno(m.cliente)?.razon_social ?? '—',
        transportista_id: a.transportista_id, transportista: uno(a.transportista)?.razon_social ?? '—', placa: uno(a.vehiculo)?.placa ?? '—',
        tramo: a.tramo ?? 1, ultimoTramo: (a.tramo ?? 1) === ultimoTramo.get(a.mision_id),
        llegada_fabrica: a.llegada_fabrica, inicio_carga: a.inicio_carga, fin_carga: a.fin_carga,
        salida: salidaDeEventos(eventos.get(a.id) ?? []),
        llega_frontera: paso?.llegada_en ?? primero(a.id, ['en_frontera']), cruza_frontera: paso?.salida_en ?? primero(a.id, ['cruzo_frontera']),
        frontera: paso?.frontera ?? enFrontera?.frontera ?? null, canal: paso?.canal ?? null, levante: paso?.levante_en ?? null,
        // En un tramo intermedio, el viaje termina al llegar al transbordo (M3a), no al registrar la recepción (R1, QA-R5).
        llegada_destino: a.llegada_destino ?? null, entrega: a.llegada_transbordo ?? primero(a.id, ['entregado']),
      };
    }),
  };
}
