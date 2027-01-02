import 'server-only';
import { contextoAnalisis, nombresAnalisis, quien } from '@/lib/analisisServidor';
import { rubrosDelProducto, type FichaRubros } from '@/lib/calidadOperativaServidor';
import { kilos, momento, numero } from '@/lib/analisis';
import type { Ingreso } from '@/lib/analisisHistorial';
import { COLUMNA_RUBRO, esMateriaPrima, NOMBRE_DECISION, placaTexto, textoProblemasGuardados, type Recepcion, type Rubro } from '@/lib/recepciones';

export interface Entrada {
  id: string; ingrediente: boolean; hecha: boolean; estado: string; producto: string; lote: string | null; loteId: string | null; ticket: string; placa: string; proveedor: string; peso: string; entrada: string;
  /** La decide Báscula al pesar la salida, o ya no admite evaluación aquí. */
  nota: string | null; bitacora: { en: string; quien: string; texto: string }[]; retencion: { en: string; quien: string; motivo: string } | null; decididaPor: string | null;
  /** La decisión registrada, con su fuente, fecha y responsable. Si dos registros se contradicen, las evidencias de ambos. */
  ingreso: { linea: string | null; revisar: string | null; evidencias: string[] } | null;
}
export interface DatosRecepcion { entradas: Entrada[]; ficha: FichaRubros | null; fichaVersion: number | null; elegida: string | null }

const SEL = '*, proveedor:proveedores(codigo, nombre, zona), producto:productos(nombre), lote:lotes_producidos(id, codigo, estado, clase)';
type Fila = Omit<Recepcion, 'lote'> & { lote: { id: string; codigo: string; estado: string; clase: string } | null };
const DECISION: Record<string, string> = { aceptado: 'Aceptado', condicion: 'Aceptado con condición', retenido: 'Retenido', rechazado: 'Rechazado' };
const CERT: Record<string, string> = { pendiente: 'pendiente', revisado: 'revisado', observado: 'observado' };

/** Entradas de Báscula: lo pendiente de evaluar y lo ya decidido, con sus antecedentes. */
export async function cargarRecepcionAnalisis(pedida: string | null): Promise<DatosRecepcion> {
  const { supabase } = await contextoAnalisis();
  const nombres = await nombresAnalisis();
  const [camiones, cuarentena, recientes, una] = await Promise.all([
    supabase.from('recepciones_planta').select(SEL).eq('estado', 'en_planta').is('anulada_en', null).in('tipo', ['materia_prima', 'soya']).order('entrada_en').limit(100),
    supabase.from('lotes_producidos').select('id').eq('clase', 'aditivo').in('estado', ['en_analisis', 'retenido']).limit(200),
    supabase.from('recepciones_planta').select(SEL).is('anulada_en', null).in('tipo', ['materia_prima', 'soya', 'aditivo']).order('fecha', { ascending: false }).limit(200),
    pedida ? supabase.from('recepciones_planta').select(SEL).eq('id', pedida).maybeSingle() : Promise.resolve({ data: null }),
  ]);
  const lotes = ((cuarentena.data ?? []) as { id: string }[]).map((l) => l.id);
  const ing = lotes.length ? await supabase.from('recepciones_planta').select(SEL).in('lote_id', lotes).is('anulada_en', null) : { data: [] };
  const mapa = new Map<string, Fila>();
  for (const r of [...(camiones.data ?? []), ...(ing.data ?? []), ...(una.data ? [una.data] : []), ...(recientes.data ?? [])] as unknown as Fila[]) mapa.set(r.id, r);
  const filas = [...mapa.values()]; const ids = filas.map((r) => r.id); const lids = filas.map((r) => r.lote?.id).filter((x): x is string => !!x);
  const [ev, an, ce, ig] = await Promise.all([
    ids.length ? supabase.from('calidad_recepciones').select('*').in('recepcion_id', ids).order('creado_en', { ascending: false }) : Promise.resolve({ data: [] }),
    ids.length ? supabase.from('ana_recepciones').select('*').in('recepcion_id', ids).order('creado_en', { ascending: false }) : Promise.resolve({ data: [] }),
    lids.length ? supabase.from('cambios_estado_lote').select('lote_id, estado_nuevo, motivo, creado_en, registrado_por, tipo').in('lote_id', lids).order('creado_en', { ascending: false }).limit(1000) : Promise.resolve({ data: [] }),
    ids.length ? supabase.rpc('ana_ingresos', { p_recepciones: ids }) : Promise.resolve({ data: {} }),
  ]);
  const ingresos = (ig.data ?? {}) as Record<string, Ingreso | null>; const evidencia = (e: { fuente: string | null; en: string | null; usuario: string | null }) => [e.fuente, e.en && momento(e.en), quien(nombres, e.usuario)].filter(Boolean).join(' · ');
  type R = Record<string, unknown>;
  const entradas = filas.map((r): Entrada => {
    const mp = esMateriaPrima(r.tipo); const suyas = ((an.data ?? []) as R[]).filter((x) => x.recepcion_id === r.id); const evs = ((ev.data ?? []) as R[]).filter((x) => x.recepcion_id === r.id);
    const cambios = r.lote ? ((ce.data ?? []) as R[]).filter((x) => x.lote_id === r.lote!.id && (x.tipo ?? 'estado') === 'estado') : [];
    const f = r as unknown as R;
    const medido = [...Object.entries(COLUMNA_RUBRO).filter(([, c]) => f[c] != null && f[c] !== undefined).map(([k, c]) => `${k === 'danado' ? 'Dañado' : k.charAt(0).toUpperCase() + k.slice(1).replace('_', ' ')} ${numero(f[c] as number)} %`), ...Object.entries(r.calidad ?? {}).map(([k, v]) => `${k.replace(/_/g, ' ')} ${numero(v)}`)];
    const bitacora = [
      ...suyas.map((x) => ({ en: String(x.creado_en), quien: `Calidad · ${quien(nombres, x.registrado_por)}`, texto: [DECISION[String(x.decision)], String(x.referencia), `Muestra ${momento(String(x.tomada_en))}`, x.inspeccion ? `Inspección ${x.inspeccion === 'sin_observaciones' ? 'sin observaciones' : 'con observaciones'}` : null, x.certificado ? `Certificado del proveedor ${CERT[String(x.certificado)]}${x.certificado_numero ? ` · ${x.certificado_numero}` : ''}` : null, x.tardio_motivo ? `Registro tardío: ${x.tardio_motivo}` : null, x.motivo ? String(x.motivo) : null].filter(Boolean).join(' · ') })),
      ...evs.filter((x) => !suyas.some((y) => y.evaluacion_id === x.id)).map((x) => ({ en: String(x.creado_en), quien: `Calidad · ${quien(nombres, x.registrado_por)}`, texto: [NOMBRE_DECISION[x.decision as 'aceptada'], `Muestra ${momento(String(x.tomada_en))}`, x.cambio_motivo && `Cambio: ${x.cambio_motivo}`].filter(Boolean).join(' · ') })),
      ...cambios.map((x) => ({ en: String(x.creado_en), quien: quien(nombres, x.registrado_por, 'Automático'), texto: `Lote ${x.estado_nuevo === 'liberado' ? 'liberado' : x.estado_nuevo === 'retenido' ? 'retenido' : x.estado_nuevo === 'rechazado' ? 'rechazado' : 'en análisis'}${x.motivo ? ` · ${x.motivo}` : ''}` })),
      ...(r.decision ? [{ en: String(r.decision_en ?? r.entrada_en ?? r.fecha), quien: evs.length ? 'Decisión vigente' : 'Báscula', texto: [NOMBRE_DECISION[r.decision], ...medido, r.decision_motivo, ...textoProblemasGuardados(r.problemas)].filter(Boolean).join(' · ') }] : []),
      { en: String(r.entrada_en ?? r.fecha), quien: 'Báscula', texto: `Entrada registrada · ${r.ticket_entrada ?? r.ticket_salida ?? 'sin ticket'}${r.guia ? ` · Guía ${r.guia}` : ''}` },
    ].sort((a, b) => b.en.localeCompare(a.en));
    const cuarentenaLote = r.lote?.estado === 'en_analisis' || r.lote?.estado === 'retenido';
    const pend = mp ? !r.decision && r.estado === 'en_planta' : r.lote?.clase === 'aditivo' && cuarentenaLote;
    const ult = suyas[0]?.decision as string | undefined;
    // La misma lectura que el expediente (AN-05). El cálculo de abajo solo queda por si la base todavía no la ofrece.
    const g = ingresos[r.id];
    const estado = g ? g.texto : mp ? (r.decision ? (r.decision === 'aceptada' ? 'Aceptado' : r.decision === 'condicion' ? 'Aceptado con condición' : 'Rechazado') : ult === 'retenido' ? 'Retenido' : r.evalua_calidad ? 'Por evaluar' : 'En Báscula')
      : r.lote?.estado === 'retenido' ? (ult === 'rechazado' ? 'Rechazado' : 'Retenido') : r.lote?.estado === 'en_analisis' ? 'Cuarentena' : r.lote?.estado === 'liberado' ? (ult === 'condicion' ? 'Aceptado con condición' : 'Aceptado') : r.lote?.estado === 'rechazado' ? 'Rechazado' : 'Sin lote';
    const ret = !mp && r.lote?.estado === 'retenido' ? cambios.find((x) => x.estado_nuevo === 'retenido') : undefined;
    return { id: r.id, ingrediente: !mp, hecha: !pend, estado, producto: r.producto?.nombre ?? 'Sin producto', lote: r.lote?.codigo ?? null, loteId: r.lote?.id ?? null, ticket: r.ticket_entrada ?? r.ticket_salida ?? 'Sin ticket', placa: placaTexto(r.placa), proveedor: r.proveedor?.nombre ?? 'Sin proveedor',
      peso: r.neto_kg != null ? `${kilos(r.neto_kg)} neto` : `${kilos(r.bruto_kg)} bruto`, entrada: r.entrada_en ?? r.fecha,
      nota: mp && pend && !r.evalua_calidad ? 'Báscula no dejó esta entrada para Calidad: la muestra y la decisión se registran al pesar la salida.' : null,
      bitacora, retencion: ret ? { en: String(ret.creado_en), quien: quien(nombres, ret.registrado_por, 'Automático'), motivo: String(ret.motivo ?? '') } : null, ingreso: g ? { linea: g.fuente ? evidencia(g) : null, revisar: g.revisar, evidencias: g.evidencias.map((e) => `${e.texto} · ${evidencia(e)}${e.motivo ? ` · ${e.motivo}` : ''}`) } : null, decididaPor: r.decision ? (evs.length || suyas.length ? 'Calidad' : 'Báscula') : suyas.length ? 'Calidad' : null };
  });
  const elegida = pedida && mapa.has(pedida) ? pedida : null;
  const abierta = entradas.find((e) => e.id === elegida) ?? null;
  const de = abierta ?? entradas.find((e) => !e.hecha && !e.ingrediente) ?? null;
  const fila = de ? mapa.get(de.id)! : null;
  const [ficha, version] = fila && !de!.ingrediente && !de!.hecha ? await Promise.all([rubrosDelProducto(supabase, fila.producto_id), supabase.from('ana_fichas').select('version').eq('producto_id', fila.producto_id).eq('estado', 'vigente').maybeSingle()]) : [null, null];
  return { entradas, ficha, fichaVersion: (version?.data as { version: number } | null)?.version ?? null, elegida };
}
