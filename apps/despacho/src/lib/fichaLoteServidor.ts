import { detalleError } from '@/lib/errores';
import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { claveDe, type ItemExpediente } from './documentos';
import { SELECT_PRUEBA, type PruebaEntrega } from './entrega';
import { salidaDeEventos } from './salidasServidor';
import { cargarTransbordo, type DatosTransbordo } from './transbordoServidor';
import type { Presentacion } from './lotes';

type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);

/** Un camión de la misión en la ficha del lote. */
export interface CamionFicha {
  id: string;
  tramo: number;
  etapa: string;
  placa: string;
  transportista: string;
  chofer: string;
  precinto: string | null;
  ticket_balanza: string | null;
  neto_kg: number | null;
  llegada_fabrica: string | null;
  inicio_carga: string | null;
  fin_carga: string | null;
  liberado_en: string | null;
  salida: string | null;
  entrega: string | null;
  /** Lo que lleva de este lote (null: el camión no tiene el lote registrado). */
  lote: { presentacion: Presentacion; unidades: number | null; kg: number } | null;
  inspeccion: { resultado: 'aprobado' | 'rechazado'; realizada_en: string; inspector: string | null; rechazos: number } | null;
}

export interface NovedadFicha { asignacion_id: string; ocurrido_en: string; tipo: string; detalle: Record<string, unknown> }
export interface DocumentoFicha { clave: string; numero: string | null; creado_en: string; asignacion_id: string | null }

export interface MisionFicha {
  id: string;
  codigo: string;
  etapa: string;
  cliente: string;
  destino: string;
  pais: string;
  factura: string | null;
  ultimoTramo: number;
  camiones: CamionFicha[];
  pruebas: PruebaEntrega[];
  documentos: DocumentoFicha[];
  faltan: ItemExpediente[];
  novedades: NovedadFicha[];
}

export interface FichaLote {
  lote: string;
  producto: string;
  producto_id: string;
  fecha_produccion: string | null;
  misiones: MisionFicha[];
  transbordo: DatosTransbordo | null;
}

/**
 * Historia completa de un lote: camiones de fábrica, transbordo, entrega, documentos y novedades
 * de cada misión en que salió. Lee con las reglas de acceso de la base (comercial ve solo sus clientes).
 */
export async function cargarFichaLote(lote: string, productoId?: string): Promise<{
  ficha: FichaLote | null; opciones?: { id: string; nombre: string }[]; error?: string;
}> {
  const supabase = await crearClienteServidor();
  const { data: filas, error } = await supabase.from('cargas_lote')
    .select('asignacion_id, producto_id, presentacion, unidades, kg, fecha_produccion, producto:productos(nombre)')
    .eq('lote', lote.trim().toUpperCase());
  if (error) return { ficha: null, error: detalleError(error) };
  type FilaLote = { asignacion_id: string; producto_id: string; presentacion: Presentacion; unidades: number | null; kg: number; fecha_produccion: string | null; producto: Uno<{ nombre: string }> };
  const todas = (filas ?? []) as unknown as FilaLote[];
  // El mismo número de lote en dos productos: la persona elige cuál.
  const productos = new Map(todas.map((l) => [l.producto_id, uno(l.producto)?.nombre ?? '—']));
  if (!productoId && productos.size > 1) return { ficha: null, opciones: [...productos].map(([id, nombre]) => ({ id, nombre })) };
  const elegido = productoId ?? [...productos.keys()][0];
  const lotes = todas.filter((l) => l.producto_id === elegido);
  if (lotes.length === 0) return { ficha: null };
  const delLote = new Map<string, { presentacion: Presentacion; unidades: number | null; kg: number }>();
  for (const l of lotes) {
    const prev = delLote.get(l.asignacion_id);
    delLote.set(l.asignacion_id, prev
      ? { presentacion: prev.presentacion, unidades: (prev.unidades ?? 0) + (l.unidades ?? 0) || null, kg: Number(prev.kg) + Number(l.kg) }
      : { presentacion: l.presentacion, unidades: l.unidades, kg: Number(l.kg) });
  }

  // Misiones de esos camiones (las reglas de la base filtran las que la persona no puede ver).
  const { data: conLote, error: e1 } = await supabase.from('asignaciones').select('mision_id').in('id', [...delLote.keys()]);
  if (e1) return { ficha: null, error: detalleError(e1) };
  const idsMision = [...new Set((conLote ?? []).map((a) => a.mision_id as string))];
  const [mis, asig] = await Promise.all([
    supabase.from('misiones')
      .select('id, codigo, etapa, factura, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre, pais)')
      .in('id', idsMision),
    supabase.from('asignaciones')
      .select('id, mision_id, tramo, etapa, precinto, ticket_balanza, peso_bruto_kg, tara_kg, toneladas_cargadas, llegada_fabrica, inicio_carga, fin_carga, liberado_en, vehiculo:vehiculos(placa), transportista:transportistas(razon_social), conductor:conductores(nombre)')
      .in('mision_id', idsMision).neq('etapa', 'cancelado'),
  ]);
  const e2 = mis.error ?? asig.error;
  if (e2) return { ficha: null, error: detalleError(e2) };
  type FilaMision = { id: string; codigo: string; etapa: string; factura: string | null; cliente: Uno<{ razon_social: string }>; destino: Uno<{ nombre: string; pais: string }> };
  type FilaAsig = {
    id: string; mision_id: string; tramo: number | null; etapa: string; precinto: string | null; ticket_balanza: string | null;
    peso_bruto_kg: number | null; tara_kg: number | null; toneladas_cargadas: number | null; llegada_fabrica: string | null;
    inicio_carga: string | null; fin_carga: string | null; liberado_en: string | null;
    vehiculo: Uno<{ placa: string }>; transportista: Uno<{ razon_social: string }>; conductor: Uno<{ nombre: string }>;
  };
  const misiones = (mis.data ?? []) as unknown as FilaMision[];
  const visibles = new Set(misiones.map((m) => m.id));
  const camiones = ((asig.data ?? []) as unknown as FilaAsig[]).filter((a) => visibles.has(a.mision_id));
  if (misiones.length === 0) return { ficha: null };
  const ids = camiones.map((a) => a.id);

  const [ev, ins, pru, docs, transbordo, expedientes] = await Promise.all([
    supabase.from('eventos').select('asignacion_id, tipo, etapa_nueva, ocurrido_en, detalle')
      .in('asignacion_id', ids).in('tipo', ['cambio_etapa', 'incidencia', 'emergencia']).order('ocurrido_en'),
    supabase.from('inspecciones_camion').select('asignacion_id, resultado, realizada_en, inspector_nombre').in('asignacion_id', ids).order('realizada_en'),
    supabase.from('pruebas_entrega').select(SELECT_PRUEBA).in('asignacion_id', ids),
    supabase.from('documentos').select('mision_id, tipo, etiqueta, numero, creado_en, asignacion_id')
      .in('mision_id', [...visibles]).is('reemplazado_por', null).order('creado_en'),
    cargarTransbordo(supabase, ids),
    Promise.all(misiones.map((m) => supabase.rpc('expediente_mision', { p_mision: m.id }))),
  ]);
  const e3 = ev.error ?? ins.error ?? pru.error ?? docs.error;
  if (e3) return { ficha: null, error: detalleError(e3) };

  type FilaEvento = { asignacion_id: string; tipo: string; etapa_nueva: string | null; ocurrido_en: string; detalle: Record<string, unknown> | null };
  const eventos = (ev.data ?? []) as FilaEvento[];
  const salida = new Map<string, string>();
  const entrega = new Map<string, string>();
  const etapasDe = new Map<string, { etapa: string; ocurrido_en: string }[]>();
  for (const e of eventos) {
    if (e.tipo !== 'cambio_etapa' || !e.etapa_nueva) continue;
    etapasDe.set(e.asignacion_id, [...(etapasDe.get(e.asignacion_id) ?? []), { etapa: e.etapa_nueva, ocurrido_en: e.ocurrido_en }]);
    if (e.etapa_nueva === 'entregado') entrega.set(e.asignacion_id, e.ocurrido_en);
  }
  // Salida: primer «en ruta» o posterior; si no hay, su «cargado» (R2a, QA-R12).
  for (const [id, lista] of etapasDe) {
    const s = salidaDeEventos(lista);
    if (s) salida.set(id, s);
  }
  type FilaInsp = { asignacion_id: string; resultado: 'aprobado' | 'rechazado'; realizada_en: string; inspector_nombre: string | null };
  const inspecciones = (ins.data ?? []) as FilaInsp[];
  const pruebas = (pru.data ?? []) as unknown as PruebaEntrega[];
  type FilaDoc = { mision_id: string; tipo: string; etiqueta: string | null; numero: string | null; creado_en: string; asignacion_id: string | null };
  const documentos = (docs.data ?? []) as FilaDoc[];

  const fichaMisiones: MisionFicha[] = misiones.map((m, i) => {
    const propios = camiones.filter((a) => a.mision_id === m.id);
    const ultimoTramo = Math.max(1, ...propios.map((a) => a.tramo ?? 1));
    const destino = uno(m.destino);
    // En cada tramo: los camiones con el lote; si en un tramo ninguno lo tiene registrado
    // (transbordo sin conteo), todos los de ese tramo, porque el lote va en alguno de ellos.
    const conLoteEn = new Set(propios.filter((a) => delLote.has(a.id)).map((a) => a.tramo ?? 1));
    const muestra = propios.filter((a) => delLote.has(a.id) || ((a.tramo ?? 1) > 1 && !conLoteEn.has(a.tramo ?? 1)));
    return {
      id: m.id, codigo: m.codigo, etapa: m.etapa, factura: m.factura, cliente: uno(m.cliente)?.razon_social ?? '—',
      destino: destino?.nombre ?? '—', pais: destino?.pais ?? 'BO', ultimoTramo,
      camiones: muestra
        .map((a) => {
          const insp = inspecciones.filter((x) => x.asignacion_id === a.id);
          const ultima = insp.filter((x) => x.resultado === 'aprobado').at(-1) ?? insp.at(-1) ?? null;
          const neto = a.peso_bruto_kg != null && a.tara_kg != null ? Number(a.peso_bruto_kg) - Number(a.tara_kg)
            : a.toneladas_cargadas != null ? Number(a.toneladas_cargadas) * 1000 : null;
          return {
            id: a.id, tramo: a.tramo ?? 1, etapa: a.etapa, placa: uno(a.vehiculo)?.placa ?? '—',
            transportista: uno(a.transportista)?.razon_social ?? '—', chofer: uno(a.conductor)?.nombre ?? '—',
            precinto: a.precinto, ticket_balanza: a.ticket_balanza, neto_kg: (a.tramo ?? 1) === 1 ? neto : null,
            llegada_fabrica: a.llegada_fabrica, inicio_carga: a.inicio_carga, fin_carga: a.fin_carga, liberado_en: a.liberado_en,
            salida: salida.get(a.id) ?? null, entrega: entrega.get(a.id) ?? null, lote: delLote.get(a.id) ?? null,
            inspeccion: ultima ? {
              resultado: ultima.resultado, realizada_en: ultima.realizada_en, inspector: ultima.inspector_nombre,
              rechazos: insp.filter((x) => x.resultado === 'rechazado').length,
            } : null,
          };
        })
        .sort((x, y) => x.tramo - y.tramo || (x.salida ?? '').localeCompare(y.salida ?? '')),
      pruebas: pruebas.filter((p) => muestra.some((a) => a.id === p.asignacion_id && (a.tramo ?? 1) === ultimoTramo)),
      documentos: documentos.filter((d) => d.mision_id === m.id)
        .map((d) => ({ clave: claveDe(d.tipo, d.etiqueta), numero: d.numero, creado_en: d.creado_en, asignacion_id: d.asignacion_id })),
      faltan: ((expedientes[i]?.data ?? []) as ItemExpediente[]).filter((x) => !x.tiene && x.momento !== 'embarque'),
      novedades: eventos
        .filter((e) => e.tipo !== 'cambio_etapa' && propios.some((a) => a.id === e.asignacion_id))
        .map((e) => ({ asignacion_id: e.asignacion_id, ocurrido_en: e.ocurrido_en, tipo: e.tipo, detalle: e.detalle ?? {} })),
    };
  }).sort((a, b) => (a.camiones[0]?.salida ?? '9').localeCompare(b.camiones[0]?.salida ?? '9'));

  return {
    ficha: {
      lote: lote.trim().toUpperCase(), producto: uno(lotes[0]!.producto)?.nombre ?? '—', producto_id: elegido!,
      fecha_produccion: lotes.find((l) => l.fecha_produccion)?.fecha_produccion ?? null,
      misiones: fichaMisiones, transbordo,
    },
  };
}
