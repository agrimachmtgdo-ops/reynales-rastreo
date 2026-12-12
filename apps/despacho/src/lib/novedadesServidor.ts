import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { responsableSugerido, type Responsable } from './evaluacion';
import type { NovedadEntrega, OrigenNovedad } from './novedades';
import type { CambioResponsable } from '@/componentes/ResponsableNovedad';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Fila = { asignacion_id: string; novedad: string; nota: string | null; kg_esperados: number | null; kg_recibidos: number | null; precinto_estado: string | null; registrada_en: string };

export interface NovedadMision { n: NovedadEntrega; historial: CambioResponsable[] }

/**
 * R3a: novedades de los camiones de una misión (prueba de entrega o recepción en el transbordo) con la
 * sugerencia, el responsable confirmado y su historial. Sin la migración R3a, devuelve un mapa vacío.
 */
export async function cargarNovedadesMision(supabase: Cliente, misionId: string, ids: string[]): Promise<Map<string, NovedadMision[]>> {
  const res = new Map<string, NovedadMision[]>();
  if (!ids.length) return res;
  const [pe, rt, resp, camb, conf] = await Promise.all([
    supabase.from('pruebas_entrega').select('asignacion_id, novedad, nota, kg_esperados:kg_despachados, kg_recibidos, precinto_estado, registrada_en').in('asignacion_id', ids),
    supabase.from('recepciones_transbordo').select('asignacion_id, novedad, nota, kg_esperados, kg_recibidos, precinto_estado, registrada_en').in('asignacion_id', ids),
    supabase.from('responsables_novedad').select('origen, asignacion_id, responsable, motivo, confirmado_en, usuario:usuarios!responsables_novedad_confirmado_por_fkey(nombre)').in('asignacion_id', ids),
    supabase.from('cambios_responsable_novedad').select('origen, asignacion_id, anterior, nuevo, motivo, en, usuario:usuarios!cambios_responsable_novedad_por_fkey(nombre)').in('asignacion_id', ids).order('en', { ascending: false }),
    supabase.from('configuracion').select('valor').eq('clave', 'entrega_tolerancia_pct').maybeSingle(),
  ]);
  if (resp.error) return res; // Migración R3a sin aplicar: no se muestra.
  const tol = Number(conf.data?.valor ?? 0.5) || 0.5;
  type Uno<T> = T | T[] | null;
  const nombre = (u: Uno<{ nombre: string }>) => (Array.isArray(u) ? u[0]?.nombre : u?.nombre) ?? null;
  const confirmado = new Map(((resp.data ?? []) as unknown as { origen: string; asignacion_id: string; responsable: Responsable; motivo: string | null; confirmado_en: string; usuario: Uno<{ nombre: string }> }[])
    .map((r) => [`${r.origen}:${r.asignacion_id}`, r]));
  const historial = new Map<string, CambioResponsable[]>();
  for (const c of (camb.data ?? []) as unknown as { origen: string; asignacion_id: string; anterior: string | null; nuevo: string; motivo: string | null; en: string; usuario: Uno<{ nombre: string }> }[]) {
    const k = `${c.origen}:${c.asignacion_id}`;
    historial.set(k, [...(historial.get(k) ?? []), { anterior: c.anterior, nuevo: c.nuevo, motivo: c.motivo, por: nombre(c.usuario), en: c.en }]);
  }
  const agregar = (origen: OrigenNovedad, filas: Fila[]) => {
    for (const p of filas) {
      const esperado = p.kg_esperados == null ? null : Number(p.kg_esperados);
      const recibido = p.kg_recibidos == null ? null : Number(p.kg_recibidos);
      const sugerido = responsableSugerido(p.novedad, esperado, recibido, p.precinto_estado, tol);
      const k = `${origen}:${p.asignacion_id}`;
      const c = confirmado.get(k);
      if (!sugerido && !c) continue;
      const n: NovedadEntrega = {
        origen, asignacion_id: p.asignacion_id, mision_id: misionId, mision_codigo: '', cliente: '', tramo: 0, placa: null,
        transportista_id: '', transportista: '', novedad: p.novedad, nota: p.nota, kg_esperados: esperado, kg_recibidos: recibido,
        faltante_pct: esperado && recibido != null ? Math.round(((esperado - recibido) / esperado) * 10000) / 100 : null,
        precinto_estado: p.precinto_estado, registrada_en: p.registrada_en, sugerido,
        responsable: c?.responsable ?? null, motivo: c?.motivo ?? null, confirmado_por: c ? nombre(c.usuario) : null,
        confirmado_en: c?.confirmado_en ?? null, cuenta: c?.responsable ?? sugerido,
      };
      res.set(p.asignacion_id, [...(res.get(p.asignacion_id) ?? []), { n, historial: historial.get(k) ?? [] }]);
    }
  };
  if (!pe.error) agregar('entrega', (pe.data ?? []) as Fila[]);
  if (!rt.error) agregar('transbordo', (rt.data ?? []) as Fila[]);
  return res;
}
