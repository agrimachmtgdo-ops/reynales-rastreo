import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { Parametro } from '@/lib/calidad';
import { COLUMNAS_FICHA, type FichaEspecificacion } from '@/lib/fichas';
import { armarCoa, type AnalisisCoa, type DatosHojaCoa } from '@/lib/coa';
import { composicionCoa } from '@/lib/composicion';

export type { DatosHojaCoa };

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;


/** Todo lo del certificado de análisis de un lote, o null si el lote no existe. */
export async function cargarCoa(supabase: Cliente, loteId: string): Promise<DatosHojaCoa | null> {
  const { data: lote } = await supabase.from('lotes_producidos')
    .select('id, codigo, fecha_produccion, vence, presentacion, estado, unidades_producidas, kg_producidos, producto:productos(id, nombre, partida_arancelaria, producto_base_id, muestreo_tres_etapas, clase_tamano)')
    .eq('id', loteId).maybeSingle();
  if (!lote) return null;
  const l = lote as unknown as DatosHojaCoa['lote'] & {
    producto: { id: string; nombre: string; partida_arancelaria: string | null; producto_base_id: string | null; muestreo_tres_etapas: boolean; clase_tamano: string | null } | null;
  };
  if (!l.producto) return null;
  // Las variantes (C-1, C-2…) usan la plantilla de su producto base.
  const { data: base } = l.producto.producto_base_id
    ? await supabase.from('productos').select('id, muestreo_tres_etapas').eq('id', l.producto.producto_base_id).maybeSingle()
    : { data: null };
  const plantillaId = base?.id ?? l.producto.id;
  const muestreoEtapas = Boolean(base ? base.muestreo_tres_etapas : l.producto.muestreo_tres_etapas);

  const [{ data: parametros }, { data: analisis }, { data: cambios }, { data: numero }, { data: fichas }, { data: exportador }] = await Promise.all([
    supabase.from('parametros_analisis').select('*').eq('producto_id', plantillaId),
    supabase.from('analisis_lote').select('*').eq('lote_id', loteId),
    supabase.from('cambios_estado_lote').select('creado_en, motivo, estado_nuevo, usuario:usuarios!cambios_estado_lote_registrado_por_fkey(nombre)')
      .eq('lote_id', loteId).eq('estado_nuevo', 'liberado').order('creado_en', { ascending: false }).limit(1),
    supabase.from('coa_lotes').select('numero, emitido_en').eq('lote_id', loteId).maybeSingle(),
    supabase.from('fichas_especificacion').select(COLUMNAS_FICHA).in('producto_id', [l.producto.id, plantillaId]).eq('vigente', true),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
  ]);
  // Sacos envasados desde silo sin análisis propio: el certificado lleva los análisis de su lote de silo.
  let listaAnalisis = (analisis ?? []) as AnalisisCoa[];
  if (!listaAnalisis.length && l.presentacion !== 'granel') {
    const { data: origenes } = await supabase.rpc('origenes_silo_lote', { p_lote: loteId });
    const ids = ((origenes ?? []) as { id: string }[]).map((o) => o.id);
    if (ids.length) {
      const { data: delSilo } = await supabase.from('analisis_lote')
        .select('*').in('lote_id', ids);
      listaAnalisis = (delSilo ?? []) as AnalisisCoa[];
    }
  }
  // La ficha del producto del lote; si no tiene, la del producto base.
  const listaFichas = (fichas ?? []) as FichaEspecificacion[];
  const ficha = listaFichas.find((f) => f.producto_id === l.producto!.id) ?? listaFichas[0] ?? null;
  const ultima = (cambios ?? [])[0] as unknown as { creado_en: string; motivo: string | null; usuario: { nombre: string } | null } | undefined;
  const liberado = l.estado === 'liberado';
  const liberacion = liberado && ultima ? { creado_en: ultima.creado_en, motivo: ultima.motivo, usuario: ultima.usuario?.nombre ?? null } : null;

  const datos: DatosHojaCoa = {
    numero: liberado ? ((numero as { numero: string } | null)?.numero ?? null) : null,
    emitidoEn: (numero as { emitido_en: string } | null)?.emitido_en ?? null,
    lote: l,
    producto: { nombre: l.producto.nombre, partida_arancelaria: l.producto.partida_arancelaria, clase_tamano: l.producto.clase_tamano },
    ficha: ficha ? { codigo: ficha.codigo, version: ficha.version, norma: ficha.norma, descripcion: ficha.descripcion } : null,
    liberacion,
    exportador: (exportador ?? {}) as Record<string, string>,
    coa: armarCoa({
      parametros: (parametros ?? []) as Parametro[],
      analisis: listaAnalisis,
      muestreoEtapas,
      liberado,
      motivoLiberacion: liberacion?.motivo ?? null,
      composicion: composicionCoa((parametros ?? []) as Parametro[], listaAnalisis, l.producto.clase_tamano),
    }),
  };
  return congelar(supabase, loteId, datos);
}

/** Mismo contenido aunque el orden de las claves cambie (la base guarda el JSON con otro orden). */
function estable(x: unknown): unknown {
  if (Array.isArray(x)) return x.map(estable);
  if (x && typeof x === 'object') {
    return Object.fromEntries(Object.keys(x as Record<string, unknown>).sort().map((k) => [k, estable((x as Record<string, unknown>)[k])]));
  }
  return x;
}
const igual = (a: unknown, b: unknown) => JSON.stringify(estable(JSON.parse(JSON.stringify(a)))) === JSON.stringify(estable(JSON.parse(JSON.stringify(b))));

/** Un certificado guardado antes del módulo de Calidad no trae lo pendiente: no cuenta como un cambio de los análisis. */
function comoGuardado(datos: DatosHojaCoa, guardado: DatosHojaCoa): DatosHojaCoa {
  if (guardado.coa.pendientes) return datos;
  const { pendientes: _p, externoNoExigido: _e, ...coa } = datos.coa;
  return { ...datos, coa: { ...coa, conforme: guardado.coa.conforme, laboratorio: coa.laboratorio ?? guardado.coa.laboratorio } };
}

/**
 * Producción fase 3 (control «Certificado congelado»): el certificado de un lote liberado queda guardado tal como se
 * emitió la primera vez que se abre. Si después cambian los análisis, se muestra lo guardado y la página lo avisa.
 * Con el control apagado, o sin la migración 20280212000100, se arma al momento como antes.
 */
async function congelar(supabase: Cliente, loteId: string, datos: DatosHojaCoa): Promise<DatosHojaCoa> {
  if (!datos.numero) return datos;
  const { data, error } = await supabase.rpc('congelar_coa', { p_lote: loteId, p_contenido: datos });
  if (error) return datos;
  const r = data as { estado?: string; contenido?: DatosHojaCoa; congelado_en?: string } | null;
  if (r?.estado !== 'congelado' || !r.contenido) return datos;
  return { ...r.contenido, congeladoEn: r.congelado_en ?? null, cambiosPosteriores: !igual(r.contenido, comoGuardado(datos, r.contenido)) };
}
