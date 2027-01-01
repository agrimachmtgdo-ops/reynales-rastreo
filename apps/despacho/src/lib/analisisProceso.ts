import 'server-only';
import { contextoAnalisis, nombresAnalisis } from '@/lib/analisisServidor';
import { cargarContramuestras, cargarDesviacion, cargarProceso, type Desviacion, type MuestraRojo, type MuestraSeleccion, type ProductoSeleccion } from '@/lib/calidadOperativaServidor';
import type { TurnoProceso } from '@/lib/calidadOperativa';

export interface Marcha { turno_id: string; equipo_id: string; tramos: { desde: string; hasta: string }[]; minutos: number | null; sin_hora: number | null; hasta: string | null; silo: string | null }
/** Una muestra de cualquiera de las dos líneas, para listas e historial. */
export interface Muestra {
  id: string; linea: 'harina' | 'leche'; equipo: string; equipoId: string | null; turnoId: string | null; loteId: string | null; lote: string | null; en: string; /** false: nadie anotó a qué hora se tomó; «en» es la del registro y no se muestra como toma. */ toma: boolean; registrada: string; resultado: string; bien: boolean; quien: string; detalle: string[]; corregida: boolean; corrige: boolean; contra: string | null;
  crudo: { resultado: string; temperatura_c: number | null; humedad_pct: number | null; nota: string | null; valores?: Record<string, number> } | null;
}
export interface Caso { id: string; clave: string; linea: 'harina' | 'leche'; titulo: string; equipo: string; equipoId: string | null; turnoId: string | null; punto: string | null; lote: string | null; loteId: string | null; estadoLote: string | null; desde: string; toma: boolean; abierta: string; acciones: string[]; contras: { en: string; resultado: string; bien: boolean }[]; medir: { id: string; nombre: string; unidad: string | null }[]; cerrada: string | null }
export interface DatosProceso { turnos: TurnoProceso[]; marcha: Marcha[]; muestras: Muestra[]; casos: Caso[]; productos: ProductoSeleccion[]; frecuencia: number | null; autorizado: boolean; ahora: number }

const RESULTADO: Record<string, string> = { adecuado: 'Adecuado', crudo: 'Crudo', revisar: 'Otro resultado observado' };
const RESOLUCION: Record<string, string> = { corregida: 'Revisión documental concluida', retenida: 'Producto retenido', descartada: 'Descartada con fundamento' };
const n = (v: number) => Number(v).toLocaleString('de-DE', { maximumFractionDigits: 2 });

/** Turnos en curso y recientes, marcha declarada, muestras y desviaciones. null = sin permiso de Planta. */
export async function cargarProcesoAnalisis(pedida: string | null): Promise<DatosProceso | null> {
  const { supabase } = await contextoAnalisis(); const nombres = await nombresAnalisis();
  const [p, m, hr, hs, fi] = await Promise.all([
    cargarProceso(supabase), supabase.rpc('ana_marcha'),
    supabase.from('pruebas_rojo_fenol').select('id, turno_id, equipo_id, lote_id, resultado, tomada_en, creado_en, tardio_motivo, temperatura_c, humedad_pct, aspecto, nota, corrige_id, correccion_motivo, registrado_por, equipo:equipos_planta(nombre), lote:lotes_producidos(codigo)').order('creado_en', { ascending: false }).limit(300),
    supabase.from('calidad_seleccion').select('id, turno_id, lote_id, tomada_en, creado_en, tardio_motivo, punto, valores, limites, fuera_limite, evaluacion, nota, corrige_id, correccion_motivo, registrado_por, lote:lotes_producidos(codigo)').order('creado_en', { ascending: false }).limit(300),
    supabase.from('ana_fichas').select('definicion, producto:productos!inner(control_fisico)').eq('estado', 'vigente').eq('producto.control_fisico', true).limit(5),
  ]);
  if (typeof p === 'string') return null;
  const suelta = pedida && !p.abiertas.some((d) => d.id === pedida) ? await cargarDesviacion(supabase, pedida) : null;
  const abiertas = suelta ? [...p.abiertas, suelta] : p.abiertas;
  const contras = await Promise.all(abiertas.map((d) => cargarContramuestras(supabase, d)));
  const rojo = (hr.data ?? []) as unknown as (Omit<MuestraRojo, 'usuario'> & { registrado_por: string | null })[]; const sel = (hs.data ?? []) as unknown as (Omit<MuestraSeleccion, 'usuario'> & { registrado_por: string | null })[];
  const ids = [...rojo, ...sel].map((x) => x.id);
  const [seg, med] = await Promise.all([
    ids.length ? supabase.from('calidad_seguimientos').select('desviacion_id, contramuestra_prueba_id, contramuestra_seleccion_id').or('contramuestra_prueba_id.not.is.null,contramuestra_seleccion_id.not.is.null').order('creado_en', { ascending: false }).limit(300) : Promise.resolve({ data: [] }),
    sel.length ? supabase.from('ana_mediciones').select('seleccion_id, pesos').in('seleccion_id', sel.map((x) => x.id)) : Promise.resolve({ data: [] }),
  ]);
  const contraDe = new Map(((seg.data ?? []) as { desviacion_id: string; contramuestra_prueba_id: string | null; contramuestra_seleccion_id: string | null }[]).map((x) => [x.contramuestra_prueba_id ?? x.contramuestra_seleccion_id!, x.desviacion_id]));
  const pesos = new Map(((med.data ?? []) as { seleccion_id: string; pesos: Record<string, number> | null }[]).map((x) => [x.seleccion_id, x.pesos]));
  const corregidas = new Set([...rojo, ...sel].map((x) => x.corrige_id).filter(Boolean));
  const comun = (x: { tardio_motivo: string | null; nota: string | null; correccion_motivo: string | null }) => [x.nota, x.tardio_motivo && `Tardío · ${x.tardio_motivo}`, x.correccion_motivo && `Corrige una versión anterior · ${x.correccion_motivo}`].filter((t): t is string => !!t);
  const quien = (id: string | null) => (id && nombres[id]) || 'Sin nombre registrado';
  const muestras: Muestra[] = [
    ...rojo.map((x): Muestra => ({ id: x.id, linea: 'harina', equipo: x.equipo?.nombre ?? 'Extrusora sin anotar', equipoId: x.equipo_id, turnoId: x.turno_id, loteId: x.lote_id, lote: x.lote?.codigo ?? null, en: x.tomada_en ?? x.creado_en, toma: !!x.tomada_en, registrada: x.creado_en, resultado: RESULTADO[x.resultado] ?? x.resultado, bien: x.resultado === 'adecuado', quien: quien(x.registrado_por),
      detalle: ['Rojo fenol', x.temperatura_c != null ? `Salida ${n(x.temperatura_c)} °C` : null, x.humedad_pct != null ? `Humedad ${n(x.humedad_pct)} %` : null, x.aspecto, ...comun(x)].filter((t): t is string => !!t), corregida: corregidas.has(x.id), corrige: !!x.corrige_id, contra: contraDe.get(x.id) ?? null, crudo: { resultado: x.resultado, temperatura_c: x.temperatura_c, humedad_pct: x.humedad_pct, nota: x.nota } })),
    ...sel.map((x): Muestra => { const w = pesos.get(x.id); return { id: x.id, linea: 'leche', equipo: x.punto, equipoId: null, turnoId: x.turno_id, loteId: x.lote_id, lote: x.lote?.codigo ?? null, en: x.tomada_en, toma: true, registrada: x.creado_en, resultado: x.evaluacion === 'conforme' ? 'Sin observaciones' : 'Observado', bien: x.evaluacion === 'conforme', quien: quien(x.registrado_por),
      detalle: [w?.total ? `Muestra ${n(w.total)} g` : null, ...(x.limites ?? []).filter((l) => x.valores[l.id] != null).map((l) => `${l.nombre}${w?.[l.id] != null ? ` ${n(w[l.id]!)} g ·` : ''} ${n(x.valores[l.id]!)} ${l.unidad ?? ''}`.trim()), x.fuera_limite.length ? `Fuera de límite: ${x.fuera_limite.join(', ')}` : null, ...comun(x)].filter((t): t is string => !!t), corregida: corregidas.has(x.id), corrige: !!x.corrige_id, contra: contraDe.get(x.id) ?? null, crudo: { resultado: x.evaluacion, temperatura_c: null, humedad_pct: null, nota: x.nota, valores: x.valores } }; }),
  ].sort((a, b) => b.en.localeCompare(a.en));
  const lotes = [...new Set(abiertas.map((d) => d.prueba?.lote_id ?? d.seleccion?.lote_id).filter((x): x is string => !!x))];
  const est = lotes.length ? await supabase.from('lotes_producidos').select('id, estado').in('id', lotes) : { data: [] };
  const estado = new Map(((est.data ?? []) as { id: string; estado: string }[]).map((l) => [l.id, l.estado]));
  const casos = abiertas.map((d: Desviacion, i): Caso => { const o = d.prueba ?? d.seleccion; const c = contras[i]!;
    return { id: d.id, clave: `D-${d.id.slice(0, 4).toUpperCase()}`, linea: d.prueba_id ? 'harina' : 'leche', titulo: d.descripcion, equipo: d.prueba?.equipo?.nombre ?? d.seleccion?.punto ?? 'Sin equipo', equipoId: d.prueba?.equipo_id ?? null, turnoId: o?.turno_id ?? null, punto: d.seleccion?.punto ?? null, lote: o?.lote?.codigo ?? null, loteId: o?.lote_id ?? null, estadoLote: o?.lote_id ? estado.get(o.lote_id) ?? null : null,
      desde: d.prueba?.tomada_en ?? d.seleccion?.tomada_en ?? d.abierta_en, toma: !!(d.prueba ?? d.seleccion)?.tomada_en, abierta: d.abierta_en, acciones: d.seguimientos.filter((s) => s.accion).map((s) => `${s.accion}${s.avisado_a ? ` · Avisado: ${s.avisado_a}` : ''}`),
      contras: [...c.rojo.map((x) => ({ en: x.tomada_en ?? x.creado_en, resultado: RESULTADO[x.resultado] ?? x.resultado, bien: x.resultado === 'adecuado' })), ...c.seleccion.map((x) => ({ en: x.tomada_en, resultado: x.evaluacion === 'conforme' ? 'Sin observaciones' : 'Observado', bien: x.evaluacion === 'conforme' }))],
      medir: d.seleccion ? d.seleccion.limites.filter((l) => !d.seleccion!.fuera_limite.length || d.seleccion!.fuera_limite.includes(l.nombre)).map((l) => ({ id: l.id, nombre: l.nombre, unidad: l.unidad })) : [],
      cerrada: d.cerrada_en ? `${RESOLUCION[d.resolucion ?? ''] ?? d.resolucion} · ${d.resolucion_motivo ?? ''}` : null }; });
  const inter = ((fi.data ?? []) as unknown as { definicion: { parametros: { clave: string; intervalo: number | null }[] } }[]).flatMap((f) => f.definicion.parametros.filter((x) => x.clave === 'seleccion').map((x) => x.intervalo)).find((x) => x != null) ?? null;
  return { turnos: p.estado.turnos, marcha: (m.data ?? []) as Marcha[], muestras, casos, productos: p.productos, frecuencia: inter, autorizado: p.estado.autorizado, ahora: Date.now() };
}
