import { detalleError } from '@/lib/errores';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { Presentacion } from './lotes';

/** Una fila de la búsqueda por lote: dónde fue cada lote. */
export interface FilaLote {
  lote: string;
  producto: string;
  presentacion: Presentacion;
  unidades: number | null;
  kg: number;
  fecha_produccion: string | null;
  asignacion_id: string;
  placa: string | null;
  transportista: string | null;
  etapa: string;
  mision_id: string;
  mision: string;
  cliente: string;
  pais_cliente: string;
  destino: string;
  pedido: string | null;
  pedido_id: string | null;
  factura: string | null;
  salida: string | null;
  entrega: string | null;
}

/** Busca un lote (por el comienzo del número, sin importar mayúsculas). */
export async function buscarLote(texto: string): Promise<{ filas: FilaLote[]; error: string | null }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('buscar_lote', { p_texto: texto });
  return { filas: (data ?? []) as FilaLote[], error: error ? detalleError(error) : null };
}

/**
 * L3 · «¿A dónde fue?»: busca por número de lote; si no hay cargas con ese número, busca por cliente
 * (razón social) o por placa del camión y devuelve las cargas de lotes de esas misiones.
 */
export async function buscarDestinos(texto: string): Promise<{ filas: FilaLote[]; error: string | null; por: 'lote' | 'cliente o placa' }> {
  const directo = await buscarLote(texto);
  if (directo.error || directo.filas.length > 0 || texto.trim().length < 3) return { ...directo, por: 'lote' };
  const supabase = await crearClienteServidor();
  const patron = `%${texto.trim().replace(/[%_,()]/g, ' ')}%`;
  const [{ data: clientes }, { data: vehiculos }] = await Promise.all([
    supabase.from('clientes').select('id').ilike('razon_social', patron).limit(50),
    supabase.from('vehiculos').select('id').ilike('placa', patron).limit(50),
  ]);
  const idsClientes = (clientes ?? []).map((c) => c.id as string);
  const idsVehiculos = (vehiculos ?? []).map((v) => v.id as string);
  if (!idsClientes.length && !idsVehiculos.length) return { filas: [], error: null, por: 'cliente o placa' };
  const { data: misiones } = idsClientes.length
    ? await supabase.from('misiones').select('id').in('cliente_id', idsClientes).order('creado_en', { ascending: false }).limit(300)
    : { data: [] };
  const idsMisiones = (misiones ?? []).map((m) => m.id as string);
  const [{ data: porMision }, { data: porVehiculo }] = await Promise.all([
    idsMisiones.length ? supabase.from('asignaciones').select('id').in('mision_id', idsMisiones).limit(1000) : Promise.resolve({ data: [] }),
    idsVehiculos.length ? supabase.from('asignaciones').select('id').in('vehiculo_id', idsVehiculos).order('creado_en', { ascending: false }).limit(300) : Promise.resolve({ data: [] }),
  ]);
  const asignaciones = new Set([...(porMision ?? []), ...(porVehiculo ?? [])].map((a) => (a as { id: string }).id));
  if (!asignaciones.size) return { filas: [], error: null, por: 'cliente o placa' };
  const { data: cargas, error } = await supabase.from('cargas_lote').select('lote').in('asignacion_id', [...asignaciones].slice(0, 300)).limit(500);
  if (error) return { filas: [], error: detalleError(error), por: 'cliente o placa' };
  const codigos = [...new Set((cargas ?? []).map((c) => c.lote as string))].slice(0, 25);
  const resultados = await Promise.all(codigos.map((c) => buscarLote(c)));
  const vistas = new Set<string>();
  const filas = resultados.flatMap((r) => r.filas).filter((f) => {
    const clave = `${f.asignacion_id}|${f.lote}|${f.presentacion}`;
    if (!asignaciones.has(f.asignacion_id) || vistas.has(clave)) return false;
    vistas.add(clave);
    return true;
  });
  return { filas, error: resultados.find((r) => r.error)?.error ?? null, por: 'cliente o placa' };
}
