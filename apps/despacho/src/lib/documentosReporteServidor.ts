import { detalleError } from '@/lib/errores';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { todasLasFilas } from './paginar';
import { claveDe, type ItemExpediente } from './documentos';
import { BLOQUE, salidasDeFabrica } from './salidasServidor';
import type { MisionDocumentos } from './documentosReporte';

type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);
/** Llamadas a expediente_mision en paralelo, de a pocas. */
const PARALELO = 8;

/**
 * Misiones cuyo primer camión salió de fábrica en el período (fechas de Bolivia), con su expediente
 * y los documentos subidos. Las reglas de acceso de la base se aplican igual que en Misiones.
 */
export async function cargarDocumentosReporte(desde: string, hasta: string, filtro: { cliente?: string; pais?: string } = {}): Promise<{ misiones: MisionDocumentos[]; error?: string }> {
  const supabase = await crearClienteServidor();
  const sal = await salidasDeFabrica(supabase, desde, hasta);
  if (sal.error) return { misiones: [], error: sal.error };

  // Camión → misión, y salida de cada camión.
  const idsCamion = [...sal.salidas.keys()];
  const misionDe = new Map<string, string>();
  for (let i = 0; i < idsCamion.length; i += BLOQUE) {
    const { data, error } = await supabase.from('asignaciones').select('id, mision_id').in('id', idsCamion.slice(i, i + BLOQUE)).neq('etapa', 'cancelado');
    if (error) return { misiones: [], error: detalleError(error) };
    for (const a of data ?? []) misionDe.set(a.id, a.mision_id);
  }
  const salidaMision = new Map<string, string>();
  const salidaCamion = new Map<string, Record<string, string>>();
  for (const [camion, salida] of sal.salidas) {
    const m = misionDe.get(camion);
    if (!m) continue;
    const prev = salidaMision.get(m);
    if (!prev || salida < prev) salidaMision.set(m, salida);
    salidaCamion.set(m, { ...(salidaCamion.get(m) ?? {}), [camion]: salida });
  }

  // Misiones (con las reglas de acceso: comercial ve solo sus clientes).
  const idsMision = [...salidaMision.keys()];
  type FilaMision = { id: string; codigo: string; etapa: string; cliente_id: string; cliente: Uno<{ razon_social: string }>; destino: Uno<{ nombre: string; pais: string }> };
  const filas: FilaMision[] = [];
  type FilaDoc = { mision_id: string; tipo: string; etiqueta: string | null; asignacion_id: string | null; creado_en: string };
  const docs = new Map<string, FilaDoc[]>();
  for (let i = 0; i < idsMision.length; i += BLOQUE) {
    const ids = idsMision.slice(i, i + BLOQUE);
    let q = supabase.from('misiones').select('id, codigo, etapa, cliente_id, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre, pais)').in('id', ids).neq('etapa', 'cancelado');
    if (filtro.cliente) q = q.eq('cliente_id', filtro.cliente);
    const [mis, dcs] = await Promise.all([
      q,
      // En páginas: 200 misiones con ~20 documentos pasan el tope de 1.000 filas (R1, QA-R8).
      todasLasFilas((d, h) => supabase.from('documentos').select('id, mision_id, tipo, etiqueta, asignacion_id, creado_en').in('mision_id', ids).order('id').range(d, h)),
    ]);
    const e = (mis.error ? detalleError(mis.error) : null) ?? dcs.error;
    if (e) return { misiones: [], error: e };
    filas.push(...((mis.data ?? []) as unknown as FilaMision[]));
    for (const d of dcs.filas as FilaDoc[]) docs.set(d.mision_id, [...(docs.get(d.mision_id) ?? []), d]);
  }
  const elegidas = filas.filter((m) => !filtro.pais || (uno(m.destino)?.pais ?? 'BO') === filtro.pais);

  // Expediente de cada misión (requisitos por cliente y destino).
  const expedientes = new Map<string, ItemExpediente[]>();
  for (let i = 0; i < elegidas.length; i += PARALELO) {
    const tanda = elegidas.slice(i, i + PARALELO);
    const res = await Promise.all(tanda.map((m) => supabase.rpc('expediente_mision', { p_mision: m.id })));
    for (let j = 0; j < tanda.length; j++) {
      const r = res[j]!;
      if (r.error) return { misiones: [], error: detalleError(r.error) };
      expedientes.set(tanda[j]!.id, (r.data ?? []) as ItemExpediente[]);
    }
  }

  return {
    misiones: elegidas.map((m) => {
      const destino = uno(m.destino);
      return {
        id: m.id, codigo: m.codigo, etapa: m.etapa, cliente_id: m.cliente_id, cliente: uno(m.cliente)?.razon_social ?? '—',
        pais: destino?.pais ?? 'BO', destino: destino?.nombre ?? '—',
        salida: salidaMision.get(m.id)!, salidaCamion: salidaCamion.get(m.id) ?? {},
        items: expedientes.get(m.id) ?? [],
        documentos: (docs.get(m.id) ?? []).map((d) => ({ clave: claveDe(d.tipo, d.etiqueta), asignacion_id: d.asignacion_id, creado_en: d.creado_en })),
      };
    }).sort((a, b) => a.salida.localeCompare(b.salida)),
  };
}
