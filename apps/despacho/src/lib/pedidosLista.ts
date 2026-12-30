/**
 * Lista de pedidos: qué se lee, qué filtra, en qué orden y qué suma. La usan la pantalla y su Excel, para que no puedan separarse.
 */
import type { SupabaseClient } from '@supabase/supabase-js';
import { calcularPedido, type CalculoPedido } from './cartera.ts';
import { leerFaltaCarga, type FaltaCarga } from './documentosCarga.ts';
import { textoVinculos, type FilaVinculo } from './pedidoVinculado.ts';
import { completas, exactamenteTodas, todasLasFilas } from './paginar.ts';
import { COLUMNAS_DESPACHO, porPrioridad, type CamionDespacho } from './pedidos.ts';
import { tramosPlaneados, ventaLocalReconocida } from './tramosPlaneados.ts';

export interface FilaPedido {
  prioridad?: string | null; prioridad_motivo?: string | null;
  id: string; codigo: string; orden_compra: string | null; producto: string; incoterm: string; estado: string; cerrado_en?: string | null; creado_en: string;
  toneladas: number; tolerancia_pct?: number | null; entrega_hasta: string;
  cliente: { razon_social: string } | null;
  destino: { nombre: string; pais: string } | null;
  cliente_id: string;
  envios: { id: string; numero: number; toneladas: number; fecha_carga_planificada: string | null; entrega_vigente: string; estado: string; camiones_necesarios: number | null }[];
}
export interface FiltrosPedidos { estado?: string; cliente?: string; q?: string }

export const FILTROS_PEDIDO: [string, string][] = [['', 'Abiertos'], ['riesgo', 'En riesgo'], ['prioridad', 'Prioritarios'], ['borrador', 'Borradores'], ['cumplido', 'Cumplidos'], ['todos', 'Todos']];
export const PEDIDOS_ABIERTOS = ['borrador', 'confirmado', 'en_ejecucion'];
export const pedidoAbierto = (p: Pick<FilaPedido, 'estado'>) => PEDIDOS_ABIERTOS.includes(p.estado);

export interface ListaPedidos {
  /** Lo que muestra la lista con el filtro puesto, en su orden. */
  pedidos: FilaPedido[];
  /** Los pedidos abiertos del cliente y la búsqueda elegidos: sobre ellos van los indicadores y el pie. */
  abiertos: FilaPedido[];
  calc: (p: FilaPedido) => CalculoPedido;
  enRiesgo: (p: FilaPedido) => boolean;
  faltaCarga: Map<string, FaltaCarga[]>;
  /** «Reemplaza a…» o «Reemplazado por…» de los pedidos creados a partir de uno cancelado. */
  vinculos: Map<string, string>;
  /** No se pudo leer lo despachado: el avance y el saldo pueden salir en cero. */
  errorAvance: boolean;
}

/** `exacta`: para un archivo, que se entrega entero o no se entrega. */
export async function leerListaPedidos(supabase: SupabaseClient, f: FiltrosPedidos, hoy: string, exacta = false): Promise<{ lista: ListaPedidos } | { error: string; codigo?: string }> {
  // Los indicadores cuentan siempre los pedidos abiertos del cliente y la búsqueda elegidos; el estado solo filtra la lista.
  // Al pedir «Todos» o un estado cerrado se leen también los cerrados.
  const verRiesgo = f.estado === 'riesgo';
  const verPrioridad = f.estado === 'prioridad';
  const soloAbiertos = !f.estado || verRiesgo || verPrioridad || PEDIDOS_ABIERTOS.includes(f.estado);
  const patron = f.q?.trim().replace(/[%,()*]/g, '');
  const elegir = (columnas: string, conteo?: { count: 'exact'; head: true }) => {
    let consulta = supabase.from('pedidos').select(columnas, conteo);
    if (soloAbiertos) consulta = consulta.in('estado', PEDIDOS_ABIERTOS);
    if (f.cliente) consulta = consulta.eq('cliente_id', f.cliente);
    if (patron) consulta = consulta.or(`codigo.ilike.%${patron}%,orden_compra.ilike.%${patron}%,producto.ilike.%${patron}%`);
    return consulta;
  };
  const leer = (d: number, h: number) => elegir('id, codigo, orden_compra, producto, incoterm, estado, cerrado_en, prioridad, prioridad_motivo, creado_en, toneladas, tolerancia_pct, entrega_hasta, cliente_id, cliente:clientes(razon_social), destino:ubicaciones!pedidos_destino_id_fkey(nombre, pais), envios:programa_envios(id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)')
    .order('creado_en', { ascending: false }).order('id').range(d, h).returns<FilaPedido[]>();
  const { filas, error, codigo } = exacta ? await exactamenteTodas(leer, () => elegir('id', { count: 'exact', head: true })) : await todasLasFilas(leer);
  if (error) return { error, codigo };

  // Camiones de todos los tramos de cada envío: lo que salió de fábrica y lo entregado al cliente.
  const idsEnvio = filas.flatMap((p) => p.envios.filter((e) => e.estado !== 'planificado' && e.estado !== 'cancelado').map((e) => e.id));
  const camionesPorEnvio = new Map<string, CamionDespacho[]>();
  let errorAvance = false;
  for (let i = 0; i < idsEnvio.length; i += 200) {
    const { filas: cam, error: errCam } = await todasLasFilas((d, h) => supabase.from('asignaciones')
      .select(`${COLUMNAS_DESPACHO}, mision:misiones!inner(envio_id)`).in('mision.envio_id', idsEnvio.slice(i, i + 200)).order('id').range(d, h));
    if (errCam) errorAvance = true;
    for (const c of cam as unknown as (CamionDespacho & { mision: { envio_id: string } | null })[]) {
      const k = c.mision?.envio_id;
      if (!k) continue;
      const { mision: _m, ...camion } = c;
      camionesPorEnvio.set(k, [...(camionesPorEnvio.get(k) ?? []), camion]);
    }
  }
  // El mismo criterio que la ficha, la cartera y el programa: con transbordo, el tramo 1 no es entrega.
  const [tramos, locales] = await Promise.all([tramosPlaneados(supabase, idsEnvio), ventaLocalReconocida(supabase, filas.map((p) => p.id))]);
  const calculos = new Map<string, CalculoPedido>(filas.map((p) => [p.id, calcularPedido({
    id: p.id, codigo: p.codigo, orden_compra: p.orden_compra, estado: p.estado, incoterm: p.incoterm,
    toneladas: Number(p.toneladas), tolerancia_pct: p.tolerancia_pct ?? null, entrega_hasta: p.entrega_hasta, cliente_id: p.cliente_id,
    cliente: p.cliente?.razon_social ?? '', producto: p.producto, destino: p.destino?.nombre ?? '',
    envios: p.envios.map((e) => ({ ...e, toneladas: Number(e.toneladas), camiones: camionesPorEnvio.get(e.id) ?? [], tramos: tramos.get(e.id) ?? 1 })),
    venta_local: locales.get(p.id),
  }, hoy)]));
  const calc = (p: FilaPedido) => calculos.get(p.id)!;
  const abiertos = filas.filter(pedidoAbierto);
  const faltaCarga = await leerFaltaCarga(supabase, abiertos.map((p) => p.id));
  // Son pocos: se leen todos. Una base sin 20280827000200 no tiene la tabla y la lista sale sin ellos.
  const { data: vinc } = await completas((d, h) => supabase.from('pedidos_vinculos')
    .select('id, pedido_anterior_id, pedido_nuevo_id, anterior:pedidos!pedidos_vinculos_pedido_anterior_id_fkey(codigo), nuevo:pedidos!pedidos_vinculos_pedido_nuevo_id_fkey(codigo, estado)')
    .order('id').range(d, h).returns<FilaVinculo[]>());
  const vinculos = textoVinculos(vinc ?? []);
  const enRiesgo = (p: FilaPedido) => p.estado !== 'borrador' && calc(p).enRiesgo;
  // Los abiertos por prioridad (urgente, alta, normal); dentro de cada una, en riesgo primero; luego como vienen.
  const prioridadAbierta = (p: FilaPedido) => (pedidoAbierto(p) ? p.prioridad : 'normal');
  const enLista = (p: FilaPedido) => (verRiesgo ? enRiesgo(p) : verPrioridad ? ['urgente', 'alta'].includes(p.prioridad ?? '')
    : !f.estado || f.estado === 'todos' || p.estado === f.estado);
  const pedidos = filas.filter(enLista)
    .map((p, i) => ({ p, i }))
    .sort(porPrioridad((x) => prioridadAbierta(x.p), (x, y) => Number(enRiesgo(y.p)) - Number(enRiesgo(x.p)) || x.i - y.i))
    .map((x) => x.p);
  return { lista: { pedidos, abiertos, calc, enRiesgo, faltaCarga, vinculos, errorAvance } };
}

export interface TotalPedidos { pedidos: number; pedidas: number; sinProgramar: number; enviadas: number; entregadas: number; saldo: number; estimados: number }
export function totalesPedidos(l: Pick<ListaPedidos, 'calc'>, pedidos: FilaPedido[]): TotalPedidos {
  const suma = (de: (c: CalculoPedido) => number) => pedidos.reduce((t, p) => t + de(l.calc(p)), 0);
  return {
    pedidos: pedidos.length, pedidas: suma((c) => c.pedidas), sinProgramar: suma((c) => c.sinProgramar), enviadas: suma((c) => c.enviadas),
    entregadas: suma((c) => c.entregadas), saldo: suma((c) => c.saldo), estimados: suma((c) => c.estimados),
  };
}
