import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import type { Parametro } from '@/lib/calidad';
import { COLUMNAS_FICHA, type FichaEspecificacion } from '@/lib/fichas';
import { armarCoa, type AnalisisCoa, type Coa } from '@/lib/coa';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;

export interface DatosHojaCoa {
  numero: string | null;
  emitidoEn: string | null;
  lote: {
    id: string; codigo: string; fecha_produccion: string; vence: string | null; presentacion: string; estado: string;
    unidades_producidas: number | null; kg_producidos: number;
  };
  producto: { nombre: string; partida_arancelaria: string | null };
  ficha: Pick<FichaEspecificacion, 'codigo' | 'version' | 'norma' | 'descripcion'> | null;
  liberacion: { creado_en: string; motivo: string | null; usuario: string | null } | null;
  exportador: Record<string, string>;
  coa: Coa;
}

/** Todo lo del certificado de análisis de un lote, o null si el lote no existe. */
export async function cargarCoa(supabase: Cliente, loteId: string): Promise<DatosHojaCoa | null> {
  const { data: lote } = await supabase.from('lotes_producidos')
    .select('id, codigo, fecha_produccion, vence, presentacion, estado, unidades_producidas, kg_producidos, producto:productos(id, nombre, partida_arancelaria, producto_base_id, muestreo_tres_etapas)')
    .eq('id', loteId).maybeSingle();
  if (!lote) return null;
  const l = lote as unknown as DatosHojaCoa['lote'] & {
    producto: { id: string; nombre: string; partida_arancelaria: string | null; producto_base_id: string | null; muestreo_tres_etapas: boolean } | null;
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
    supabase.from('analisis_lote').select('tipo, etapa, laboratorio, numero_informe, fecha_muestra, valores, creado_en').eq('lote_id', loteId),
    supabase.from('cambios_estado_lote').select('creado_en, motivo, estado_nuevo, usuario:usuarios!cambios_estado_lote_registrado_por_fkey(nombre)')
      .eq('lote_id', loteId).eq('estado_nuevo', 'liberado').order('creado_en', { ascending: false }).limit(1),
    supabase.from('coa_lotes').select('numero, emitido_en').eq('lote_id', loteId).maybeSingle(),
    supabase.from('fichas_especificacion').select(COLUMNAS_FICHA).in('producto_id', [l.producto.id, plantillaId]).eq('vigente', true),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
  ]);
  // La ficha del producto del lote; si no tiene, la del producto base.
  const listaFichas = (fichas ?? []) as FichaEspecificacion[];
  const ficha = listaFichas.find((f) => f.producto_id === l.producto!.id) ?? listaFichas[0] ?? null;
  const ultima = (cambios ?? [])[0] as unknown as { creado_en: string; motivo: string | null; usuario: { nombre: string } | null } | undefined;
  const liberado = l.estado === 'liberado';
  const liberacion = liberado && ultima ? { creado_en: ultima.creado_en, motivo: ultima.motivo, usuario: ultima.usuario?.nombre ?? null } : null;

  return {
    numero: liberado ? ((numero as { numero: string } | null)?.numero ?? null) : null,
    emitidoEn: (numero as { emitido_en: string } | null)?.emitido_en ?? null,
    lote: l,
    producto: { nombre: l.producto.nombre, partida_arancelaria: l.producto.partida_arancelaria },
    ficha: ficha ? { codigo: ficha.codigo, version: ficha.version, norma: ficha.norma, descripcion: ficha.descripcion } : null,
    liberacion,
    exportador: (exportador ?? {}) as Record<string, string>,
    coa: armarCoa({
      parametros: (parametros ?? []) as Parametro[],
      analisis: (analisis ?? []) as AnalisisCoa[],
      muestreoEtapas,
      liberado,
      motivoLiberacion: liberacion?.motivo ?? null,
    }),
  };
}
