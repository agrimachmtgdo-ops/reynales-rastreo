import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { BoletaPdf } from '@/lib/pdf/BoletaAcopioPdf';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

export type Boleta = BoletaPdf & { id: string };

/**
 * Fase 1 · A · Una boleta de acopio con su productor, producto, pesadas y quién la registró. null si no existe o no se
 * puede ver (por ejemplo, con el módulo apagado la tabla no muestra filas).
 */
export async function leerBoleta(supabase: Cliente, id: string): Promise<Boleta | null> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  const { data, error } = await supabase.from('boletas_acopio')
    .select(`id, numero, fecha, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg, neto_kg, placa, observaciones, registrado_por, registrado_en,
      anulada_en, anulada_motivo, proveedor:proveedores(nombre, codigo, documento, zona, municipio), producto:productos(nombre),
      pesadas:pesadas_boleta_acopio(numero, bruto_kg, sacos)`)
    .eq('id', id).maybeSingle();
  if (error || !data) return null;
  type Fila = {
    id: string; numero: number; fecha: string; sacos: number; bruto_kg: number; tara_saco_kg: number; tara_saco_config_kg: number; tara_kg: number; neto_kg: number;
    placa: string | null; observaciones: string | null; registrado_por: string | null; registrado_en: string; anulada_en: string | null; anulada_motivo: string | null;
    proveedor: { nombre: string; codigo: string; documento: string | null; zona: string | null; municipio: string | null } | null;
    producto: { nombre: string } | null; pesadas: { numero: number; bruto_kg: number; sacos: number }[] | null;
  };
  const b = data as unknown as Fila;
  let registradoPor = '—';
  if (b.registrado_por) {
    const { data: u } = await supabase.from('usuarios').select('nombre').eq('id', b.registrado_por).maybeSingle();
    registradoPor = (u as { nombre: string | null } | null)?.nombre || '—';
  }
  return {
    id: b.id, numero: b.numero, fecha: b.fecha,
    productor: b.proveedor ?? { nombre: '—', codigo: '—', documento: null, zona: null, municipio: null },
    producto: b.producto?.nombre ?? '—', placa: b.placa, observaciones: b.observaciones,
    pesadas: (b.pesadas ?? []).map((p) => ({ numero: p.numero, bruto_kg: Number(p.bruto_kg), sacos: p.sacos })).sort((x, y) => x.numero - y.numero),
    sacos: b.sacos, bruto_kg: Number(b.bruto_kg), tara_saco_kg: Number(b.tara_saco_kg),
    tara_saco_config_kg: Number(b.tara_saco_config_kg), tara_kg: Number(b.tara_kg), neto_kg: Number(b.neto_kg),
    registradoPor, registradoEn: b.registrado_en,
    anulada: b.anulada_en ? { en: b.anulada_en, motivo: b.anulada_motivo ?? '' } : null,
  };
}

// ---------------------------------------------------------------------------
// Fase 1 · B · Calidad, microlotes y aflatoxina
// ---------------------------------------------------------------------------

export type ValorCalidad = { rubro: string; nombre: string; unidad: string; valor: number; orden: number };
export type CalibreCalidad = { clase_id: string; codigo: string; pct: number; orden: number };
export type Analisis = {
  id: string; boleta_id: string; microlote_id: string | null; observaciones: string | null; registradoPor: string; registradoEn: string;
  valores: ValorCalidad[]; calibres: CalibreCalidad[];
  /** Algún rubro pasa su máximo para aceptar del catálogo (los microlotes nuevos de la boleta esperan laboratorio). */
  fuera_aceptacion: boolean; rubros_fuera: string[];
};
export type Microlote = {
  id: string; codigo: string; boleta_id: string; numero: number; proveedor_id: string; kg: number; ubicacion: string | null;
  estado: string; requiere_laboratorio: boolean; muestra: number; clase: { id: string; codigo: string } | null;
  destino: { id: string; nombre: string; limite_ppb: number; limite_b1_ppb: number | null; accion: string } | null;
  /** El resultado que manda: el peor de la muestra vigente, contra los límites del destino. */
  aflatoxina_resultado_id: string | null; aflatoxina_ppb: number | null; aflatoxina_b1_ppb: number | null;
  aflatoxina_limite_ppb: number | null; aflatoxina_limite_b1_ppb: number | null; aflatoxina_dictamen: string | null;
  decision_motivo: string | null; decision_en: string | null; creado_en: string; anulado_motivo: string | null;
};
export type Destino = { id: string; nombre: string; limite_ppb: number; limite_b1_ppb: number | null; accion: string; activo: boolean; orden: number };
export type RubroMuestra = {
  rubro: string; nombre: string; unidad: string; minimo: number; maximo: number; obligatorio: boolean; orden: number;
  tope_alerta: number | null; maximo_aceptar: number | null;
};
export type ResultadoAflatoxina = {
  id: string; muestra: number; ppb: number; b1_ppb: number | null; metodo: string; laboratorio: string | null; codigo_muestra: string | null;
  certificado: string | null; fecha: string; destino: string; limite_ppb: number; limite_b1_ppb: number | null; dictamen: string;
  cuenta: boolean; registradoPor: string; registradoEn: string;
};
export type ClaseOpcion = { id: string; codigo: string; nombre: string | null };

/** Nombres de los usuarios (para «registró», «decidió»…); un id que no se puede leer queda «—». */
export async function nombresUsuarios(supabase: Cliente, ids: (string | null | undefined)[]): Promise<Map<string, string>> {
  const unicos = [...new Set(ids.filter((x): x is string => !!x))];
  if (unicos.length === 0) return new Map();
  const { data } = await supabase.from('usuarios').select('id, nombre').in('id', unicos);
  return new Map(((data ?? []) as { id: string; nombre: string | null }[]).map((u) => [u.id, u.nombre || '—']));
}

const COLUMNAS_ANALISIS = 'id, boleta_id, microlote_id, observaciones, fuera_aceptacion, rubros_fuera, registrado_por, registrado_en, valores:valores_calidad_acopio(rubro, nombre, unidad, valor, orden), calibres:calibres_calidad_acopio(clase_id, codigo, pct, orden)';
type FilaAnalisis = {
  id: string; boleta_id: string; microlote_id: string | null; observaciones: string | null; registrado_por: string | null; registrado_en: string;
  fuera_aceptacion: boolean | null; rubros_fuera: string[] | null; valores: ValorCalidad[] | null; calibres: CalibreCalidad[] | null;
};
const aAnalisis = (a: FilaAnalisis, nombres: Map<string, string>): Analisis => ({
  id: a.id, boleta_id: a.boleta_id, microlote_id: a.microlote_id, observaciones: a.observaciones,
  registradoPor: (a.registrado_por && nombres.get(a.registrado_por)) || '—', registradoEn: a.registrado_en,
  fuera_aceptacion: a.fuera_aceptacion === true, rubros_fuera: a.rubros_fuera ?? [],
  valores: (a.valores ?? []).map((v) => ({ ...v, valor: Number(v.valor) })).sort((x, y) => x.orden - y.orden),
  calibres: (a.calibres ?? []).map((c) => ({ ...c, pct: Number(c.pct) })).sort((x, y) => x.orden - y.orden),
});

/** Análisis vigentes de una boleta: el de la boleta (microlote_id vacío) y los de sus microlotes. */
export async function leerCalidadBoleta(supabase: Cliente, boletaId: string): Promise<Analisis[]> {
  const { data } = await supabase.from('analisis_calidad_acopio').select(COLUMNAS_ANALISIS)
    .eq('boleta_id', boletaId).is('reemplazado_en', null);
  const filas = (data ?? []) as unknown as FilaAnalisis[];
  const nombres = await nombresUsuarios(supabase, filas.map((a) => a.registrado_por));
  return filas.map((a) => aAnalisis(a, nombres));
}

const COLUMNAS_MICROLOTE = `id, codigo, boleta_id, numero, proveedor_id, kg, ubicacion, estado, requiere_laboratorio, muestra,
  clase:clases_producto(id, codigo), destino:acopio_destinos(id, nombre, limite_ppb, limite_b1_ppb, accion),
  aflatoxina_resultado_id, aflatoxina_ppb, aflatoxina_b1_ppb, aflatoxina_limite_ppb, aflatoxina_limite_b1_ppb, aflatoxina_dictamen,
  decision_motivo, decision_en, creado_en, anulado_motivo`;
const num = (v: number | string | null | undefined) => (v == null ? null : Number(v));
const aMicrolote = (m: Microlote): Microlote => ({
  ...m, kg: Number(m.kg), muestra: Number(m.muestra ?? 1),
  aflatoxina_ppb: num(m.aflatoxina_ppb), aflatoxina_b1_ppb: num(m.aflatoxina_b1_ppb),
  aflatoxina_limite_ppb: num(m.aflatoxina_limite_ppb), aflatoxina_limite_b1_ppb: num(m.aflatoxina_limite_b1_ppb),
  destino: m.destino ? { ...m.destino, limite_ppb: Number(m.destino.limite_ppb), limite_b1_ppb: num(m.destino.limite_b1_ppb) } : null,
});

/** Microlotes de una boleta (también los anulados), en orden. */
export async function leerMicrolotesBoleta(supabase: Cliente, boletaId: string): Promise<Microlote[]> {
  const { data } = await supabase.from('microlotes_acopio').select(COLUMNAS_MICROLOTE).eq('boleta_id', boletaId).order('numero');
  return ((data ?? []) as unknown as Microlote[]).map(aMicrolote);
}

export type MicroloteDetalle = Microlote & {
  boleta: { id: string; numero: number; fecha: string; neto_kg: number; producto_id: string; anulada_en: string | null };
  productor: { id: string; nombre: string; codigo: string; documento: string | null; zona: string | null; municipio: string | null };
  eventos: { id: number; evento: string; estado: string; motivo: string | null; detalle: Record<string, unknown>; usuario: string; en: string }[];
  calidad: Analisis | null; calidadDeBoleta: boolean; creadoPor: string; decisionPor: string;
  /** Todos los resultados de laboratorio, del más nuevo al más viejo. */
  resultados: ResultadoAflatoxina[];
  /** Si está retenido para contramuestra: el margen (%) con que quedó retenido; null si no (o si la base no lo tiene). */
  contramuestraPct: number | null;
};

/** Un microlote con su boleta, su productor, su historia y su calidad vigente (la suya o, si no tiene, la de la boleta). */
export async function leerMicrolote(supabase: Cliente, id: string): Promise<MicroloteDetalle | null> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  const { data, error } = await supabase.from('microlotes_acopio')
    .select(`${COLUMNAS_MICROLOTE}, creado_por, decision_por,
      boleta:boletas_acopio(id, numero, fecha, neto_kg, producto_id, anulada_en),
      productor:proveedores(id, nombre, codigo, documento, zona, municipio),
      eventos:microlotes_acopio_eventos(id, evento, estado, motivo, detalle, usuario, en),
      resultados:resultados_aflatoxina_acopio(id, muestra, ppb, b1_ppb, metodo, laboratorio, codigo_muestra, certificado, fecha,
        limite_ppb, limite_b1_ppb, dictamen, cuenta, registrado_por, registrado_en, destino:acopio_destinos(nombre))`)
    .eq('id', id).maybeSingle();
  if (error || !data) return null;
  type Fila = Microlote & {
    creado_por: string | null; decision_por: string | null;
    boleta: MicroloteDetalle['boleta']; productor: MicroloteDetalle['productor'];
    resultados: (Omit<ResultadoAflatoxina, 'destino' | 'registradoPor' | 'registradoEn'> & {
      registrado_por: string | null; registrado_en: string; destino: { nombre: string } | null;
    })[] | null;
    eventos: { id: number; evento: string; estado: string; motivo: string | null; detalle: Record<string, unknown> | null; usuario: string | null; en: string }[] | null;
  };
  const m = data as unknown as Fila;
  const { data: an } = await supabase.from('analisis_calidad_acopio').select(COLUMNAS_ANALISIS)
    .eq('boleta_id', m.boleta_id).is('reemplazado_en', null);
  const analisis = (an ?? []) as unknown as FilaAnalisis[];
  const propio = analisis.find((a) => a.microlote_id === m.id);
  const deBoleta = analisis.find((a) => a.microlote_id === null);
  const eventos = m.eventos ?? [];
  const resultados = m.resultados ?? [];
  const nombres = await nombresUsuarios(supabase, [m.creado_por, m.decision_por, ...eventos.map((e) => e.usuario),
    ...resultados.map((r) => r.registrado_por), propio?.registrado_por, deBoleta?.registrado_por]);
  const elegido = propio ?? deBoleta;
  // Retener para contramuestra (20271210000100) se lee aparte: sin esa migración en la base, el microlote se ve igual.
  const { data: cm, error: errorCm } = await supabase.from('microlotes_acopio').select('aflatoxina_contramuestra_pct').eq('id', id).maybeSingle();
  const contramuestraPct = errorCm ? null : num((cm as { aflatoxina_contramuestra_pct: number | string | null } | null)?.aflatoxina_contramuestra_pct);
  return {
    contramuestraPct,
    ...aMicrolote(m),
    boleta: { ...m.boleta, neto_kg: Number(m.boleta.neto_kg) },
    productor: m.productor,
    eventos: eventos.sort((x, y) => x.id - y.id).map((e) => ({
      id: e.id, evento: e.evento, estado: e.estado, motivo: e.motivo, detalle: e.detalle ?? {},
      usuario: (e.usuario && nombres.get(e.usuario)) || '—', en: e.en,
    })),
    calidad: elegido ? aAnalisis(elegido, nombres) : null,
    calidadDeBoleta: !propio && !!deBoleta,
    creadoPor: (m.creado_por && nombres.get(m.creado_por)) || '—',
    decisionPor: (m.decision_por && nombres.get(m.decision_por)) || '—',
    resultados: resultados.map((r) => ({
      id: r.id, muestra: Number(r.muestra), ppb: Number(r.ppb), b1_ppb: num(r.b1_ppb), metodo: r.metodo, laboratorio: r.laboratorio,
      codigo_muestra: r.codigo_muestra, certificado: r.certificado, fecha: r.fecha, destino: r.destino?.nombre ?? '—',
      limite_ppb: Number(r.limite_ppb), limite_b1_ppb: num(r.limite_b1_ppb), dictamen: r.dictamen, cuenta: r.cuenta,
      registradoPor: (r.registrado_por && nombres.get(r.registrado_por)) || '—', registradoEn: r.registrado_en,
    })).sort((x, y) => y.registradoEn.localeCompare(x.registradoEn)),
  };
}

/** Destinos con su límite de aflatoxina (los activos primero, en su orden). */
export async function leerDestinos(supabase: Cliente): Promise<Destino[]> {
  const { data } = await supabase.from('acopio_destinos').select('id, nombre, limite_ppb, limite_b1_ppb, accion, activo, orden').order('orden').order('nombre');
  return ((data ?? []) as Destino[]).map((d) => ({ ...d, limite_ppb: Number(d.limite_ppb), limite_b1_ppb: num(d.limite_b1_ppb) }))
    .sort((x, y) => Number(y.activo) - Number(x.activo));
}

/**
 * Qué se mide en la muestra del producto: los rubros de la Fase 0 (rubros_de_recepcion, sin la aflatoxina, que va por
 * microlote) y sus calibres (los del producto o de su producto base, de materia prima o aditivo), como la base.
 */
export async function leerMuestraProducto(supabase: Cliente, productoId: string): Promise<{ rubros: RubroMuestra[]; clases: ClaseOpcion[] }> {
  const { data: p } = await supabase.from('productos').select('id, producto_base_id').eq('id', productoId).maybeSingle();
  const familia = [productoId, (p as { producto_base_id: string | null } | null)?.producto_base_id].filter((x): x is string => !!x);
  const [{ data: rubros }, { data: clases }] = await Promise.all([
    supabase.rpc('rubros_de_recepcion', { p_productos: [productoId] }),
    supabase.from('clases_producto').select('id, codigo, nombre, orden, productos!inner(tipo_material)')
      .in('producto_id', familia).in('productos.tipo_material', ['materia_prima', 'aditivo']).eq('activo', true).order('orden'),
  ]);
  return {
    rubros: ((rubros ?? []) as RubroMuestra[]).filter((r) => r.rubro !== 'aflatoxina')
      .map((r) => ({ ...r, minimo: Number(r.minimo), maximo: Number(r.maximo), tope_alerta: num(r.tope_alerta), maximo_aceptar: num(r.maximo_aceptar) }))
      .sort((x, y) => x.orden - y.orden),
    clases: ((clases ?? []) as unknown as (ClaseOpcion & { orden: number })[]).map(({ id, codigo, nombre }) => ({ id, codigo, nombre })),
  };
}

/** Lo mínimo de una boleta para la calidad y los microlotes: número, neto, producto, productor y si está anulada. */
export type BoletaBase = {
  id: string; numero: number; fecha: string; neto_kg: number; producto_id: string; anulada_en: string | null;
  productor: { id: string; nombre: string; codigo: string } | null;
};
export async function leerBoletaBase(supabase: Cliente, id: string): Promise<BoletaBase | null> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  const { data, error } = await supabase.from('boletas_acopio')
    .select('id, numero, fecha, neto_kg, producto_id, anulada_en, productor:proveedores(id, nombre, codigo)').eq('id', id).maybeSingle();
  if (error || !data) return null;
  const b = data as unknown as BoletaBase;
  return { ...b, neto_kg: Number(b.neto_kg) };
}

/** Fase 1 · B · Últimos cambios de la configuración de la calidad y de los destinos (con motivo, quién y cuándo). */
export type CambioCalidad = { id: number; tipo: string; antes: Record<string, unknown> | null; despues: Record<string, unknown>; motivo: string | null; usuario: string; en: string };
export async function leerCambiosCalidad(supabase: Cliente, limite = 10): Promise<CambioCalidad[]> {
  const { data } = await supabase.from('acopio_calidad_cambios').select('id, tipo, antes, despues, motivo, usuario, en').order('en', { ascending: false }).limit(limite);
  const filas = (data ?? []) as (Omit<CambioCalidad, 'usuario'> & { usuario: string | null })[];
  const nombres = await nombresUsuarios(supabase, filas.map((f) => f.usuario));
  return filas.map((f) => ({ ...f, usuario: (f.usuario && nombres.get(f.usuario)) || '—' }));
}
