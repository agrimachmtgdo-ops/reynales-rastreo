import 'server-only';
import type { Etapa } from '@reynales/shared';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { todasLasFilas } from './paginar';
import { presentacionSugerida } from './lotes';
import { aplicarFiltros, toneladasProgramadas, totales, type CamionDespacho, type EstadoDespacho, type FiltrosDespacho, type LineaCarga, type Opcion, type Programado } from './despachos';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

/** Etapas que significan que el camión ya salió de planta. */
const SALIO: Etapa[] = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'];
const ORDEN: Record<Etapa, number> = { programado: 0, cargado: 1, en_ruta: 2, en_frontera: 3, cruzo_frontera: 4, entregado: 5, cancelado: -1 };
const BLOQUE = 150;

const sumarDia = (f: string) => new Date(Date.parse(`${f}T00:00:00Z`) + 86_400_000).toISOString().slice(0, 10);
const enBloques = <T,>(xs: T[]) => Array.from({ length: Math.ceil(xs.length / BLOQUE) }, (_, i) => xs.slice(i * BLOQUE, (i + 1) * BLOQUE));

/**
 * Salida de planta de cada camión del tramo 1 = su primer paso a «cargado» o más (hora de La Paz).
 * La base aplica la regla del comercial (solo sus clientes) en eventos, asignaciones, misiones y cargas.
 */
async function salidas(supabase: Cliente, desde: string, hasta: string): Promise<{ salidas: Map<string, string>; error?: string }> {
  const ini = `${desde}T00:00:00-04:00`;
  const fin = `${sumarDia(hasta)}T00:00:00-04:00`;
  const { filas, error } = await todasLasFilas((d, h) => supabase.from('eventos').select('id, asignacion_id, asignacion:asignaciones!inner(tramo)')
    .eq('tipo', 'cambio_etapa').in('etapa_nueva', SALIO).eq('asignacion.tramo', 1)
    .gte('ocurrido_en', ini).lt('ocurrido_en', fin).order('id').range(d, h));
  if (error) return { salidas: new Map(), error };
  const candidatos = [...new Set(filas.map((e) => e.asignacion_id as string))];
  const primera = new Map<string, string>();
  for (const ids of enBloques(candidatos)) {
    const { filas: ev, error: e } = await todasLasFilas((d, h) => supabase.from('eventos').select('id, asignacion_id, ocurrido_en')
      .eq('tipo', 'cambio_etapa').in('etapa_nueva', SALIO).in('asignacion_id', ids).order('id').range(d, h));
    if (e) return { salidas: new Map(), error: e };
    for (const x of ev as { asignacion_id: string; ocurrido_en: string }[]) {
      const prev = primera.get(x.asignacion_id);
      if (!prev || x.ocurrido_en < prev) primera.set(x.asignacion_id, x.ocurrido_en);
    }
  }
  // Un camión que salió antes del rango y cambió de etapa dentro de él no se cuenta.
  return { salidas: new Map([...primera].filter(([, s]) => Date.parse(s) >= Date.parse(ini) && Date.parse(s) < Date.parse(fin))) };
}

type FilaAsignacion = {
  id: string; mision_id: string; etapa: Etapa; toneladas_cargadas: number | null; toneladas_declaradas: number | null;
  ticket_balanza: string | null; peso_bruto_kg: number | null; tara_kg: number | null; precinto: string | null; llegada_transbordo: string | null;
  transportista_id: string | null;
  vehiculo: Uno<{ placa: string | null }>; transportista: Uno<{ razon_social: string | null }>; conductor: Uno<{ nombre: string | null }>;
  mision: Uno<{
    codigo: string; factura: string | null; guia: string | null; dex: string | null; cliente_id: string | null; destino_id: string | null; producto_id: string | null;
    cliente: Uno<{ razon_social: string | null }>; destino: Uno<{ nombre: string | null; pais: string | null }>; producto: Uno<{ nombre: string | null; presentacion: string | null }>;
    envio: Uno<{ pedido: Uno<{ codigo: string | null; orden_compra: string | null; incoterm: string | null }> }>;
  }>;
};

const SELECT_ASIGNACION = 'id, mision_id, etapa, toneladas_cargadas, toneladas_declaradas, ticket_balanza, peso_bruto_kg, tara_kg, precinto, llegada_transbordo, transportista_id, '
  + 'vehiculo:vehiculos(placa), transportista:transportistas(razon_social), conductor:conductores(nombre), '
  + 'mision:misiones(codigo, factura, guia, dex, cliente_id, destino_id, producto_id, cliente:clientes(razon_social), '
  + 'destino:ubicaciones!misiones_destino_id_fkey(nombre, pais), producto:productos(nombre, presentacion), '
  + 'envio:programa_envios(pedido:pedidos(codigo, orden_compra, incoterm)))';

/** Camiones del tramo 1 que salieron de planta en el rango, con sus líneas de carga, transbordo y estado. */
export async function cargarDespachos(supabase: Cliente, desde: string, hasta: string): Promise<{ camiones: CamionDespacho[]; error?: string }> {
  const s = await salidas(supabase, desde, hasta);
  if (s.error) return { camiones: [], error: s.error };
  const ids = [...s.salidas.keys()];
  if (!ids.length) return { camiones: [] };

  const asignaciones: FilaAsignacion[] = [];
  const lineas = new Map<string, LineaCarga[]>();
  for (const b of enBloques(ids)) {
    const [a, l] = await Promise.all([
      todasLasFilas((d, h) => supabase.from('asignaciones').select(SELECT_ASIGNACION).in('id', b).neq('etapa', 'cancelado').order('id').range(d, h)),
      todasLasFilas((d, h) => supabase.from('cargas_lote').select('id, asignacion_id, producto_id, lote, presentacion, unidades, kg, producto:productos(nombre)')
        .in('asignacion_id', b).order('id').range(d, h)),
    ]);
    if (a.error || l.error) return { camiones: [], error: a.error ?? l.error };
    asignaciones.push(...(a.filas as unknown as FilaAsignacion[]));
    for (const x of l.filas as unknown as { asignacion_id: string; producto_id: string | null; lote: string | null; presentacion: string | null; unidades: number | null; kg: number | null; producto: Uno<{ nombre: string | null }> }[]) {
      lineas.set(x.asignacion_id, [...(lineas.get(x.asignacion_id) ?? []), {
        producto_id: x.producto_id, producto: uno(x.producto)?.nombre ?? '—', presentacion: x.presentacion, lote: x.lote,
        unidades: x.unidades == null ? null : Number(x.unidades), kg: x.kg == null ? null : Number(x.kg),
      }]);
    }
  }

  // Transbordo: camiones del tramo 2 en adelante de las mismas misiones.
  const misiones = [...new Set(asignaciones.map((a) => a.mision_id))];
  const siguientes = new Map<string, { id: string; etapa: Etapa; placa: string | null }[]>();
  const conTramo2 = new Set<string>();
  for (const b of enBloques(misiones)) {
    const [t2, tr] = await Promise.all([
      todasLasFilas((d, h) => supabase.from('asignaciones').select('id, mision_id, etapa, vehiculo:vehiculos(placa)').in('mision_id', b).gte('tramo', 2)
        .neq('etapa', 'cancelado').order('id').range(d, h)),
      todasLasFilas((d, h) => supabase.from('tramos').select('id, mision_id').in('mision_id', b).gte('numero', 2).order('id').range(d, h)),
    ]);
    if (t2.error || tr.error) return { camiones: [], error: t2.error ?? tr.error };
    for (const x of t2.filas as unknown as { id: string; mision_id: string; etapa: Etapa; vehiculo: Uno<{ placa: string | null }> }[]) {
      siguientes.set(x.mision_id, [...(siguientes.get(x.mision_id) ?? []), { id: x.id, etapa: x.etapa, placa: uno(x.vehiculo)?.placa ?? null }]);
      conTramo2.add(x.mision_id);
    }
    for (const x of tr.filas as { mision_id: string }[]) conTramo2.add(x.mision_id);
  }

  // Estado del viaje: con transbordo, el del camión que sigue (el menos avanzado).
  const estadoDe = (a: FilaAsignacion): { estado: EstadoDespacho; fronteraId: string | null } => {
    const transbordo = conTramo2.has(a.mision_id);
    if (transbordo && (a.etapa === 'entregado' || a.llegada_transbordo)) {
      const sig = (siguientes.get(a.mision_id) ?? []).sort((x, y) => ORDEN[x.etapa] - ORDEN[y.etapa])[0];
      if (!sig || ORDEN[sig.etapa] < ORDEN.en_ruta) return { estado: 'transbordo', fronteraId: null };
      return { estado: sig.etapa as EstadoDespacho, fronteraId: sig.etapa === 'en_frontera' ? sig.id : null };
    }
    return { estado: a.etapa as EstadoDespacho, fronteraId: a.etapa === 'en_frontera' ? a.id : null };
  };
  const estados = new Map(asignaciones.map((a) => [a.id, estadoDe(a)]));

  // Desde cuándo está en frontera: el último paso a «en frontera» del camión que está ahí.
  const enFrontera = [...new Set([...estados.values()].map((e) => e.fronteraId).filter((x): x is string => !!x))];
  const fronteraDesde = new Map<string, string>();
  for (const b of enBloques(enFrontera)) {
    const { filas, error } = await todasLasFilas((d, h) => supabase.from('eventos').select('id, asignacion_id, ocurrido_en')
      .eq('tipo', 'cambio_etapa').eq('etapa_nueva', 'en_frontera').in('asignacion_id', b).order('id').range(d, h));
    if (error) return { camiones: [], error };
    for (const x of filas as { asignacion_id: string; ocurrido_en: string }[]) {
      const prev = fronteraDesde.get(x.asignacion_id);
      if (!prev || x.ocurrido_en > prev) fronteraDesde.set(x.asignacion_id, x.ocurrido_en);
    }
  }

  const camiones = asignaciones.map((a): CamionDespacho => {
    const m = uno(a.mision);
    const pedido = uno(uno(m?.envio ?? null)?.pedido ?? null);
    const destino = uno(m?.destino ?? null);
    const prod = uno(m?.producto ?? null);
    const e = estados.get(a.id)!;
    const propias = lineas.get(a.id) ?? [];
    return {
      id: a.id, mision_id: a.mision_id, salida: s.salidas.get(a.id)!, etapa: a.etapa,
      toneladas_cargadas: a.toneladas_cargadas == null ? null : Number(a.toneladas_cargadas),
      toneladas_declaradas: a.toneladas_declaradas == null ? null : Number(a.toneladas_declaradas),
      ticket_balanza: a.ticket_balanza, peso_bruto_kg: a.peso_bruto_kg == null ? null : Number(a.peso_bruto_kg), tara_kg: a.tara_kg == null ? null : Number(a.tara_kg),
      precinto: a.precinto, placa: uno(a.vehiculo)?.placa ?? null, transportista_id: a.transportista_id, transportista: uno(a.transportista)?.razon_social ?? null,
      chofer: uno(a.conductor)?.nombre ?? null,
      mision: m?.codigo ?? '—', factura: m?.factura ?? null, guia: m?.guia ?? null, dex: m?.dex ?? null,
      cliente_id: m?.cliente_id ?? null, cliente: uno(m?.cliente ?? null)?.razon_social ?? '—',
      destino_id: m?.destino_id ?? null, destino: destino?.nombre ?? '—', pais: destino?.pais?.trim() || null,
      pedido: pedido?.codigo ?? null, orden_compra: pedido?.orden_compra ?? null, incoterm: pedido?.incoterm ?? null,
      // Sin lotes registrados: una línea con el producto de la misión.
      lineas: propias.length ? propias : [{ producto_id: m?.producto_id ?? null, producto: prod?.nombre ?? '—', presentacion: presentacionSugerida(prod?.presentacion ?? null), lote: null, unidades: null, kg: null }],
      transbordo: conTramo2.has(a.mision_id),
      sigueEn: (siguientes.get(a.mision_id) ?? []).map((x) => x.placa).filter((x): x is string => !!x),
      estado: e.estado, enFronteraDesde: e.fronteraId ? fronteraDesde.get(e.fronteraId) ?? null : null,
    };
  });
  return { camiones };
}

/** Envíos del Programa con fecha de carga en el rango (confirmados, sin los cancelados ni los planificados). */
export async function cargarProgramado(supabase: Cliente, desde: string, hasta: string): Promise<{ envios: Programado[]; error?: string }> {
  const { filas, error } = await todasLasFilas((d, h) => supabase.from('programa_envios')
    .select('id, toneladas, pedido:pedidos(cliente_id, producto_id, destino_id, presentacion, destino:ubicaciones(pais))')
    .gte('fecha_carga_planificada', desde).lte('fecha_carga_planificada', hasta).in('estado', ['pendiente', 'en_curso', 'cumplido'])
    .order('id').range(d, h));
  if (error) return { envios: [], error };
  return {
    envios: (filas as unknown as { id: string; toneladas: number; pedido: Uno<{ cliente_id: string | null; producto_id: string | null; destino_id: string | null; presentacion: string | null; destino: Uno<{ pais: string | null }> }> }[])
      .map((e) => {
        const p = uno(e.pedido);
        return { id: e.id, toneladas: Number(e.toneladas) || 0, cliente_id: p?.cliente_id ?? null, producto_id: p?.producto_id ?? null, destino_id: p?.destino_id ?? null,
          pais: uno(p?.destino ?? null)?.pais?.trim() || null, presentacion: p?.presentacion ?? null };
      }),
  };
}

export interface OpcionesDespacho { productos: Opcion[]; clientes: Opcion[]; destinos: Opcion[]; transportistas: Opcion[]; paises: string[] }

/** Listas de los filtros (el comercial ve solo sus clientes). */
export async function opcionesDespacho(supabase: Cliente): Promise<OpcionesDespacho> {
  const [p, c, u, t] = await Promise.all([
    supabase.from('productos').select('id, nombre, codigo').eq('activo', true).order('nombre').limit(1000),
    supabase.from('clientes').select('id, razon_social, pais').order('razon_social').limit(1000),
    supabase.from('ubicaciones').select('id, nombre, ciudad, pais').eq('activo', true).order('nombre').limit(1000),
    supabase.from('transportistas').select('id, razon_social').order('razon_social').limit(1000),
  ]);
  const destinos = ((u.data ?? []) as { id: string; nombre: string; ciudad: string | null; pais: string | null }[]);
  return {
    productos: ((p.data ?? []) as { id: string; nombre: string; codigo: string | null }[]).map((x) => ({ id: x.id, nombre: x.nombre, detalle: x.codigo ?? undefined })),
    clientes: ((c.data ?? []) as { id: string; razon_social: string; pais: string | null }[]).map((x) => ({ id: x.id, nombre: x.razon_social, detalle: x.pais ?? undefined })),
    destinos: destinos.map((x) => ({ id: x.id, nombre: x.nombre, detalle: [x.ciudad, x.pais].filter(Boolean).join(' · ') || undefined })),
    transportistas: ((t.data ?? []) as { id: string; razon_social: string }[]).map((x) => ({ id: x.id, nombre: x.razon_social })),
    paises: [...new Set(destinos.map((x) => x.pais?.trim()).filter((x): x is string => !!x))].sort(),
  };
}

/** Todo lo que usan la pantalla, el Excel y el PDF, con los mismos filtros. */
export async function cargarReporteDespachos(supabase: Cliente, f: FiltrosDespacho) {
  const [d, p, opciones] = await Promise.all([cargarDespachos(supabase, f.desde, f.hasta), cargarProgramado(supabase, f.desde, f.hasta), opcionesDespacho(supabase)]);
  const filas = aplicarFiltros(d.camiones, f);
  return { filas, t: totales(filas), programado: toneladasProgramadas(p.envios, f), opciones, error: d.error ?? p.error };
}

/** Nombre de quien genera el reporte (para el PDF, el Excel y la impresión). */
export async function nombreAutor(supabase: Cliente): Promise<string> {
  const { data: u } = await supabase.auth.getUser();
  if (!u.user) return '—';
  const { data } = await supabase.from('usuarios').select('nombre').eq('id', u.user.id).maybeSingle();
  return (data as { nombre: string | null } | null)?.nombre || u.user.email || '—';
}
