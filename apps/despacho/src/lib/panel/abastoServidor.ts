import 'server-only';
import { sumarDias } from '@/lib/planProduccion';
import { completas } from '@/lib/paginar';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { DatosAbasto, HisAbasto, LineaAbasto, InternoAbasto, OrdenAbasto, PrecioAbasto, RecepcionAbasto, TurnoAbasto } from './almacen';
import { num } from './modelo';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);
const diaBo = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);
const bloques = <T,>(xs: T[]) => Array.from({ length: Math.ceil(xs.length / 100) }, (_, i) => xs.slice(i * 100, i * 100 + 100));
/** Días de historia que se miran en Materiales. */
export const DIAS_HISTORIA = 90;

/** Lo propio de Materiales y abastecimiento (01.03-B). Lo llama `leerAlmacen`, que ya comprobó el permiso y que no haya un conteo a ciegas. Solo lecturas. */
export async function leerAbasto(supabase: Cliente, hoy: string, lotes: string[], veCostos: boolean, generados: string[] = []): Promise<Omit<DatosAbasto, 'usos'>> {
  const desde = sumarDias(hoy, -DIAS_HISTORIA), si = (r: { data: unknown; error: unknown }) => !r.error && r.data === true;
  const [tu, ev, pt, li, ar, tes, re, mo, hc, pr, pa, an, bb] = await Promise.all([
    completas((x, y) => supabase.from('turnos_planta').select('id, linea_id, fecha, estado, plantilla:turnos_plantilla!turnos_planta_turno_id_fkey(nombre), abre:jefes_turno!turnos_planta_jefe_apertura_id_fkey(nombre), cierra:jefes_turno!turnos_planta_jefe_cierre_id_fkey(nombre)').gte('fecha', desde).order('id').range(x, y)),
    completas((x, y) => supabase.from('eventos_turno').select('id, turno_id, tipo, kg, turno:turnos_planta!inner(fecha)').is('anulado_en', null).in('tipo', ['llenado', 'envasado']).gte('turno.fecha', desde).order('id').range(x, y)),
    completas((x, y) => supabase.from('lotes_producidos').select('id, codigo, turno_id').eq('clase', 'terminado').not('turno_id', 'is', null).gte('fecha_produccion', desde).order('id').range(x, y)),
    supabase.from('lineas_planta').select('id, nombre, producto_id, materia_prima_id, registro_produccion, registro_consumo, capacidad_kg_h, factor_capacidad, rendimiento_plan_pct, rechazo_pct').eq('activo', true).order('orden'),
    supabase.from('arribos_mp_programados').select('producto_id, fecha, kg, proveedor').eq('estado', 'programado').order('fecha').limit(500),
    // Sin ese cargo la base devuelve una lista vacía, que se leería como «no hay órdenes»: primero se pregunta si puede verlas.
    supabase.rpc('gestiona_tesoreria'),
    completas((x, y) => supabase.from('recepciones_planta').select('id, fecha, producto_id, proveedor_id, neto_kg, estado, decision, decision_en, guia, lote_id, humedad_pct, impurezas_pct, danado_pct, partido_pct, inmaduro_pct, proveedor:proveedores(nombre, tercero_id)').is('anulada_en', null).gte('fecha', `${sumarDias(hoy, -365)}T00:00:00Z`).order('id').range(x, y)),
    supabase.from('motivos_planta').select('producto_id').eq('destino', 'his_ext').eq('activo', true).not('producto_id', 'is', null), supabase.rpc('his_ext_conciliacion'),
    veCostos ? supabase.from('erp_lotes_soya').select('numero, producto_id, tercero_id, estado, precio_t, moneda, aprobado_en, ref_precio_t, ref_moneda, ref_fuente, revisar_el').order('numero', { ascending: false }).limit(500) : null,
    supabase.from('parametros_analisis').select('id, producto_id, nombre, unidad, minimo, maximo, retiene').eq('activo', true).order('orden').limit(1000),
    Promise.all(bloques(lotes).map((b) => completas((x, y) => supabase.from('analisis_lote').select('id, lote_id, creado_en, valores, fuera_limite').in('lote_id', b).order('creado_en').order('id').range(x, y)))),
    supabase.from('big_bags_subproducto').select('codigo, lote_id, kg_neto, ubicacion, aptitud').is('anulado_en', null).order('codigo').limit(1000),
  ]);
  type Li = { id: string; nombre: string; producto_id: string | null; materia_prima_id: string | null; registro_produccion: string; registro_consumo: string; capacidad_kg_h: number | null; factor_capacidad: number | null; rendimiento_plan_pct: number | null; rechazo_pct: number | null };
  const filas = li.error ? null : ((li.data ?? []) as Li[]), sale = new Map((filas ?? []).map((l) => [l.id, l.registro_produccion === 'estimado' ? 'llenado' : 'envasado']));
  const lineas = filas && filas.map((l): LineaAbasto => ({ id: l.id, nombre: l.nombre, producto_id: l.producto_id, materia_id: l.materia_prima_id, porDia: l.registro_consumo === 'dia', nominal: num(l.capacidad_kg_h), factor: num(l.factor_capacidad), rendimiento: num(l.rendimiento_plan_pct), rechazo: num(l.rechazo_pct) }));
  const turnos = (): TurnoAbasto[] | null => {
    if (tu.error || ev.error || pt.error || !filas) return null;
    type Tu = { id: string; linea_id: string; fecha: string; estado: string; plantilla: Uno<{ nombre: string }>; abre: Uno<{ nombre: string }>; cierra: Uno<{ nombre: string }> };
    const kg = new Map<string, number>(), cods = new Map<string, string[]>();
    for (const e of (ev.data ?? []) as unknown as { turno_id: string; tipo: string; kg: number }[]) { const k = `${e.turno_id}|${e.tipo}`; kg.set(k, (kg.get(k) ?? 0) + Number(e.kg)); }
    for (const l of (pt.data ?? []) as unknown as { codigo: string; turno_id: string }[]) cods.set(l.turno_id, [...(cods.get(l.turno_id) ?? []), l.codigo]);
    // La harina se cuenta al entrar al silo y la soya para leche al llenar el saco: envasar harina después es un traslado.
    return ((tu.data ?? []) as unknown as Tu[]).map((t) => ({ id: t.id, fecha: t.fecha, linea_id: t.linea_id, estado: t.estado, turno: uno(t.plantilla)?.nombre ?? 'Turno', jefe: uno(t.cierra)?.nombre ?? uno(t.abre)?.nombre ?? null, producido: kg.get(`${t.id}|${sale.get(t.linea_id) ?? 'envasado'}`) ?? 0, lotes: (cods.get(t.id) ?? []).sort() }));
  };
  const ordenes = async (): Promise<OrdenAbasto[] | null> => {
    if (!si(tes)) return null;
    const [o, r] = await Promise.all([supabase.from('ordenes_compra').select('id, numero, tercero_id, categoria, fecha, entrega_esperada, estado, moneda, aprobada_en, tercero:terceros(nombre), lineas:oc_lineas(id, numero, descripcion, unidad, cantidad, precio)').in('categoria', ['soya', 'aditivos', 'sacos', 'insumos']).neq('estado', 'anulada').order('fecha', { ascending: false }).limit(300), completas((x, y) => supabase.from('oc_recepciones').select('id, orden_id, linea_id, fecha, cantidad, recepcion_planta_id, planta:recepciones_planta(producto_id)').eq('estado', 'vigente').order('id').range(x, y))]);
    if (o.error || r.error) return null;
    type Oc = { id: string; numero: string; tercero_id: string; categoria: string; fecha: string; entrega_esperada: string | null; estado: string; moneda: string; aprobada_en: string | null; tercero: Uno<{ nombre: string }>; lineas: { id: string; numero: number; descripcion: string; unidad: string; cantidad: number; precio: number }[] | null };
    const rs = (r.data ?? []) as unknown as { orden_id: string; linea_id: string; fecha: string; cantidad: number; recepcion_planta_id: string | null; planta: Uno<{ producto_id: string }> }[];
    return ((o.data ?? []) as unknown as Oc[]).map((x) => ({ id: x.id, numero: x.numero, proveedor: uno(x.tercero)?.nombre ?? 'Sin dato', tercero_id: x.tercero_id, categoria: x.categoria, fecha: x.fecha, espera: x.entrega_esperada, estado: x.estado, aprobada: x.aprobada_en, moneda: x.moneda, lineas: [...(x.lineas ?? [])].sort((p, q) => p.numero - q.numero).map((l) => { const suyas = rs.filter((y) => y.linea_id === l.id); return { texto: l.descripcion, unidad: l.unidad, pedido: Number(l.cantidad), recibido: suyas.reduce((s, y) => s + Number(y.cantidad), 0), precio: veCostos ? num(l.precio) : null, entregas: suyas.map((y) => ({ fecha: y.fecha, cantidad: Number(y.cantidad), recepcion: y.recepcion_planta_id })), productos: [...new Set(suyas.flatMap((y) => uno(y.planta)?.producto_id ?? []))] }; }) }));
  };
  const idHis = ((mo.data ?? []) as { producto_id: string }[])[0]?.producto_id, propios = [...new Set([...generados, ...(idHis ? [idHis] : [])])];
  /** Lo que entra y sale de cada material que genera la planta, con el día de su turno. */
  const internos = async (): Promise<InternoAbasto[] | null> => {
    if (!propios.length) return []; const m = await completas((x, y) => supabase.from('movimientos_lote').select('id, tipo, kg, creado_en, lote:lotes_producidos!inner(producto_id), evento:eventos_turno(turno:turnos_planta(fecha))').in('lote.producto_id', propios).gte('creado_en', `${sumarDias(desde, -3)}T00:00:00Z`).order('id').range(x, y));
    type Mv = { tipo: string; kg: number; creado_en: string; lote: Uno<{ producto_id: string }>; evento: Uno<{ turno: Uno<{ fecha: string }> }> };
    return m.error ? null : propios.map((p) => ({ producto_id: p, movimientos: ((m.data ?? []) as unknown as Mv[]).filter((x) => uno(x.lote)?.producto_id === p).map((x) => ({ fecha: uno(uno(x.evento)?.turno ?? null)?.fecha ?? diaBo(x.creado_en), tipo: x.tipo, kg: Number(x.kg) })) }));
  };
  const his = (xs: InternoAbasto[] | null): HisAbasto | null => {
    if (mo.error) return { producto_id: '', movimientos: null, pendiente: null }; const id = idHis; if (!id) return null;
    type Hc = { total_kg: number; his_max_kg: number; his: { silo: string | null }; soya: { silo: string | null; saldo_kg: number }; turnos: { turno_id: string; fecha: string; turno: string | null; responsable: string | null; pendiente_kg: number }[] };
    const c = hc.error ? null : (hc.data as Hc | null);
    return { producto_id: id, movimientos: xs?.find((x) => x.producto_id === id)?.movimientos ?? null, pendiente: c && { total: Number(c.total_kg) || 0, tope: Number(c.his_max_kg) || 0, silo: c.his?.silo ?? null, silo_soya: c.soya?.silo ?? null, soya: Number(c.soya?.saldo_kg) || 0, turnos: (c.turnos ?? []).map((t) => ({ id: t.turno_id, fecha: t.fecha, turno: t.turno ?? 'Turno', responsable: t.responsable, kg: Number(t.pendiente_kg) })) } };
  };
  const precios = (): PrecioAbasto[] | null => {
    if (!pr || pr.error) return null;
    type Pr = { numero: number; producto_id: string; tercero_id: string | null; estado: string; precio_t: number | null; moneda: string | null; ref_precio_t: number | null; ref_moneda: string | null; ref_fuente: string | null; revisar_el: string | null };
    return ((pr.data ?? []) as Pr[]).flatMap((x): PrecioAbasto[] => [...(x.estado === 'aprobado' && num(x.precio_t) && x.moneda ? [{ producto_id: x.producto_id, tercero_id: x.tercero_id, precio_t: Number(x.precio_t), moneda: x.moneda, tipo: 'aprobado' as const, de: `Compra ${x.numero}`, revisar: null }] : []), ...(num(x.ref_precio_t) && x.ref_moneda ? [{ producto_id: x.producto_id, tercero_id: x.tercero_id, precio_t: Number(x.ref_precio_t), moneda: x.ref_moneda, tipo: 'referencia' as const, de: x.ref_fuente ?? 'Referencia sin fuente', revisar: x.revisar_el }] : [])]);
  };
  /** La última decisión de una persona sobre cada lote recibido, también los que ya se consumieron: sin ella no se sabe desde cuándo se pudieron usar. */
  const dictamenes = async (): Promise<Map<string, { estado: string; en: string }> | null> => {
    const ids = [...new Set(((re.data ?? []) as unknown as { lote_id: string | null }[]).flatMap((x) => x.lote_id ?? []))], xs = await Promise.all(bloques(ids).map((b) => completas((x, y) => supabase.from('cambios_estado_lote').select('id, lote_id, estado_nuevo, creado_en').eq('automatico', false).in('lote_id', b).order('creado_en').order('id').range(x, y))));
    return re.error || xs.some((x) => x.error) ? null : new Map(xs.flatMap((x) => (x.data ?? []) as unknown as { lote_id: string; estado_nuevo: string; creado_en: string }[]).map((x) => [x.lote_id, { estado: x.estado_nuevo, en: x.creado_en }]));
  };
  const recepciones = (dic: Awaited<ReturnType<typeof dictamenes>>): RecepcionAbasto[] | null => {
    if (re.error) return null;
    type Re = { id: string; fecha: string; producto_id: string; proveedor_id: string | null; neto_kg: number | null; estado: string; decision: string | null; decision_en: string | null; guia: string | null; lote_id: string | null; proveedor: Uno<{ nombre: string; tercero_id: string | null }> } & Record<string, number | null>;
    const rubros = [['humedad_pct', 'Humedad'], ['impurezas_pct', 'Impurezas'], ['danado_pct', 'Dañado'], ['partido_pct', 'Partido'], ['inmaduro_pct', 'Inmaduro']] as const;
    return ((re.data ?? []) as unknown as Re[]).map((x) => ({ id: x.id, fecha: x.fecha, producto_id: x.producto_id, proveedor_id: x.proveedor_id, proveedor: uno(x.proveedor)?.nombre ?? 'Sin dato', tercero_id: uno(x.proveedor)?.tercero_id ?? null, neto: num(x.neto_kg), estado: x.estado, decision: x.decision, decidida: x.decision_en, ...(dic ? { dictamen: (x.lote_id && dic.get(x.lote_id)) || null } : {}), guia: x.guia, lote_id: x.lote_id, resultados: rubros.flatMap(([k, que]) => { const v = num(x[k]); return v === null ? [] : [{ que, valor: v }]; }) })).sort((p, q) => q.fecha.localeCompare(p.fecha));
  };
  type Pa = { id: string; producto_id: string; nombre: string; unidad: string | null; minimo: number | null; maximo: number | null; retiene: boolean };
  const ps = (pa.data ?? []) as Pa[], nombre = new Map(ps.map((p) => [p.id, p])), resultados = (): DatosAbasto['resultados'] => {
    if (pa.error || an.some((q) => q.error)) return null;
    const m = new Map<string, { en: string; valores: { que: string; valor: string }[]; fuera: string[] }>();
    // Vienen por fecha: queda el último análisis de cada lote.
    for (const x of an.flatMap((q) => (q.data ?? []) as unknown as { lote_id: string; creado_en: string; valores: Record<string, unknown> | null; fuera_limite: string[] | null }[])) m.set(x.lote_id, { en: x.creado_en, valores: Object.entries(x.valores ?? {}).flatMap(([k, v]) => { const p = nombre.get(k); return p && v !== null && v !== '' ? [{ que: p.nombre, valor: typeof v === 'boolean' ? (v ? 'Sí' : 'No') : `${String(v).replace('.', ',')}${p.unidad ? ` ${p.unidad}` : ''}` }] : []; }), fuera: x.fuera_limite ?? [] });
    return m;
  };
  const [oc, it, dic] = await Promise.all([ordenes(), internos(), dictamenes()]);
  return {
    turnos: turnos(), lineas, arribos: ar.error ? null : ((ar.data ?? []) as { producto_id: string; fecha: string; kg: number; proveedor: string | null }[]).map((x) => ({ ...x, kg: Number(x.kg) })), ordenes: oc, recepciones: recepciones(dic), his: his(it), internos: it, precios: precios(), veCostos,
    limites: pa.error ? null : ps.map((p) => ({ producto_id: p.producto_id, nombre: p.nombre, unidad: p.unidad, minimo: num(p.minimo), maximo: num(p.maximo), retiene: p.retiene })), resultados: resultados(), bultos: bb.error ? null : ((bb.data ?? []) as { codigo: string; lote_id: string; kg_neto: number | null; ubicacion: string | null; aptitud: string | null }[]).map((x) => ({ codigo: x.codigo, lote_id: x.lote_id, kg: num(x.kg_neto), ubicacion: x.ubicacion, aptitud: x.aptitud })),
  };
}
