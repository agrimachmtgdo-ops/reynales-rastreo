import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { Conteo, LoteCamionTransbordo, Recepcion } from './transbordo';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

export interface DatosTransbordo {
  recepciones: Map<string, Recepcion>;
  conteos: Map<string, Conteo>;
  lotes: Map<string, LoteCamionTransbordo[]>;
}

/**
 * Recepciones (camiones que entregan en el transbordo) y conteos con lotes (camiones de los
 * tramos 2 y 3) de una misión, con enlaces temporales a las fotos. Devuelve null si la base aún
 * no tiene el conteo en el transbordo (migración sin aplicar).
 */
export async function cargarTransbordo(supabase: Cliente, ids: string[]): Promise<DatosTransbordo | null> {
  const vacio: DatosTransbordo = { recepciones: new Map(), conteos: new Map(), lotes: new Map() };
  if (ids.length === 0) return vacio;
  const BASE = 'asignacion_id, presentacion, unidades, kg_recibidos, kg_esperados, novedad, nota, fotos, registrada_en, operador:operadores_transbordo(nombre)';
  // M3a: precinto, ticket y conformidad del chofer. Sin la migración se leen solo los datos de antes.
  const leerRecepciones = async () => {
    const r = await supabase.from('recepciones_transbordo')
      .select(`${BASE}, precinto_estado, precinto_leido, precinto_foto, ticket_balanza, ticket_foto, origen, conforme_chofer, conforme_nota`)
      .in('asignacion_id', ids);
    return r.error ? supabase.from('recepciones_transbordo').select(BASE).in('asignacion_id', ids) : r;
  };
  const [rec, con, lot] = await Promise.all([
    leerRecepciones(),
    supabase.from('conteos_transbordo')
      .select('asignacion_id, presentacion, unidades, kg, fotos, actualizado_en, operador:operadores_transbordo(nombre)')
      .in('asignacion_id', ids),
    supabase.from('cargas_lote').select('asignacion_id, producto_id, lote, presentacion, unidades, kg, producto:productos(nombre)')
      .in('asignacion_id', ids).order('lote'),
  ]);
  if (rec.error || con.error) return null;
  type ConOperador = { operador: Uno<{ nombre: string }> };
  const recepciones = ((rec.data ?? []) as unknown as (Omit<Recepcion, 'operador'> & ConOperador)[])
    .map((r) => ({ ...r, operador: uno(r.operador)?.nombre ?? null }));
  const conteos = ((con.data ?? []) as unknown as (Omit<Conteo, 'operador'> & ConOperador)[])
    .map((c) => ({ ...c, operador: uno(c.operador)?.nombre ?? null }));

  const extras = recepciones.flatMap((r) => [r.precinto_foto, r.ticket_foto].filter((x): x is string => !!x));
  const rutas = [...recepciones.flatMap((r) => r.fotos), ...conteos.flatMap((c) => c.fotos), ...extras];
  if (rutas.length) {
    const { data: firmadas } = await supabase.storage.from('documentos').createSignedUrls(rutas, 60 * 30);
    const enlace = new Map((firmadas ?? []).map((f) => [f.path, f.signedUrl]));
    for (const x of [...recepciones, ...conteos]) x.enlaces = x.fotos.map((r) => enlace.get(r) ?? null);
    for (const r of recepciones) {
      r.enlace_precinto = r.precinto_foto ? enlace.get(r.precinto_foto) ?? null : null;
      r.enlace_ticket = r.ticket_foto ? enlace.get(r.ticket_foto) ?? null : null;
    }
  }
  const lotes = new Map<string, LoteCamionTransbordo[]>();
  for (const l of (lot.data ?? []) as unknown as (Omit<LoteCamionTransbordo, 'producto'> & { asignacion_id: string; producto: Uno<{ nombre: string }> })[]) {
    lotes.set(l.asignacion_id, [...(lotes.get(l.asignacion_id) ?? []), { ...l, producto: uno(l.producto)?.nombre ?? '—' }]);
  }
  return {
    recepciones: new Map(recepciones.map((r) => [r.asignacion_id, r])),
    conteos: new Map(conteos.map((c) => [c.asignacion_id, c])),
    lotes,
  };
}
