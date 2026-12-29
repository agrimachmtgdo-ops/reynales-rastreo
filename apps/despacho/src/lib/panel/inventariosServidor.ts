import 'server-only';
import type { ConteoCorte } from '@/lib/confiabilidad';
import type { DetalleLote, Politica, Reserva, Retencion } from '@/lib/existencias';
import { diaPlanta, sumarDias } from '@/lib/planProduccion';
import { completas } from '@/lib/paginar';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { DIAS_HISTORIA, leerAbasto } from './abastoServidor';
import type { FilaFactura } from '@/lib/facturacion';
import type { AnalisisLote, CambioCalidad, Consumo, ControlSilo, CostoLote, DatosAlmacen, DatosDetalle, DatosTerminados, DecisionLote, LineaUso, MovLote, PlanInsumos, PedidoPT, RecepcionLote, DatosCalidad, DatosConteo, DatosValor, LoteStock, MedidaLote, LoteViajePT, OrigenPT, ViajePT } from './almacen';
import { DIAS_DESPACHO, salidaDe } from './cargasPT';
import type { CierreRegistrado } from './cierres';
import type { Busqueda, Cadena } from './inventarios';
import { num } from './modelo';
import { cargadoDe, documentosDe, documentosDeCamion, exigidos, type MisionPT, type Requisito } from './respaldoPT';
import { VIGENCIA_DIAS, vigente, type Entrada, type MovInv, type Parada } from './reglasInv';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Uno<T> = T | T[] | null;
const uno = <T,>(v: Uno<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);
const diaBo = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);
/** Días de salidas que se miran para la rotación. */
const DIAS_SALIDAS = 90;
/** Camiones que se leen aunque ya hayan salido: los días que se revisan y un margen por los que tardaron en salir. */
const DIAS_VIAJES = DIAS_DESPACHO + 15, LOTE_VIAJE = 'id, codigo, estado, clase, producto_id, presentacion, vence, lote_origen_id';
export type ParteInv = 'consumos' | 'calidad' | 'conteo' | 'valor' | 'detalle' | 'abasto' | 'terminados';
/** Las listas largas de ids van de a cien: así la dirección de la consulta no se corta. */
const bloques = <T,>(xs: T[]) => Array.from({ length: Math.ceil(xs.length / 100) }, (_, i) => xs.slice(i * 100, i * 100 + 100));

/** Lo que hay en planta, lote por lote, y lo que cada acceso agrega. Quien cuenta a ciegas no llega hasta aquí. Solo lecturas. */
export async function leerAlmacen(supabase: Cliente, con: (x: ParteInv) => boolean, leido: string, veCostos: boolean, veFacturas = false): Promise<DatosAlmacen> {
  const hoy = diaPlanta(leido), hace30 = sumarDias(hoy, -29), nada = Promise.resolve(null);
  const [lo, si, hx, mv, cg, cs1] = await Promise.all([
    completas((x, y) => supabase.from('lotes_producidos').select('id, codigo, producto_id, clase, estado, origen, presentacion, saldo_kg, saldo_unidades, silo_id, nave, fecha_produccion, vence, creado_en, turno_id, lote_origen_id, producto:productos(nombre, tipo_material, clase_tamano, producto_base_id, stock_seguridad_kg)').neq('saldo_kg', 0).order('id').range(x, y)),
    supabase.from('silos').select('id, codigo, nombre, tipo, capacidad_kg, producto_id, linea_id, producto:productos(nombre)').eq('activo', true).order('codigo'),
    supabase.from('motivos_planta').select('silo_id').eq('destino', 'his_ext').eq('activo', true).not('silo_id', 'is', null),
    // Lo que entró o salió de cada silo mientras vale un conteo: con eso se sabe si una medición sigue siendo cierta. El ajuste de un conteo es un papel, no producto que se movió.
    completas((x, y) => supabase.from('movimientos_lote').select('id, kg, creado_en, lote:lotes_producidos!inner(silo_id)').not('lote.silo_id', 'is', null).is('conteo_silo_id', null).gte('creado_en', new Date(Date.parse(leido) - (VIGENCIA_DIAS + 1) * 86_400_000).toISOString()).order('id').range(x, y)),
    supabase.rpc('conteo_corte_ver', { p_conteo: null }),
    supabase.from('conteos_silo').select('silo_id, contado_en, medido_en, altura_m, solo_anotar, jefe:jefes_turno(nombre), quien:usuarios!conteos_silo_contado_por_fkey(nombre)').gte('contado_en', new Date(Date.parse(leido) - (VIGENCIA_DIAS + 1) * 86_400_000).toISOString()).order('contado_en', { ascending: false }).limit(200),
  ]);
  type Lote = { id: string; codigo: string; producto_id: string; clase: string; estado: string; origen: string; presentacion: string; saldo_kg: number; saldo_unidades: number | null; silo_id: string | null; nave: string | null; fecha_produccion: string; vence: string | null; creado_en: string; turno_id: string | null; lote_origen_id: string | null; producto: Uno<{ nombre: string; tipo_material: string | null; clase_tamano: string | null; producto_base_id: string | null; stock_seguridad_kg: number | null }> };
  type Silo = { id: string; codigo: string; nombre: string | null; tipo: string; capacidad_kg: number | null; producto_id: string | null; linea_id: string | null; producto: Uno<{ nombre: string }> };
  const lotes = lo.error || si.error ? null : ((lo.data ?? []) as unknown as Lote[]).map((x): LoteStock => ({ id: x.id, codigo: x.codigo, producto_id: x.producto_id, producto: uno(x.producto)?.nombre ?? 'Sin producto', clase: x.clase, estado: x.estado, origen: x.origen, presentacion: x.presentacion, kg: Number(x.saldo_kg), unidades: x.saldo_unidades, silo_id: x.silo_id, nave: x.nave?.trim() || null, fecha: x.fecha_produccion, vence: x.vence, creado: x.creado_en, turno: !!x.turno_id, deLote: !!x.lote_origen_id, material: uno(x.producto)?.tipo_material, comercial: uno(x.producto)?.clase_tamano, base_id: uno(x.producto)?.producto_base_id, seguridad: num(uno(x.producto)?.stock_seguridad_kg) || null })).filter((x) => x.kg > 0 || con('detalle')); // Un saldo negativo solo lo muestra el Resumen, como error por corregir.
  const controles = cs1.error ? null : new Map<string, ControlSilo[]>();
  for (const x of (cs1.data ?? []) as unknown as { silo_id: string; contado_en: string; medido_en: string | null; altura_m: number | null; solo_anotar: boolean; jefe: Uno<{ nombre: string }>; quien: Uno<{ nombre: string }> }[]) controles?.set(x.silo_id, [...(controles.get(x.silo_id) ?? []), { en: x.contado_en, medido: x.medido_en, responsable: uno(x.jefe)?.nombre ?? uno(x.quien)?.nombre ?? null, metodo: x.altura_m !== null ? 'Altura medida en el silo' : 'Peso anotado en el conteo', aproximado: x.solo_anotar }]);
  const movimientos = mv.error ? null : ((mv.data ?? []) as unknown as { kg: number; creado_en: string; lote: Uno<{ silo_id: string }> }[]).map((x): MovInv => ({ lugar: uno(x.lote)?.silo_id ?? '', en: x.creado_en, kg: Number(x.kg) }));
  const general = cg.error ? null : (cg.data as ConteoCorte | null), medidas = general && medidasDe(general);
  const virtuales = new Set(((hx.data ?? []) as { silo_id: string }[]).map((x) => x.silo_id));
  const sitios = ((si.data ?? []) as unknown as Silo[]).map((x) => ({ id: x.id, codigo: x.codigo, nombre: x.nombre, tipo: x.tipo, capacidad: num(x.capacidad_kg), producto_id: x.producto_id, producto: uno(x.producto)?.nombre ?? null, harina: !!x.linea_id, virtual: virtuales.has(x.id) }));

  // Tres días de margen: un turno se puede cargar después de su fecha. Materiales pide más historia; el Resumen usa la misma lectura, cortada donde siempre.
  const largo = con('abasto'), limite = `${sumarDias(hace30, -3)}T00:00:00Z`;
  const consumos = async (): Promise<Consumo[] | null> => {
    const q = await completas((x, y) => supabase.from('movimientos_lote').select('id, kg, creado_en, lote:lotes_producidos!inner(producto_id, clase), evento:eventos_turno(turno_id, estimada, asiento_estimado, turno:turnos_planta(fecha, linea_id))').in('tipo', ['consumo', 'anulacion_consumo']).neq('lote.clase', 'terminado').gte('creado_en', largo ? `${sumarDias(hoy, -DIAS_HISTORIA - 3)}T00:00:00Z` : limite).order('id').range(x, y));
    type Mov = { kg: number; creado_en: string; lote: Uno<{ producto_id: string; clase: string }>; evento: Uno<{ turno_id: string | null; estimada: boolean | null; asiento_estimado: boolean | null; turno: Uno<{ fecha: string; linea_id: string | null }> }> };
    // El consumo es del día de su turno, aunque se haya cargado después. Una anulación resta en el mismo día.
    return q.error ? null : ((q.data ?? []) as unknown as Mov[]).map((x) => ({ producto_id: uno(x.lote)?.producto_id ?? '', clase: uno(x.lote)?.clase, fecha: uno(uno(x.evento)?.turno ?? null)?.fecha ?? diaBo(x.creado_en), kg: -Number(x.kg), estimado: !!(uno(x.evento)?.estimada || uno(x.evento)?.asiento_estimado), linea_id: uno(uno(x.evento)?.turno ?? null)?.linea_id ?? null, turno_id: uno(x.evento)?.turno_id ?? null, en: x.creado_en }));
  };
  const calidad = async (): Promise<DatosCalidad | null> => {
    const ids = (lotes ?? []).map((l) => l.id), liberados = (lotes ?? []).filter((l) => l.estado === 'liberado').map((l) => l.id), desde30 = `${hace30}T04:00:00Z`;
    const [an, co, ca, re, po, cu, se, li, en] = await Promise.all([
      Promise.all(bloques(ids).map((b) => completas((x, y) => supabase.from('analisis_lote').select('id, lote_id, creado_en, fuera_limite').in('lote_id', b).order('id').range(x, y)))), Promise.all(bloques(ids).map((b) => supabase.from('coa_lotes').select('lote_id, numero, emitido_en').in('lote_id', b))),
      completas((x, y) => supabase.from('cambios_estado_lote').select('id, lote_id, estado_anterior, estado_nuevo, automatico, creado_en').gte('creado_en', desde30).order('id').range(x, y)), supabase.rpc('exi_retenciones_lista'), supabase.rpc('exi_politica_ver'),
      supabase.from('controles_produccion').select('activo').eq('clave', 'mp_cuarentena_laboratorio').maybeSingle(), completas((x, y) => supabase.from('analisis_lote').select('id, creado_en, fuera_limite').gte('creado_en', desde30).order('id').range(x, y)),
      Promise.all(bloques(liberados).map((b) => completas((x, y) => supabase.from('cambios_estado_lote').select('id, lote_id, creado_en').eq('estado_nuevo', 'liberado').in('lote_id', b).order('id').range(x, y)))), Promise.all(bloques(liberados).map((b) => completas((x, y) => supabase.from('movimientos_lote').select('id, lote_id, kg, creado_en, tipo, evento_turno_id, corrige_id').in('tipo', ['produccion', 'recepcion', 'inventario_inicial', 'anulacion_envasado']).in('lote_id', b).order('id').range(x, y)))),
    ]);
    if ([...an, ...co, ca, se, ...li, ...en].some((x) => x.error)) return null;
    type An = { lote_id: string; creado_en: string; fuera_limite: string[] | null };
    const analisis = new Map<string, AnalisisLote>(), certificados = new Map<string, { numero: string; emitido: string | null }>(), ultima = new Map<string, string>(), semanas = new Map<string, { desde: string; n: number; fuera: number }>();
    for (const x of an.flatMap((q) => (q.data ?? []) as unknown as An[])) { const a = analisis.get(x.lote_id) ?? { n: 0, ultimo: null, fuera: 0 }; analisis.set(x.lote_id, { n: a.n + 1, ultimo: !a.ultimo || x.creado_en > a.ultimo ? x.creado_en : a.ultimo, fuera: a.fuera + (x.fuera_limite?.length ? 1 : 0) }); }
    for (const x of co.flatMap((q) => (q.data ?? []) as unknown as { lote_id: string; numero: string; emitido_en: string }[])) certificados.set(x.lote_id, { numero: x.numero, emitido: x.emitido_en });
    for (const x of li.flatMap((q) => (q.data ?? []) as unknown as { lote_id: string; creado_en: string }[])) if (x.creado_en > (ultima.get(x.lote_id) ?? '')) ultima.set(x.lote_id, x.creado_en);
    for (const x of (se.data ?? []) as unknown as An[]) { const f = diaBo(x.creado_en), lunes = sumarDias(f, -((new Date(f).getUTCDay() + 6) % 7)), s = semanas.get(lunes) ?? { desde: lunes, n: 0, fuera: 0 }; semanas.set(lunes, { desde: lunes, n: s.n + 1, fuera: s.fuera + (x.fuera_limite?.length ? 1 : 0) }); }
    // Cada entrada con la reversión de su mismo registro: una entrada anulada no es producto que haya entrado.
    type Mov = { id: string; lote_id: string; kg: number; creado_en: string; evento_turno_id: string | null; corrige_id: string | null };
    const movs = en.flatMap((q) => (q.data ?? []) as unknown as Mov[]).map((x) => ({ ...x, kg: Number(x.kg) })), menos = movs.filter((x) => x.kg < 0), usadas = new Set<string>(), entradas = new Map<string, string>(), tardias: Entrada[] = [];
    for (const x of movs.filter((q) => q.kg > 0)) {
      const r = menos.filter((q) => q.lote_id === x.lote_id && !usadas.has(q.id) && (q.corrige_id === x.id || (!!x.evento_turno_id && q.evento_turno_id === x.evento_turno_id)));
      for (const q of r) usadas.add(q.id);
      const e: Entrada = { lote_id: x.lote_id, en: x.creado_en, kg: x.kg, anulada: r.length ? { en: r.map((q) => q.creado_en).sort().at(-1)!, kg: -r.reduce((s, q) => s + q.kg, 0) } : null };
      if (vigente(e) > 0 && x.creado_en > (entradas.get(x.lote_id) ?? '')) entradas.set(x.lote_id, x.creado_en);
      if (x.creado_en > (ultima.get(x.lote_id) ?? '9')) tardias.push(e);
    }
    type Cambio = { lote_id: string; estado_anterior: string; estado_nuevo: string; automatico: boolean; creado_en: string };
    const pol = po.error ? null : (po.data as Politica | null);
    return {
      analisis, certificados, cambios: ((ca.data ?? []) as unknown as Cambio[]).map((x): CambioCalidad => ({ lote_id: x.lote_id, de: x.estado_anterior, a: x.estado_nuevo, en: x.creado_en, automatico: x.automatico })), retenciones: re.error ? null : ((re.data ?? []) as Retencion[]).filter((x) => Number(x.pendiente_kg) > 0), bloquea: pol?.calidad_obligatoria ?? null, cuarentena: cu.error ? null : ((cu.data as { activo: boolean } | null)?.activo ?? false),
      semanas: [...semanas.values()].sort((x, y) => x.desde.localeCompare(y.desde)), tardias: tardias.sort((x, y) => y.en.localeCompare(x.en)), entradas,
    };
  };
  const valor = async (): Promise<DatosValor | null> => {
    if (!veCostos) return null;
    const [soya, cam, rec, costos] = await Promise.all([supabase.from('erp_lotes_soya').select('id, numero, precio_t, moneda').eq('estado', 'aprobado').limit(1000), completas((x, y) => supabase.from('erp_lote_camiones').select('recepcion_id, lote_id').order('recepcion_id').range(x, y)), completas((x, y) => supabase.from('recepciones_planta').select('id, lote_id').is('anulada_en', null).order('id').range(x, y)), supabase.from('costos_cierre').select('producto_id, costo_usd_t, mes').eq('estado', 'aprobado').order('mes', { ascending: false }).order('version', { ascending: false }).limit(200)]);
    const deLote = new Map(((rec.data ?? []) as unknown as { id: string; lote_id: string }[]).map((x) => [x.id, x.lote_id])), precio = new Map(((soya.data ?? []) as { id: string; numero: number; precio_t: number | null; moneda: string | null }[]).map((x) => [x.id, x]));
    const deSoya = ((cam.data ?? []) as unknown as { recepcion_id: string; lote_id: string }[]).flatMap((x): CostoLote[] => { const p = precio.get(x.lote_id), l = deLote.get(x.recepcion_id); return p?.moneda && num(p.precio_t) && l ? [{ lote_id: l, precio_t: Number(p.precio_t), moneda: p.moneda, de: `Compra ${p.numero}` }] : []; });
    const vistos = new Set<string>();
    return { lotes: soya.error || cam.error || rec.error ? null : deSoya, productos: costos.error ? null : ((costos.data ?? []) as { producto_id: string; costo_usd_t: number; mes: string }[]).filter((x) => !vistos.has(x.producto_id) && !!vistos.add(x.producto_id)).map((x) => ({ producto_id: x.producto_id, usd_t: Number(x.costo_usd_t), mes: x.mes })) };
  };
  const detalle = async (): Promise<DatosDetalle> => {
    const ids = (lotes ?? []).map((l) => l.id), juntar = <T extends { lote_id: string }, U>(q: { data: unknown[] | null; error: unknown }[], de: (x: T) => U): Map<string, U[]> | null => { if (q.some((x) => x.error)) return null; const m = new Map<string, U[]>(); for (const x of q.flatMap((y) => (y.data ?? []) as T[])) m.set(x.lote_id, [...(m.get(x.lote_id) ?? []), de(x)]); return m; };
    const [ka, rp, de, ln, fo, pl, rs, pt] = await Promise.all([
      Promise.all(bloques(ids).map((b) => completas((x, y) => supabase.from('movimientos_lote').select('id, lote_id, tipo, unidades, kg, creado_en, corrige_id, conteo_silo_id').in('lote_id', b).order('creado_en').order('id').range(x, y)))),
      Promise.all(bloques(ids).map((b) => completas((x, y) => supabase.from('recepciones_planta').select('id, lote_id, fecha, guia, neto_kg, humedad_pct, decision, proveedor:proveedores(nombre)').is('anulada_en', null).in('lote_id', b).order('id').range(x, y)))),
      Promise.all(bloques(ids).map((b) => completas((x, y) => supabase.from('cambios_estado_lote').select('id, lote_id, estado_nuevo, motivo, automatico, creado_en, usuario:usuarios!cambios_estado_lote_registrado_por_fkey(nombre)').in('lote_id', b).order('creado_en').order('id').range(x, y)))),
      supabase.from('lineas_planta').select('id, codigo, nombre, producto_id, materia_prima_id, silo_materia_prima_id, silos_materia_prima, silos_aditivos, rendimiento_plan_pct').eq('activo', true).order('orden'),
      supabase.from('formulacion_versiones').select('id, vigente_desde, formulacion:formulaciones!inner(id, linea_id, producto_id, activo), partes:formulacion_ingredientes(producto_id, pct)').eq('estado', 'aprobada').eq('formulacion.activo', true).lte('vigente_desde', hoy).order('vigente_desde', { ascending: false }).limit(50),
      supabase.from('plan_produccion_dias').select('linea_id, producto_id, fecha, kg, plan:planes_produccion!inner(estado)').eq('plan.estado', 'vigente').gt('fecha', hoy).order('fecha').limit(1000), supabase.rpc('exi_reservas_lista', { p_estado: 'activa' }),
      supabase.from('productos').select('id, nombre').eq('tipo_material', 'terminado').eq('activo', true).is('producto_base_id', null).order('nombre').limit(200),
    ]);
    // La función entrega hasta 500 reservas: si vino llena puede faltar alguna, y entonces no se descuenta a medias.
    const activas = rs.error || !Array.isArray(rs.data) || rs.data.length >= 500 ? null : (rs.data as { lote_id: string; pendiente_kg: number }[]), reservas = activas && new Map<string, number>(); for (const x of activas ?? []) reservas!.set(x.lote_id, (reservas!.get(x.lote_id) ?? 0) + Number(x.pendiente_kg));
    type Mv = { id: string; lote_id: string; tipo: string; unidades: number | null; kg: number; creado_en: string; corrige_id: string | null; conteo_silo_id: string | null };
    type Rp = { lote_id: string; fecha: string; guia: string | null; neto_kg: number | null; humedad_pct: number | null; decision: string | null; proveedor: Uno<{ nombre: string }> };
    type Dc = { lote_id: string; estado_nuevo: string; motivo: string | null; automatico: boolean; creado_en: string; usuario: Uno<{ nombre: string }> };
    type Ln = { id: string; codigo: string | null; nombre: string; producto_id: string | null; materia_prima_id: string | null; silo_materia_prima_id: string | null; silos_materia_prima: string[] | null; silos_aditivos: string[] | null; rendimiento_plan_pct: number | null };
    type Fo = { formulacion: Uno<{ id: string; linea_id: string | null; producto_id: string | null }>; partes: { producto_id: string; pct: number }[] | null };
    const decisiones = juntar<Dc, DecisionLote>(de, (x) => ({ estado: x.estado_nuevo, en: x.creado_en, quien: uno(x.usuario)?.nombre ?? null, motivo: x.motivo, automatico: x.automatico })), vistas = new Set<string>();
    return {
      reservas, kardex: juntar<Mv, MovLote>(ka, (x) => ({ id: x.id, tipo: x.tipo, kg: Number(x.kg), unidades: x.unidades, en: x.creado_en, corrige: x.corrige_id, conteo: !!x.conteo_silo_id })),
      recepciones: juntar<Rp, RecepcionLote>(rp, (x) => ({ fecha: x.fecha, proveedor: uno(x.proveedor)?.nombre ?? null, guia: x.guia, neto: num(x.neto_kg), control: x.humedad_pct !== null, decision: x.decision })),
      decisiones: decisiones && new Map([...decisiones].map(([k, xs]) => [k, xs.at(-1)!])),
      terminados: pt.error ? null : ((pt.data ?? []) as { id: string; nombre: string }[]).map(({ id, nombre }) => ({ id, nombre })),
      lineas: ln.error ? null : ((ln.data ?? []) as Ln[]).map((x): LineaUso => ({ id: x.id, codigo: x.codigo, nombre: x.nombre, producto_id: x.producto_id, materia_id: x.materia_prima_id, sitios: [...new Set([...(x.silo_materia_prima_id ? [x.silo_materia_prima_id] : []), ...(x.silos_materia_prima ?? []), ...(x.silos_aditivos ?? [])])], rendimiento: num(x.rendimiento_plan_pct) })),
      // De cada fórmula vale la última versión aprobada que ya rige.
      plan: fo.error || pl.error ? null : ({ formulas: ((fo.data ?? []) as unknown as Fo[]).flatMap((x) => { const f = uno(x.formulacion); return !f || vistas.has(f.id) || !vistas.add(f.id) ? [] : [{ linea_id: f.linea_id, producto_id: f.producto_id, partes: (x.partes ?? []).map((p) => ({ producto_id: p.producto_id, pct: Number(p.pct) })) }]; }), dias: ((pl.data ?? []) as unknown as PlanInsumos['dias']).map((x) => ({ linea_id: x.linea_id, producto_id: x.producto_id, fecha: x.fecha, kg: Number(x.kg) })) } satisfies PlanInsumos),
    };
  };
  /** Cronograma, destino, reservas y salidas del producto terminado. Solo lecturas de lo que ya guardan Pedidos, Existencias y Facturación. */
  const terminados = async (): Promise<DatosTerminados> => {
    const desde = sumarDias(hoy, -DIAS_SALIDAS), ids = (lotes ?? []).filter((l) => l.clase === 'terminado' && l.kg > 0).map((l) => l.id), reciente = `${sumarDias(hoy, -DIAS_VIAJES)}T04:00:00Z`, [pe, re, mo, fa, rq, en, vi, no] = await Promise.all([
      completas((x, y) => supabase.from('pedidos').select('id, codigo, toneladas, entrega_hasta, orden_compra, cliente_id, destino:ubicaciones!pedidos_destino_id_fkey(nombre, pais), comercial:usuarios!pedidos_comercial_id_fkey(nombre), envios:programa_envios(numero, toneladas, fecha_carga_planificada, entrega_comprometida, entrega_vigente, estado, misiones(etapa, asignaciones(id, tramo, etapa, salida_porteria, kg_lotes, peso_bruto_kg, tara_kg, toneladas_cargadas), documentos(tipo, etiqueta, asignacion_id, reemplazado_por)))').in('estado', ['confirmado', 'en_ejecucion']).order('id').range(x, y)),
      supabase.rpc('exi_reservas_lista', { p_estado: 'activa' }),
      completas((x, y) => supabase.from('movimientos_lote').select('id, lote_id, tipo, kg, creado_en, lote:lotes_producidos!inner(producto_id, clase)').eq('lote.clase', 'terminado').gte('creado_en', `${desde}T04:00:00Z`).order('id').range(x, y)),
      veFacturas ? supabase.rpc('erp_facturacion', { p_desde: desde, p_hasta: hoy }) : null,
      supabase.from('requisitos_documentos').select('documento, alcance, pais, cliente_id, requerido').eq('activo', true).eq('momento', 'salida_fabrica').limit(1000),
      completas((x, y) => supabase.from('envasados_silo').select('id, detalle').is('anulado_en', null).order('id').range(x, y)),
      // Los camiones que siguen en planta, sin importar desde cuándo, y los de los últimos días.
      completas((x, y) => supabase.from('asignaciones').select(`id, etapa, salida_porteria, salida_porteria_autorizada, fin_carga, liberado_en, kg_lotes, vehiculo:vehiculos(placa), marco:usuarios!asignaciones_salida_porteria_por_fkey(nombre), mision:misiones!inner(id, codigo, cliente_id, destino:ubicaciones!misiones_destino_id_fkey(pais), envio:programa_envios(pedido:pedidos(id, codigo)), documentos(tipo, etiqueta, asignacion_id, reemplazado_por)), cargas:cargas_lote!inner(lote, kg, unidades, presentacion, creado_en, producto_id, quien:usuarios!cargas_lote_registrado_por_fkey(nombre), producido:lotes_producidos(${LOTE_VIAJE}))`).or('tramo.is.null,tramo.eq.1').or(`and(salida_porteria.is.null,etapa.in.(programado,cargado,cancelado)),creado_en.gte.${reciente}`).order('id').range(x, y)),
      completas((x, y) => supabase.from('vl_notas').select(`id, codigo, estado, placa, cargada_en, salida_en, marco:usuarios!vl_notas_salida_por_fkey(nombre), cargas:vl_cargas!inner(kg, sacos, devuelta, registrado_en, quien:usuarios!vl_cargas_registrado_por_fkey(nombre), producido:lotes_producidos(${LOTE_VIAJE}))`).or(`estado.eq.cargada,and(estado.eq.salio,salida_en.gte.${reciente})`).order('id').range(x, y)),
    ]);
    type Pe = { id: string; codigo: string; toneladas: number; entrega_hasta: string; orden_compra: string | null; cliente_id: string | null; destino: Uno<{ nombre: string | null; pais: string | null }>; comercial: Uno<{ nombre: string }>; envios: { numero: number; toneladas: number; fecha_carga_planificada: string | null; entrega_comprometida: string; entrega_vigente: string | null; estado: string; misiones: MisionPT[] | null }[] | null };
    type Mo = { lote_id: string; tipo: string; kg: number; creado_en: string; lote: Uno<{ producto_id: string }> };
    // De qué lotes salieron los sacos: el envasado dice sus partes, y un lote partido, el lote de donde se sacó. El origen puede estar ya sin saldo.
    type En = { detalle: { partes?: { lote_id?: string | null; origen_id?: string | null }[] } | null };
    type Lv = { id: string; codigo: string; estado: string; clase: string; producto_id: string; presentacion: string; vence: string | null; lote_origen_id: string | null };
    type Vi = { id: string; etapa: string; salida_porteria: string | null; salida_porteria_autorizada: boolean | null; fin_carga: string | null; liberado_en: string | null; kg_lotes: number | null; vehiculo: Uno<{ placa: string | null }>; marco: Uno<{ nombre: string }>; mision: Uno<{ id: string; codigo: string; cliente_id: string | null; destino: Uno<{ pais: string | null }>; envio: Uno<{ pedido: Uno<{ id: string; codigo: string }> }>; documentos: MisionPT['documentos'] }>; cargas: { lote: string; kg: number; unidades: number | null; presentacion: string; creado_en: string; producto_id: string; quien: Uno<{ nombre: string }>; producido: Uno<Lv> }[] };
    type No = { id: string; codigo: string; estado: string; placa: string | null; cargada_en: string | null; salida_en: string | null; marco: Uno<{ nombre: string }>; cargas: { kg: number; sacos: number; devuelta: boolean; registrado_en: string; quien: Uno<{ nombre: string }>; producido: Uno<Lv> }[] };
    const camiones = (vi.data ?? []) as unknown as Vi[], ventas = (no.data ?? []) as unknown as No[], subidos = new Map([...camiones.flatMap((x) => x.cargas.map((c) => c.producido)), ...ventas.flatMap((x) => x.cargas.map((c) => c.producido))].flatMap((x) => { const l = uno(x); return l && l.clase === 'terminado' ? [[l.id, l] as const] : []; })), deCarga = [...subidos.keys()];
    const suyos = new Set([...ids, ...deCarga]), pares = [...((en.data ?? []) as unknown as En[]).flatMap((x) => x.detalle?.partes ?? []).map((p) => [p.lote_id, p.origen_id] as const), ...((lo.data ?? []) as unknown as Lote[]).map((x) => [x.id, x.lote_origen_id] as const), ...[...subidos.values()].map((x) => [x.id, x.lote_origen_id] as const)].filter((p): p is [string, string] => !!p[0] && !!p[1] && p[0] !== p[1] && suyos.has(p[0])), deOrigen = [...new Set(pares.map((p) => p[1]))];
    const [oc, oa, om] = await Promise.all([Promise.all(bloques(deOrigen).map((b) => supabase.from('lotes_producidos').select('id, codigo').in('id', b))), Promise.all(bloques(deOrigen).map((b) => completas((x, y) => supabase.from('analisis_lote').select('id, lote_id, creado_en').in('lote_id', b).order('id').range(x, y)))), Promise.all(bloques(deOrigen).map((b) => completas((x, y) => supabase.from('movimientos_lote').select('id, lote_id, kg, creado_en, corrige_id').in('tipo', ['produccion', 'recepcion', 'inventario_inicial', 'devolucion', 'anulacion_envasado']).in('lote_id', b).order('id').range(x, y))))]);
    const codigoDe = new Map(oc.flatMap((q) => (q.data ?? []) as { id: string; codigo: string }[]).map((x) => [x.id, x.codigo])), ultimo = (xs: { lote_id: string; creado_en: string }[]) => { const m = new Map<string, string>(); for (const x of xs) if (x.creado_en > (m.get(x.lote_id) ?? '')) m.set(x.lote_id, x.creado_en); return m; };
    const movs = om.flatMap((q) => (q.data ?? []) as unknown as { id: string; lote_id: string; kg: number; creado_en: string; corrige_id: string | null }[]), anulados = new Set(movs.flatMap((x) => x.corrige_id ?? [])), analizado = ultimo(oa.flatMap((q) => (q.data ?? []) as unknown as { lote_id: string; creado_en: string }[])), entro = ultimo(movs.filter((x) => Number(x.kg) > 0 && !x.corrige_id && !anulados.has(x.id)));
    const origenes = lo.error || en.error || [...oc, ...oa, ...om].some((q) => q.error) ? null : new Map<string, OrigenPT[]>(); for (const [a, b] of pares) { const xs = origenes?.get(a) ?? []; if (origenes && !xs.some((q) => q.id === b)) origenes.set(a, [...xs, { id: b, codigo: codigoDe.get(b) ?? 'Lote sin código', analisis: analizado.get(b) ?? null, entrada: entro.get(b) ?? null, aceptado: null }]); }
    // Calidad de lo que subió a los camiones: esos lotes pueden haberse quedado sin saldo.
    const sinSalir = camiones.filter((x) => !salidaDe(x) || !x.salida_porteria).map((x) => x.id), entradas = ['produccion', 'recepcion', 'inventario_inicial', 'devolucion', 'anulacion_envasado'];
    const [vc, va, ve, vt, vm, vr] = await Promise.all([
      Promise.all(bloques(deCarga).map((b) => completas((x, y) => supabase.from('cambios_estado_lote').select('id, lote_id, estado_anterior, estado_nuevo, creado_en').in('lote_id', b).order('id').range(x, y)))),
      Promise.all(bloques(deCarga).map((b) => completas((x, y) => supabase.from('analisis_lote').select('id, lote_id, creado_en').in('lote_id', b).order('id').range(x, y)))),
      Promise.all(bloques(deCarga).map((b) => completas((x, y) => supabase.from('movimientos_lote').select('id, lote_id, kg, creado_en, corrige_id').in('tipo', entradas).in('lote_id', b).order('id').range(x, y)))),
      Promise.all(bloques(deCarga).map((b) => supabase.from('coa_lotes').select('lote_id').in('lote_id', b))),
      Promise.all(bloques(camiones.map((x) => x.id)).map((b) => completas((x, y) => supabase.from('movimientos_lote').select('id, asignacion_id, kg').in('asignacion_id', b).order('id').range(x, y)))),
      Promise.all(bloques(sinSalir).map((b) => supabase.from('eventos').select('asignacion_id, ocurrido_en').in('etapa_nueva', ['en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado']).in('asignacion_id', b).order('ocurrido_en').limit(1000))),
    ]);
    type Ce = { lote_id: string; estado_anterior: string; estado_nuevo: string; creado_en: string };
    const vMovs = ve.flatMap((q) => (q.data ?? []) as unknown as { id: string; lote_id: string; kg: number; creado_en: string; corrige_id: string | null }[]), vAnulados = new Set(vMovs.flatMap((x) => x.corrige_id ?? [])), vEntro = ultimo(vMovs.filter((x) => Number(x.kg) > 0 && !x.corrige_id && !vAnulados.has(x.id))), vAnalizado = ultimo(va.flatMap((q) => (q.data ?? []) as unknown as { lote_id: string; creado_en: string }[])), vCambios = vc.flatMap((q) => (q.data ?? []) as unknown as Ce[]), conCoa = new Set(vt.flatMap((q) => (q.data ?? []) as { lote_id: string }[]).map((x) => x.lote_id)), enRuta = new Map<string, string>(), descuentos = new Map<string, number[]>();
    for (const x of vr.flatMap((q) => (q.data ?? []) as { asignacion_id: string; ocurrido_en: string }[])) if (x.ocurrido_en < (enRuta.get(x.asignacion_id) ?? '9')) enRuta.set(x.asignacion_id, x.ocurrido_en);
    for (const x of vm.flatMap((q) => (q.data ?? []) as unknown as { asignacion_id: string; kg: number }[])) descuentos.set(x.asignacion_id, [...(descuentos.get(x.asignacion_id) ?? []), -Number(x.kg)]);
    const seLeyoViajes = ![vi, no, ...vc, ...va, ...ve, ...vt, ...vm, ...vr].some((q) => q.error), lotesViaje = new Map([...subidos.values()].map((l): [string, LoteViajePT] => [l.id, { id: l.id, estado: l.estado, vence: l.vence, analisis: vAnalizado.get(l.id) ?? null, entrada: vEntro.get(l.id) ?? null, certificado: conCoa.has(l.id), cambios: vCambios.filter((c) => c.lote_id === l.id).map((c) => ({ de: c.estado_anterior, a: c.estado_nuevo, en: c.creado_en })) }]));
    const requisitos = rq.error ? null : ((rq.data ?? []) as Requisito[]);
    // Una factura no dice el producto: sale de su pedido o de los renglones de su nota de venta.
    const facturas = !fa || fa.error ? null : ((fa.data ?? []) as FilaFactura[]).filter((x) => x.estado === 'emitida' && num(x.kg)), codigos = [...new Set((facturas ?? []).flatMap((x) => x.pedido ?? []))], notas = [...new Set((facturas ?? []).flatMap((x) => (x.pedido ? [] : x.nota_id ?? [])))];
    const [cp, nl] = await Promise.all([Promise.all(bloques(codigos).map((b) => supabase.from('pedidos').select('codigo, producto_id').in('codigo', b))), Promise.all(bloques(notas).map((b) => supabase.from('vl_lineas').select('nota_id, producto_id, kg_unidad, sacos').in('nota_id', b)))]);
    const deCodigo = new Map(cp.flatMap((q) => (q.data ?? []) as { codigo: string; producto_id: string | null }[]).map((x) => [x.codigo, x.producto_id])), deNota = nl.flatMap((q) => (q.data ?? []) as { nota_id: string; producto_id: string; kg_unidad: number; sacos: number }[]);
    return {
      pedidos: pe.error ? null : new Map(((pe.data ?? []) as unknown as Pe[]).map((x): [string, PedidoPT] => { const d = uno(x.destino); return [x.id, { codigo: x.codigo, contrato: Number(x.toneladas) * 1000, final: x.entrega_hasta, referencia: x.orden_compra, destino: d ? [d.nombre, d.pais].filter(Boolean).join(', ') || null : null, encargado: uno(x.comercial)?.nombre ?? null, exige: requisitos && exigidos(requisitos, { cliente: x.cliente_id, pais: d?.pais ?? null }), cuotas: (x.envios ?? []).filter((e) => e.estado !== 'cancelado').map((e) => ({ numero: e.numero, kg: Number(e.toneladas) * 1000, carga: e.fecha_carga_planificada, entrega: e.entrega_vigente ?? e.entrega_comprometida, cargado: cargadoDe(e.misiones ?? []), cumplida: e.estado === 'cumplido', documentos: documentosDe(e.misiones ?? []) })).sort((a, b) => a.numero - b.numero) }]; })),
      // La función entrega hasta 500 reservas: si vino llena puede faltar alguna.
      reservas: re.error || !Array.isArray(re.data) || re.data.length >= 500 ? null : (re.data as Reserva[]).map((x) => ({ numero: x.numero, pedido: x.pedido_id, nota: x.nota_id, venta: x.venta, lote_id: x.lote_id, lote: x.lote, kg: Number(x.pendiente_kg), desde: x.registrado_en })),
      movimientos: mo.error ? null : ((mo.data ?? []) as unknown as Mo[]).map((x) => ({ lote_id: x.lote_id, producto_id: uno(x.lote)?.producto_id ?? '', tipo: x.tipo, kg: Number(x.kg), en: x.creado_en })),
      origenes, lotesViaje,
      viajes: !seLeyoViajes ? null : [
        ...camiones.map((x): ViajePT => { const m = uno(x.mision)!, p = uno(uno(m.envio)?.pedido ?? null), d = descuentos.get(x.id), propias = x.cargas.filter((c) => (uno(c.producido)?.clase ?? 'terminado') === 'terminado'), solo = propias.length === x.cargas.length; return { id: x.id, tipo: 'mision', codigo: m.codigo, enlace: `/misiones/${m.id}`, placa: uno(x.vehiculo)?.placa ?? null, pedido: p?.id ?? null, venta: p?.codigo ?? null, etapa: x.etapa, cerrada: !!x.fin_carga || !!x.liberado_en, salida: salidaDe({ ...x, enRuta: enRuta.get(x.id) ?? null }), marco: uno(x.marco)?.nombre ?? null, autorizada: x.salida_porteria_autorizada, kgViaje: solo ? num(x.kg_lotes) : null, descontado: (solo && d) || null, exige: requisitos && exigidos(requisitos, { cliente: m.cliente_id, pais: uno(m.destino)?.pais ?? null }), documentos: documentosDeCamion(m.documentos, x.id), lineas: propias.map((c) => { const l = uno(c.producido); return { lote_id: l?.id ?? null, lote: l?.codigo ?? c.lote, producto_id: l?.producto_id ?? c.producto_id, presentacion: l?.presentacion ?? c.presentacion, kg: Number(c.kg), unidades: c.unidades, en: c.creado_en, quien: uno(c.quien)?.nombre ?? null }; }) }; }),
        // Una venta local lleva sus documentos en el mostrador: el expediente de la misión no la alcanza.
        ...ventas.map((x): ViajePT => ({ id: x.id, tipo: 'nota', codigo: x.codigo, enlace: null, placa: x.placa, pedido: null, venta: x.codigo, etapa: x.estado, cerrada: !!x.cargada_en, salida: x.salida_en ? { en: x.salida_en, por: 'venta' } : null, marco: uno(x.marco)?.nombre ?? null, autorizada: null, kgViaje: null, descontado: null, exige: [], documentos: [], lineas: x.cargas.filter((c) => !c.devuelta).flatMap((c) => { const l = uno(c.producido); return l ? [{ lote_id: l.id, lote: l.codigo, producto_id: l.producto_id, presentacion: l.presentacion, kg: Number(c.kg), unidades: c.sacos, en: c.registrado_en, quien: uno(c.quien)?.nombre ?? null }] : []; }) })),
      ],
      ...(fa ? { facturado: fa.error || [...cp, ...nl].some((q) => q.error) ? null : facturas!.flatMap((x) => { const fecha = x.emision ?? x.fecha_venta, p = x.pedido ? deCodigo.get(x.pedido) : null; return p ? [{ producto_id: p, fecha, kg: Number(x.kg) }] : deNota.filter((y) => y.nota_id === x.nota_id).map((y) => ({ producto_id: y.producto_id, fecha, kg: Number(y.kg_unidad) * Number(y.sacos) })); }) } : {}),
    };
  };
  const usos = con('consumos') || largo ? consumos() : nada;
  // Los días que la planta declaró parados. Una parada de horas no deja el día sin consumo.
  const paradas = async (): Promise<Parada[] | null> => { const q = await supabase.from('paradas_planta').select('fecha, linea_id, horas').gte('fecha', sumarDias(hoy, -DIAS_HISTORIA)).lte('fecha', hoy).order('fecha').limit(500); return q.error ? null : ((q.data ?? []) as { fecha: string; linea_id: string | null; horas: number | null }[]).filter((x) => x.horas === null || Number(x.horas) >= 24).map((x) => ({ fecha: x.fecha, linea_id: x.linea_id })); };
  const [cs, pa, ca, ct, va, dt, pt, ab] = await Promise.all([usos, con('consumos') || largo ? paradas() : nada, con('calidad') ? calidad() : nada, con('conteo') ? leerConteo(supabase, leido, general) : nada, con('valor') ? valor() : nada, con('detalle') ? detalle() : nada, con('terminados') ? terminados() : nada, largo ? leerAbasto(supabase, hoy, (lotes ?? []).filter((l) => l.clase !== 'terminado').map((l) => l.id), veCostos, [...new Set((lotes ?? []).filter((l) => l.clase === 'subproducto').map((l) => l.producto_id))]) : nada]);
  return { lotes, sitios, movimientos, controles, medidas, consumos: cs && cs.filter((c) => !largo || Date.parse(c.en!) >= Date.parse(limite)), paradas: pa, calidad: ca, conteo: ct, valor: va, ...(con('detalle') ? { detalle: dt } : {}), ...(con('terminados') ? { terminados: pt } : {}), ...(largo ? { abasto: ab && { ...ab, usos: cs } } : {}) };
}

/** Lotes contados en el último conteo general, solo si ya se cerró: con uno abierto nadie ve lo contado. Vale el reconteo si lo hubo. */
function medidasDe(v: ConteoCorte): MedidaLote[] {
  if (v.conteo?.estado !== 'cerrado') return [];
  return v.partidas.flatMap((p): MedidaLote[] => { const r = p.reconteo, kg = num(r ? r.contado_kg : p.contado_kg); return p.lote_id && kg !== null ? [{ lote_id: p.lote_id, en: v.conteo!.corte, kg, libros: num(p.teorico_kg), metodo: r?.metodo ?? p.metodo, fisica: (r?.resultado ?? p.resultado) === 'fisica', responsable: r?.responsable ?? p.responsable }] : []; });
}

/** El conteo: estados, plazos y cargas aparte. Sin saldos contados: esos se ven en su módulo. */
async function leerConteo(supabase: Cliente, leido: string, v: ConteoCorte | null): Promise<DatosConteo> {
  const hoy = diaPlanta(leido), hace30 = sumarDias(hoy, -29);
  const [s, aj, re, ci, li] = await Promise.all([
    supabase.from('conteos_silo').select('silo_id, semana, estado, contado_en, diferencia_pct').gte('semana', sumarDias(hoy, -60)).order('semana', { ascending: false }).limit(200), supabase.from('ajustes_lote_solicitudes').select('id', { count: 'exact', head: true }).eq('estado', 'pendiente'),
    supabase.from('controles_produccion').select('activo').eq('clave', 'ajuste_con_respaldo').maybeSingle(), completas((x, y) => supabase.from('cierres_dia_planta').select('id, linea_id, fecha, estado, registrado_en').neq('estado', 'anulado').gte('fecha', hace30).order('id').range(x, y)), supabase.from('lineas_planta').select('id, cierre_dia_desde').eq('activo', true),
  ]);
  return { general: v && v.anteriores.map((x) => ({ id: x.id, corte: x.corte, estado: x.estado })), semanal: s.error ? null : ((s.data ?? []) as { silo_id: string; semana: string; estado: string; contado_en: string | null; diferencia_pct: number | null }[]).map((x) => ({ silo_id: x.silo_id, semana: x.semana, estado: x.estado, en: x.contado_en, dif_pct: num(x.diferencia_pct) })),
    ajustes: aj.error ? null : aj.count ?? 0, respaldo: re.error ? null : ((re.data as { activo: boolean } | null)?.activo ?? false), cierres: ci.error || li.error ? null : ((ci.data ?? []) as unknown as CierreRegistrado[]), cierreDesde: new Map(((li.data ?? []) as { id: string; cierre_dia_desde: string | null }[]).map((x) => [x.id, x.cierre_dia_desde])), cargas: v && v.aparte.map((x) => ({ situacion: x.situacion, mision: x.mision, kg: Number(x.kg) })) };
}

/** Busca un lote por código, un proveedor o un cliente, y si encuentra uno solo recorre su cadena. No se llama con un conteo a ciegas: los kilos dejan deducir saldos. */
export async function buscarCadena(supabase: Cliente, buscado: string): Promise<Busqueda> {
  // Los signos que tienen un sentido propio en la consulta se quitan: se busca solo por letras, números y los separadores de un código.
  const texto = buscado.normalize('NFC').replace(/[^\p{L}\p{N} ./:-]/gu, ' ').replace(/\s+/g, ' ').trim().slice(0, 60), vacio: Busqueda = { texto, opciones: [], cadena: null, error: false, personas: [] };
  if (texto.length < 2) return vacio;
  type L = { id: string; codigo: string; turno_id: string | null; producto: Uno<{ nombre: string }> };
  const lote = (x: L) => ({ id: x.id, codigo: x.codigo, producto: uno(x.producto)?.nombre ?? 'Sin producto' });
  const exacto = await supabase.from('lotes_producidos').select('id, codigo, turno_id, producto:productos(nombre)').eq('codigo', texto.toUpperCase()).limit(20);
  if (exacto.error) return { ...vacio, error: true };
  let xs = (exacto.data ?? []) as unknown as L[]; const parecido = `%${texto}%`;
  if (!xs.length) {
    const [p, pv, cl] = await Promise.all([
      supabase.from('lotes_producidos').select('id, codigo, turno_id, producto:productos(nombre)').ilike('codigo', parecido).order('fecha_produccion', { ascending: false }).limit(20),
      supabase.from('recepciones_planta').select('id, fecha, lote:lotes_producidos!inner(id, codigo), proveedor:proveedores!inner(nombre)').is('anulada_en', null).ilike('proveedor.nombre', parecido).order('fecha', { ascending: false }).limit(60),
      supabase.from('cargas_lote').select('id, creado_en, lote_producido:lotes_producidos!inner(id, codigo), asignacion:asignaciones!inner(mision:misiones!inner(cliente:clientes!inner(razon_social)))').ilike('asignacion.mision.cliente.razon_social', parecido).order('creado_en', { ascending: false }).limit(60),
    ]);
    if (p.error) return { ...vacio, error: true };
    xs = (p.data ?? []) as unknown as L[];
    type Pv = { fecha: string; lote: Uno<{ id: string; codigo: string }>; proveedor: Uno<{ nombre: string }> }; type Cl = { creado_en: string; lote_producido: Uno<{ id: string; codigo: string }>; asignacion: Uno<{ mision: Uno<{ cliente: Uno<{ razon_social: string }> }> }> };
    const m = new Map<string, Busqueda['personas'][number]>(), sumar = (nombre: string | undefined, que: 'proveedor' | 'cliente', l: { id: string; codigo: string } | null, fecha: string) => { if (!nombre || !l) return; const k = `${que}|${nombre}`, x = m.get(k) ?? { nombre, que, lotes: [] }; if (!x.lotes.some((y) => y.id === l.id)) x.lotes.push({ ...l, fecha }); m.set(k, x); };
    for (const x of (pv.data ?? []) as unknown as Pv[]) sumar(uno(x.proveedor)?.nombre, 'proveedor', uno(x.lote), x.fecha);
    for (const x of (cl.data ?? []) as unknown as Cl[]) sumar(uno(uno(uno(x.asignacion)?.mision ?? null)?.cliente ?? null)?.razon_social, 'cliente', uno(x.lote_producido), x.creado_en);
    vacio.personas = [...m.values()]; vacio.parcial = !!pv.error || !!cl.error;
  }
  const opciones = xs.map(lote);
  if (xs.length !== 1 || vacio.personas.length) return { ...vacio, opciones };
  const l = xs[0]!, [t, x] = await Promise.all([supabase.rpc('trazabilidad_lote', { p_lote: l.id }), supabase.rpc('exi_lote', { p_lote: l.id, p_lotes: null })]);
  if (t.error || !t.data) return { ...vacio, opciones, error: true };
  const c = t.data as Omit<Cadena, 'ventas'>, v = x.error ? null : (x.data as DetalleLote | null);
  return { ...vacio, opciones, cadena: { ...c, lote: { ...c.lote, turno_id: l.turno_id }, ventas: v && v.ventas } };
}
