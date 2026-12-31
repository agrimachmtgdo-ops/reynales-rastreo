import 'server-only';
import { cache } from 'react';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { empresaCompleta } from '@/lib/empresa';
import { nombrePerfiles } from '@/lib/perfiles';
import type { Parametro } from '@/lib/calidad';
import type { Requisito } from '@/lib/calidadServidor';
import { faltaModulo, TOLERANCIA_TARDIA_MIN, vigentes, type EstadoProceso, type FichaLoteCalidad, type FilaHistorial } from '@/lib/calidadOperativa';
import { armarCastigos, armarCastigosPropios, armarRubros, type CastigoPropio, type CastigoRubro, type Recepcion, type RubroRecepcion } from '@/lib/recepciones';
import { nombreRojoFenol, claseRojoFenol } from '@/lib/calidad';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
type Persona = { nombre: string } | null;
const UUID = /^[0-9a-f-]{36}$/i;
export const uuidDe = (v: string | string[] | undefined): string | null => (typeof v === 'string' && UUID.test(v) ? v : null);
export const textoDe = (v: string | string[] | undefined): string => (typeof v === 'string' ? v.trim().slice(0, 80) : '');

/** Cliente, permisos, planta y función de quien mira: lo que lleva la cabecera de las cuatro vistas. */
export const contextoCalidad = cache(async () => {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, empresa, { data: sesion }, { data: control }] = await Promise.all([consultarPermisos(supabase), empresaCompleta(supabase), supabase.auth.getUser(),
    supabase.from('controles_produccion').select('valor').eq('clave', 'calidad_operativa').maybeSingle()]);
  return { supabase, permisos, planta: empresa.ciudad?.split(',')[0]?.trim() || 'Yacuiba', funcion: nombrePerfiles(permisos.perfiles), usuario: sesion.user?.id ?? 'sin-sesion',
    /** Minutos desde los que un registro es tardío: el valor del control de la base. */
    tolerancia: Number((control as { valor: number | null } | null)?.valor ?? TOLERANCIA_TARDIA_MIN) };
});

/**
 * Pone el nombre de quien registró, abrió, cerró o emitió. La lista de usuarios solo la lee el administrador; la base da
 * aparte los nombres de quienes figuran en registros de Calidad, y nada más de ellos.
 */
const responsables = cache(async () => {
  const { data, error } = await (await crearClienteServidor()).rpc('calidad_responsables');
  return { modulo: !faltaModulo(error), nombres: new Map(((data ?? []) as { id: string; nombre: string }[]).map((u) => [u.id, u.nombre])) };
});
/** ¿La base ya tiene el módulo? Se pregunta antes de leer sus columnas: sin él no hay una lectura fallida, hay otra pantalla. */
export const hayModulo = async () => (await responsables()).modulo;
async function conNombres(): Promise<(datos: unknown) => unknown> {
  const { nombres } = await responsables();
  const poner = (v: unknown): unknown => Array.isArray(v) ? v.map(poner) : v && typeof v === 'object'
    ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, /^(usuario|emitio|abrio|cerro)$/.test(k) ? (typeof x === 'string' && nombres.has(x) ? { nombre: nombres.get(x) } : null) : /^(valores|antes|despues|respaldo)$/.test(k) ? x : poner(x)])) : v;
  return poner;
}

/** Enlaces firmados (30 min) de fotos, evidencias e informes. */
export async function firmar(supabase: Cliente, rutas: string[]): Promise<Record<string, string>> {
  const unicas = [...new Set(rutas)];
  if (!unicas.length) return {};
  const { data } = await supabase.storage.from('documentos').createSignedUrls(unicas, 60 * 30);
  return Object.fromEntries((data ?? []).flatMap((f) => (f.path && f.signedUrl ? [[f.path, f.signedUrl]] : [])));
}

// ── Recepción ───────────────────────────────────────────────────────────────────────────────────────────────────────

export interface EvaluacionRecepcion {
  id: string; recepcion_id: string; tomada_en: string; tardio_motivo: string | null; antes: Record<string, unknown>; despues: Record<string, unknown>; cambio_motivo: string | null;
  decision: 'aceptada' | 'condicion' | 'rechazada'; medida: string | null; responsable: string | null; seguimiento: string | null; creado_en: string; usuario: Persona;
}
export type RecepcionCalidad = Recepcion & { decision?: 'aceptada' | 'condicion' | 'rechazada' | null; decision_motivo?: string | null; olor?: string | null; insectos_vivos?: boolean | null; evaluaciones: EvaluacionRecepcion[] };

const SEL_EVALUACION = '*, usuario:registrado_por';
const SEL_RECEPCION = '*, proveedor:proveedores(codigo, nombre, zona), producto:productos(nombre, codigo), silo:silos(codigo, nombre), lote:lotes_producidos(id, codigo, estado)';

export async function cargarRecepciones(supabase: Cliente, elegida: string | null): Promise<{ modulo: boolean; camiones: RecepcionCalidad[]; aditivos: { id: string; codigo: string; producto: string; fecha: string }[]; actual: RecepcionCalidad | null }> {
  const [{ data }, { data: cuarentena }, una] = await Promise.all([
    supabase.from('recepciones_planta').select(SEL_RECEPCION).eq('estado', 'en_planta').is('anulada_en', null).in('tipo', ['materia_prima', 'soya']).order('entrada_en', { ascending: true }).limit(100),
    supabase.from('lotes_producidos').select('id, codigo, creado_en, producto:productos(nombre)').eq('clase', 'aditivo').in('estado', ['en_analisis', 'retenido']).order('creado_en').limit(20),
    elegida ? supabase.from('recepciones_planta').select(SEL_RECEPCION).eq('id', elegida).maybeSingle() : Promise.resolve({ data: null }),
  ]);
  const lista = (data ?? []) as unknown as RecepcionCalidad[];
  const suelta = una.data as unknown as RecepcionCalidad | null;
  const todas = suelta && !lista.some((r) => r.id === suelta.id) ? [...lista, suelta] : lista;
  const ev = await supabase.from('calidad_recepciones').select(SEL_EVALUACION).in('recepcion_id', todas.length ? todas.map((r) => r.id) : ['00000000-0000-0000-0000-000000000000']).order('creado_en', { ascending: false });
  const nom = await conNombres();
  const evaluaciones = nom(ev.data ?? []) as unknown as EvaluacionRecepcion[];
  const conEvaluaciones = (r: RecepcionCalidad): RecepcionCalidad => ({ ...r, evaluaciones: evaluaciones.filter((e) => e.recepcion_id === r.id) });
  return {
    modulo: !faltaModulo(ev.error), camiones: lista.map(conEvaluaciones),
    aditivos: ((cuarentena ?? []) as unknown as { id: string; codigo: string; creado_en: string; producto: { nombre: string } | null }[]).map((l) => ({ id: l.id, codigo: l.codigo, fecha: l.creado_en, producto: l.producto?.nombre ?? '—' })),
    actual: elegida ? (todas.filter((r) => r.id === elegida).map(conEvaluaciones)[0] ?? null) : null,
  };
}

export interface FichaRubros { rubros: RubroRecepcion[]; castigos: CastigoRubro[]; propios: CastigoPropio[] }
/** Rubros y límites vigentes del producto, los mismos de la entrada de Báscula. */
export async function rubrosDelProducto(supabase: Cliente, producto: string): Promise<FichaRubros> {
  const [{ data: p }, { data: filas }] = await Promise.all([
    supabase.from('productos').select('recepcion_humedad_tope, recepcion_impurezas_tope, castigos:castigos_recepcion(rubro, tramos, maximo, obligatorio)').eq('id', producto).maybeSingle(),
    supabase.rpc('rubros_de_recepcion', { p_productos: [producto] }),
  ]);
  const x = p as unknown as { recepcion_humedad_tope: number | null; recepcion_impurezas_tope: number | null; castigos: Parameters<typeof armarCastigos>[0] } | null;
  const rubros = armarRubros((filas ?? []) as Partial<RubroRecepcion>[], 'materia_prima', x?.recepcion_humedad_tope ?? null, x?.recepcion_impurezas_tope ?? null);
  return { rubros, castigos: armarCastigos(x?.castigos), propios: armarCastigosPropios(x?.castigos, rubros) };
}

// ── Control en proceso ──────────────────────────────────────────────────────────────────────────────────────────────

export interface MuestraRojo {
  id: string; turno_id: string | null; equipo_id: string | null; lote_id: string | null; resultado: string; tomada_en: string | null; creado_en: string; tardio_motivo: string | null; temperatura_c: number | null; humedad_pct: number | null;
  aspecto: string | null; nota: string | null; fotos: string[]; corrige_id: string | null; correccion_motivo: string | null; usuario: Persona; equipo: { nombre: string } | null; lote: { codigo: string } | null;
}
export interface MuestraSeleccion {
  id: string; turno_id: string; lote_id: string | null; tomada_en: string; creado_en: string; tardio_motivo: string | null; punto: string; valores: Record<string, number>; limites: { id: string; nombre: string; unidad: string | null; minimo: number | null; maximo: number | null }[];
  fuera_limite: string[]; evaluacion: 'conforme' | 'desviado'; nota: string | null; corrige_id: string | null; correccion_motivo: string | null; usuario: Persona; lote: { codigo: string } | null;
}
export interface Desviacion {
  id: string; prueba_id: string | null; seleccion_id: string | null; descripcion: string; abierta_en: string; resolucion: string | null; resolucion_motivo: string | null; cerrada_en: string | null;
  abrio: Persona; cerro: Persona; prueba: MuestraRojo | null; seleccion: MuestraSeleccion | null;
  seguimientos: { id: string; avisado_a: string | null; accion: string | null; evidencias: string[]; sin_evidencia: string | null; contramuestra_prueba_id: string | null; contramuestra_seleccion_id: string | null; creado_en: string; usuario: Persona }[];
}
const SEL_ROJO = 'id, turno_id, equipo_id, lote_id, resultado, tomada_en, creado_en, tardio_motivo, temperatura_c, humedad_pct, aspecto, nota, fotos, corrige_id, correccion_motivo, usuario:registrado_por, equipo:equipos_planta(nombre), lote:lotes_producidos(codigo)';
const SEL_SELECCION = 'id, turno_id, lote_id, tomada_en, creado_en, tardio_motivo, punto, valores, limites, fuera_limite, evaluacion, nota, corrige_id, correccion_motivo, usuario:registrado_por, lote:lotes_producidos(codigo)';
const SEL_DESVIACION = `id, prueba_id, seleccion_id, descripcion, abierta_en, resolucion, resolucion_motivo, cerrada_en, abrio:abierta_por, cerro:cerrada_por,
  prueba:pruebas_rojo_fenol!calidad_desviaciones_prueba_id_fkey(${SEL_ROJO}), seleccion:calidad_seleccion!calidad_desviaciones_seleccion_id_fkey(${SEL_SELECCION}),
  seguimientos:calidad_seguimientos(id, avisado_a, accion, evidencias, sin_evidencia, contramuestra_prueba_id, contramuestra_seleccion_id, creado_en, usuario:registrado_por)`;

export interface ProductoSeleccion { id: string; nombre: string; parametros: Parametro[] }
export interface Proceso { estado: EstadoProceso; rojo: MuestraRojo[]; seleccion: MuestraSeleccion[]; abiertas: Desviacion[]; productos: ProductoSeleccion[] }

/** Todo el control en proceso, o null si la base aún no tiene el módulo. */
export async function cargarProceso(supabase: Cliente): Promise<Proceso | 'sin_modulo' | 'sin_permiso'> {
  const r = await supabase.rpc('calidad_proceso_estado');
  if (faltaModulo(r.error)) return 'sin_modulo';
  if (r.error || !r.data) return 'sin_permiso';
  const estado = r.data as EstadoProceso;
  const ids = estado.turnos.map((t) => t.id);
  const [rojo, seleccion, abiertas, productos] = await Promise.all([
    ids.length ? supabase.from('pruebas_rojo_fenol').select(SEL_ROJO).in('turno_id', ids).order('tomada_en', { ascending: false }).limit(500) : Promise.resolve({ data: [] }),
    ids.length ? supabase.from('calidad_seleccion').select(SEL_SELECCION).in('turno_id', ids).order('tomada_en', { ascending: false }).limit(500) : Promise.resolve({ data: [] }),
    supabase.from('calidad_desviaciones').select(SEL_DESVIACION).is('cerrada_en', null).order('abierta_en').limit(100),
    supabase.from('productos').select('id, nombre, parametros:parametros_analisis(*)').eq('activo', true).eq('control_fisico', true).is('producto_base_id', null).order('nombre'),
  ]);
  const nom = await conNombres();
  return {
    estado, rojo: nom(rojo.data ?? []) as unknown as MuestraRojo[], seleccion: nom(seleccion.data ?? []) as unknown as MuestraSeleccion[], abiertas: nom(abiertas.data ?? []) as unknown as Desviacion[],
    productos: ((productos.data ?? []) as unknown as { id: string; nombre: string; parametros: Parametro[] }[])
      .map((p) => ({ ...p, parametros: p.parametros.filter((x) => x.activo && x.momento === 'planta' && x.tipo === 'numero' && !x.clase_tamano).sort((a, b) => a.orden - b.orden) })).filter((p) => p.parametros.length > 0),
  };
}

export async function cargarDesviacion(supabase: Cliente, id: string): Promise<Desviacion | null> {
  const { data } = await supabase.from('calidad_desviaciones').select(SEL_DESVIACION).eq('id', id).maybeSingle();
  return (await conNombres())(data) as Desviacion | null;
}
/** Contramuestras de una desviación, con su resultado. */
export async function cargarContramuestras(supabase: Cliente, d: Desviacion): Promise<{ rojo: MuestraRojo[]; seleccion: MuestraSeleccion[] }> {
  const r = d.seguimientos.map((s) => s.contramuestra_prueba_id).filter((x): x is string => !!x);
  const s = d.seguimientos.map((x) => x.contramuestra_seleccion_id).filter((x): x is string => !!x);
  const [a, b] = await Promise.all([
    r.length ? supabase.from('pruebas_rojo_fenol').select(SEL_ROJO).in('id', r).order('tomada_en') : Promise.resolve({ data: [] }),
    s.length ? supabase.from('calidad_seleccion').select(SEL_SELECCION).in('id', s).order('tomada_en') : Promise.resolve({ data: [] }),
  ]);
  const nom = await conNombres();
  return { rojo: nom(a.data ?? []) as unknown as MuestraRojo[], seleccion: nom(b.data ?? []) as unknown as MuestraSeleccion[] };
}

// ── Producto terminado ──────────────────────────────────────────────────────────────────────────────────────────────

export interface LoteCalidad {
  id: string; codigo: string; estado: string; presentacion: string; nave: string | null; fecha_produccion: string; creado_en: string; kg_producidos: number; unidades_producidas: number | null; abiertas?: number;
  producto: { id: string; nombre: string; producto_base_id: string | null; clase_tamano: string | null } | null;
}
export interface AnalisisVersion {
  id: string; tipo: 'planta' | 'laboratorio'; etapa: 'inicio' | 'medio' | 'final' | null; laboratorio: string | null; numero_informe: string | null; fecha_muestra: string | null; tomada_en: string | null; tardio_motivo: string | null; parcial: boolean;
  cubre_lote: boolean | null; cobertura_nota: string | null; version_lote: string | null; kg_cubiertos: number | null; valores: Record<string, number | boolean>; limites: Parametro[] | null; fuera_limite: string[]; archivos: string[]; nota: string | null;
  corrige_id: string | null; correccion_motivo: string | null; creado_en: string; usuario: Persona;
}
const SEL_LOTE = 'id, codigo, estado, presentacion, nave, fecha_produccion, creado_en, kg_producidos, unidades_producidas, producto:productos(id, nombre, producto_base_id, clase_tamano)';

export async function cargarLotesPorDictaminar(supabase: Cliente, q: string): Promise<LoteCalidad[]> {
  const { data } = await supabase.from('lotes_producidos').select(SEL_LOTE).eq('clase', 'terminado').in('estado', ['en_produccion', 'en_analisis', 'retenido']).order('fecha_produccion', { ascending: true }).limit(400);
  const { data: desviadas } = await supabase.from('calidad_desviaciones').select('prueba:pruebas_rojo_fenol!calidad_desviaciones_prueba_id_fkey(lote_id), seleccion:calidad_seleccion!calidad_desviaciones_seleccion_id_fkey(lote_id)').is('cerrada_en', null).limit(500);
  const abiertas = new Map<string, number>();
  for (const d of (desviadas ?? []) as unknown as { prueba: { lote_id: string | null } | null; seleccion: { lote_id: string | null } | null }[]) {
    const l = d.prueba?.lote_id ?? d.seleccion?.lote_id;
    if (l) abiertas.set(l, (abiertas.get(l) ?? 0) + 1);
  }
  const n = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  const { fechaBo } = await import('@/lib/fechas');
  return ((data ?? []) as unknown as LoteCalidad[]).map((l) => ({ ...l, abiertas: abiertas.get(l.id) ?? 0 }))
    .filter((l) => !q || n(`${l.codigo} ${l.producto?.nombre ?? ''} ${fechaBo(l.fecha_produccion)}`).includes(n(q)));
}

export interface LoteParaEvaluar {
  lote: LoteCalidad; plantilla: { id: string; nombre: string; control_rojo_fenol: boolean; control_fisico: boolean; muestreo_tres_etapas: boolean };
  ficha: FichaLoteCalidad; requisitos: Requisito[]; parametros: Parametro[]; analisis: AnalisisVersion[]; rojo: MuestraRojo[]; seleccion: MuestraSeleccion[];
  sinVincular: { id: string; texto: string }[]; enlaces: Record<string, string>;
}
const etiquetaMuestra = (que: string, en: string | null) => ({ que, en });

export async function cargarLoteParaEvaluar(supabase: Cliente, id: string): Promise<LoteParaEvaluar | null | 'sin_modulo'> {
  const [{ data: l }, f] = await Promise.all([supabase.from('lotes_producidos').select(`${SEL_LOTE}, clase`).eq('id', id).maybeSingle(), supabase.rpc('calidad_lote_ficha', { p_lote: id })]);
  if (faltaModulo(f.error)) return 'sin_modulo';
  const lote = l as unknown as (LoteCalidad & { clase: string }) | null;
  if (!lote?.producto || lote.clase !== 'terminado' || !f.data) return null;
  const ficha = f.data as FichaLoteCalidad;
  const plantillaId = lote.producto.producto_base_id ?? lote.producto.id;
  const turnos = ficha.turnos.map((t) => t.id);
  const [plantilla, parametros, requisitos, analisis, rojo, seleccion, sueltasR, sueltasS] = await Promise.all([
    supabase.from('productos').select('id, nombre, control_rojo_fenol, control_fisico, muestreo_tres_etapas').eq('id', plantillaId).maybeSingle(),
    supabase.from('parametros_analisis').select('*').eq('producto_id', plantillaId).order('orden').order('nombre'),
    supabase.rpc('requisitos_liberar', { p_lote: id }),
    supabase.from('analisis_lote').select('*, usuario:registrado_por').eq('lote_id', id).order('creado_en', { ascending: false }),
    supabase.from('pruebas_rojo_fenol').select(SEL_ROJO).eq('lote_id', id).order('creado_en', { ascending: false }),
    supabase.from('calidad_seleccion').select(SEL_SELECCION).eq('lote_id', id).order('tomada_en', { ascending: false }),
    turnos.length ? supabase.from('pruebas_rojo_fenol').select(SEL_ROJO).in('turno_id', turnos).is('lote_id', null) : Promise.resolve({ data: [] }),
    turnos.length ? supabase.from('calidad_seleccion').select(SEL_SELECCION).in('turno_id', turnos).is('lote_id', null) : Promise.resolve({ data: [] }),
  ]);
  if (!plantilla.data) return null;
  const nom = await conNombres();
  const { fechaHoraBo } = await import('@/lib/fechas');
  const an = nom(analisis.data ?? []) as unknown as AnalisisVersion[];
  const ro = nom(rojo.data ?? []) as unknown as MuestraRojo[];
  const sueltas = [
    ...vigentes((sueltasR.data ?? []) as unknown as MuestraRojo[]).map((m) => ({ id: m.id, ...etiquetaMuestra(`${m.equipo?.nombre ?? 'Extrusora'} · ${nombreRojoFenol(m.resultado)}`, m.tomada_en) })),
    ...vigentes((sueltasS.data ?? []) as unknown as MuestraSeleccion[]).map((m) => ({ id: m.id, ...etiquetaMuestra(`Selección · ${m.punto} · ${m.evaluacion === 'conforme' ? 'Conforme' : 'Desviada'}`, m.tomada_en) })),
  ];
  return {
    lote, plantilla: plantilla.data as LoteParaEvaluar['plantilla'], ficha, requisitos: (requisitos.data ?? []) as Requisito[], parametros: (parametros.data ?? []) as Parametro[], analisis: an, rojo: ro,
    seleccion: nom(seleccion.data ?? []) as unknown as MuestraSeleccion[], sinVincular: sueltas.map((s) => ({ id: s.id, texto: `${fechaHoraBo(s.en)} · ${s.que}` })),
    enlaces: await firmar(supabase, [...an.flatMap((a) => a.archivos), ...ro.flatMap((p) => p.fotos)]),
  };
}

// ── Historial ───────────────────────────────────────────────────────────────────────────────────────────────────────

export interface VersionCoa {
  id: string; version: number; numero: string; conforme: boolean; emitido_en: string; sustituida_en: string | null; sustituida_motivo: string | null; emitio: Persona;
  respaldo: { ficha: string | null; motivo: string | null; kg: number | null; resultados: { nombre: string; etapa: string | null; unidad: string | null; valor: number | boolean | null; dictamen: string; minimo: number | null; maximo: number | null; aceptado: boolean | null; referencia: string | null }[] };
}
export interface ConsultaCoa { id: number; version: number | null; accion: 'consulta' | 'emision'; creado_en: string; usuario: Persona }

/** Registros de Calidad entre dos fechas (hora de Bolivia), en una sola lista. */
export async function cargarHistorial(supabase: Cliente, desde: string, hasta: string): Promise<{ modulo: boolean; filas: FilaHistorial[] }> {
  const a = `${desde}T00:00:00-04:00`; const b = `${hasta}T23:59:59.999-04:00`;
  const LOTE = 'lote:lotes_producidos(id, codigo, producto:productos(nombre))';
  type L = { id: string; codigo: string; producto: { nombre: string } | null } | null;
  const [an, ro, se, re, co] = await Promise.all([
    supabase.from('analisis_lote').select(`id, tipo, etapa, creado_en, fuera_limite, fuera_rechazo, numero_informe, parcial, corrige_id, usuario:registrado_por, ${LOTE}`).gte('creado_en', a).lte('creado_en', b).order('creado_en', { ascending: false }).limit(1000),
    supabase.from('pruebas_rojo_fenol').select(`id, resultado, tomada_en, creado_en, corrige_id, turno_id, usuario:registrado_por, equipo:equipos_planta(nombre), ${LOTE}`).gte('creado_en', a).lte('creado_en', b).order('creado_en', { ascending: false }).limit(1000),
    supabase.from('calidad_seleccion').select(`id, punto, evaluacion, tomada_en, creado_en, corrige_id, usuario:registrado_por, ${LOTE}`).gte('creado_en', a).lte('creado_en', b).order('creado_en', { ascending: false }).limit(1000),
    supabase.from('calidad_recepciones').select('id, decision, tomada_en, creado_en, recepcion_id, usuario:registrado_por, recepcion:recepciones_planta(ticket_entrada, placa, producto:productos(nombre))').gte('creado_en', a).lte('creado_en', b).order('creado_en', { ascending: false }).limit(1000),
    supabase.from('coa_versiones').select(`id, version, numero, conforme, emitido_en, sustituida_en, emitio:emitido_por, ${LOTE}`).gte('emitido_en', a).lte('emitido_en', b).order('emitido_en', { ascending: false }).limit(1000),
  ]);
  if (faltaModulo(re.error)) return { modulo: false, filas: [] };
  const nom = await conNombres();
  const filas: FilaHistorial[] = [];
  const corregidas = (l: unknown) => new Set(((l ?? []) as { corrige_id: string | null }[]).map((x) => x.corrige_id).filter(Boolean));
  const poner = (f: Omit<FilaHistorial, 'loteId' | 'referencia' | 'producto'>, l: L) => filas.push({ ...f, loteId: l?.id ?? null, referencia: l?.codigo ?? 'Sin lote', producto: l?.producto?.nombre ?? '—' });
  const cAn = corregidas(an.data);
  for (const x of nom(an.data ?? []) as unknown as { id: string; tipo: string; etapa: string | null; creado_en: string; fuera_limite: string[]; fuera_rechazo: string[] | null; numero_informe: string | null; parcial: boolean; usuario: Persona; lote: L }[]) {
    const malo = x.fuera_rechazo?.length ? 'pendiente' : x.fuera_limite.length ? 'alerta' : 'ok';
    poner({ clave: `a-${x.id}`, en: x.creado_en, que: x.tipo === 'planta' ? 'Análisis de planta' : `Informe externo${x.numero_informe ? ` ${x.numero_informe}` : ''}`, resultado: x.fuera_limite.length ? `Fuera de límite: ${x.fuera_limite.join(', ')}` : 'Sin valores fuera de límite', tono: malo,
      responsable: x.usuario?.nombre ?? '—', estado: cAn.has(x.id) ? 'Corregida' : x.parcial ? 'Avance' : 'Vigente', href: x.lote ? `/calidad/historial?lote=${x.lote.id}` : null }, x.lote);
  }
  const cRo = corregidas(ro.data);
  for (const x of nom(ro.data ?? []) as unknown as { id: string; resultado: string; tomada_en: string | null; creado_en: string; usuario: Persona; equipo: { nombre: string } | null; lote: L }[]) {
    poner({ clave: `r-${x.id}`, en: x.tomada_en ?? x.creado_en, que: `Rojo fenol${x.equipo ? ` · ${x.equipo.nombre}` : ''}`, resultado: nombreRojoFenol(x.resultado), tono: claseRojoFenol(x.resultado) as FilaHistorial['tono'], responsable: x.usuario?.nombre ?? '—', estado: cRo.has(x.id) ? 'Corregida' : 'Vigente', href: x.lote ? `/calidad/historial?lote=${x.lote.id}` : null }, x.lote);
  }
  const cSe = corregidas(se.data);
  for (const x of nom(se.data ?? []) as unknown as { id: string; punto: string; evaluacion: string; tomada_en: string; usuario: Persona; lote: L }[]) {
    poner({ clave: `s-${x.id}`, en: x.tomada_en, que: `Selección · ${x.punto}`, resultado: x.evaluacion === 'conforme' ? 'Conforme' : 'Desviada', tono: x.evaluacion === 'conforme' ? 'ok' : 'alerta', responsable: x.usuario?.nombre ?? '—', estado: cSe.has(x.id) ? 'Corregida' : 'Vigente', href: x.lote ? `/calidad/historial?lote=${x.lote.id}` : null }, x.lote);
  }
  const vistas = new Set<string>();
  for (const x of nom(re.data ?? []) as unknown as { id: string; decision: string; tomada_en: string; recepcion_id: string; usuario: Persona; recepcion: { ticket_entrada: string | null; placa: string | null; producto: { nombre: string } | null } | null }[]) {
    filas.push({ clave: `c-${x.id}`, en: x.tomada_en, que: 'Recepción', referencia: [x.recepcion?.ticket_entrada && `Ticket ${x.recepcion.ticket_entrada}`, x.recepcion?.placa].filter(Boolean).join(' · ') || 'Entrega', producto: x.recepcion?.producto?.nombre ?? '—',
      resultado: x.decision === 'aceptada' ? 'Aceptado' : x.decision === 'condicion' ? 'Con condición' : 'Rechazado', tono: x.decision === 'aceptada' ? 'ok' : x.decision === 'condicion' ? 'alerta' : 'pendiente', responsable: x.usuario?.nombre ?? '—',
      estado: vistas.has(x.recepcion_id) ? 'Corregida' : 'Vigente', loteId: null, href: `/calidad/recepcion?r=${x.recepcion_id}` });
    vistas.add(x.recepcion_id);
  }
  for (const x of nom(co.data ?? []) as unknown as { id: string; version: number; numero: string; conforme: boolean; emitido_en: string; sustituida_en: string | null; emitio: Persona; lote: L }[]) {
    poner({ clave: `v-${x.id}`, en: x.emitido_en, que: `Certificado ${x.numero} v${x.version}`, resultado: x.conforme ? 'Conforme' : 'Liberado con revisión pendiente', tono: x.sustituida_en ? 'gris' : x.conforme ? 'ok' : 'alerta', responsable: x.emitio?.nombre ?? '—', estado: x.sustituida_en ? 'Histórica' : 'Vigente', href: x.lote ? `/calidad/historial?lote=${x.lote.id}` : null }, x.lote);
  }
  return { modulo: true, filas };
}

/** Certificado del lote: versiones, consultas y número. */
export async function cargarCertificados(supabase: Cliente, lote: string) {
  const [v, c, n, cambios] = await Promise.all([
    supabase.from('coa_versiones').select('id, version, numero, conforme, respaldo, emitido_en, sustituida_en, sustituida_motivo, emitio:emitido_por').eq('lote_id', lote).order('version', { ascending: false }),
    supabase.from('coa_consultas').select('id, version, accion, creado_en, usuario:usuario_id').eq('lote_id', lote).order('creado_en', { ascending: false }).limit(30),
    supabase.from('coa_lotes').select('numero').eq('lote_id', lote).maybeSingle(),
    supabase.from('cambios_estado_lote').select('id, estado_anterior, estado_nuevo, motivo, automatico, creado_en, tipo, usuario:registrado_por').eq('lote_id', lote).order('creado_en', { ascending: false }),
  ]);
  const nom = await conNombres();
  return { versiones: nom(v.data ?? []) as unknown as VersionCoa[], consultas: nom(c.data ?? []) as unknown as ConsultaCoa[], numero: (n.data as { numero: string } | null)?.numero ?? null,
    cambios: nom(cambios.data ?? []) as unknown as { id: string; estado_anterior: string; estado_nuevo: string; motivo: string | null; automatico: boolean; creado_en: string; tipo: string | null; usuario: Persona }[] };
}
