import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { leerMuestraProducto, nombresUsuarios } from '@/lib/acopioServidor';
import type {
  BoletaLiquidar, CalibreLiquidacion, CalidadMicrolote, Descuento, DescuentoLinea, DescuentoPactado, FormaDescuento, LineaLiquidacion,
  MetodoReclasificacion, Moneda, PrecioCompra, PrecioPactado, ReglasLiquidacion,
} from '@/lib/acopioLiquidacion';
import type { OrigenPlazo } from '@/lib/acopioPagos';

/**
 * Fase 1 · C · Lecturas de los precios de compra, las reglas y las liquidaciones del acopio. Las tablas solo muestran
 * filas a administrador, gerencia y producción con el módulo prendido (acopio_ve_liquidacion() en la base).
 */
type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
const num = (v: number | string | null | undefined) => (v == null ? null : Number(v));

export type ConfiguracionLiquidacion = {
  productoId: string | null; moneda: Moneda; reglas: ReglasLiquidacion; clases: { id: string; codigo: string }[];
  rubros: { rubro: string; nombre: string }[];
  /** Días que puede tener el tipo de cambio de la tabla sin aviso. */
  tipoCambioMaxDias: number;
};

/** Reglas de la liquidación como están ahora. null si no se pueden leer (por ejemplo, sin la migración de la Parte C). */
export async function leerConfiguracionLiquidacion(supabase: Cliente): Promise<ConfiguracionLiquidacion | null> {
  const [{ data: c, error }, { data: descuentos }, { data: limites }] = await Promise.all([
    supabase.from('acopio_configuracion')
      .select('producto_id, reclasificacion_metodo, reclasificacion_tolerancia_pct, conteo_rubro, pendiente_bloquea, liquidacion_moneda, tipo_cambio_max_dias').maybeSingle(),
    supabase.from('acopio_descuentos').select('regla, nombre, rubro, umbral, forma, pct_por_punto, monto_kg, moneda, activo, orden').order('orden'),
    supabase.from('acopio_calibres_liquidacion').select('clase_id, limite_conteo, exento, clase:clases_producto(codigo)'),
  ]);
  if (error || !c) return null;
  const f = c as {
    producto_id: string | null; reclasificacion_metodo: MetodoReclasificacion; reclasificacion_tolerancia_pct: number | string;
    conteo_rubro: string | null; pendiente_bloquea: boolean; liquidacion_moneda: Moneda; tipo_cambio_max_dias: number | null;
  };
  const muestra = f.producto_id ? await leerMuestraProducto(supabase, f.producto_id) : { rubros: [], clases: [] };
  const filasLim = (limites ?? []) as unknown as { clase_id: string; limite_conteo: number | string | null; exento: boolean; clase: { codigo: string } | null }[];
  const lim = new Map(filasLim.map((l) => [l.clase_id, l]));
  const activos = new Set(muestra.clases.map((k) => k.id));
  // Los calibres activos (con o sin límite) y, aparte, los inactivos que tienen fila: su límite vale para el microlote
  // que los declaró, pero no son destino de la reclasificación (como en la base).
  const calibres: CalibreLiquidacion[] = [
    ...muestra.clases.map((k) => ({
      clase_id: k.id, codigo: k.codigo, limite_conteo: num(lim.get(k.id)?.limite_conteo), exento: lim.get(k.id)?.exento === true, activo: true,
    })),
    ...filasLim.filter((l) => !activos.has(l.clase_id)).map((l) => ({
      clase_id: l.clase_id, codigo: l.clase?.codigo ?? '—', limite_conteo: num(l.limite_conteo), exento: l.exento === true, activo: false,
    })),
  ];
  return {
    productoId: f.producto_id,
    moneda: f.liquidacion_moneda,
    clases: muestra.clases.map(({ id, codigo }) => ({ id, codigo })),
    rubros: muestra.rubros.map(({ rubro, nombre }) => ({ rubro, nombre })),
    tipoCambioMaxDias: Number(f.tipo_cambio_max_dias ?? 7),
    reglas: {
      metodo: f.reclasificacion_metodo, tolerancia: Number(f.reclasificacion_tolerancia_pct), conteoRubro: f.conteo_rubro,
      pendienteBloquea: f.pendiente_bloquea !== false,
      descuentos: ((descuentos ?? []) as Descuento[]).map((d) => ({
        ...d, umbral: num(d.umbral), monto_kg: num(d.monto_kg), forma: d.forma ?? 'monto_kg', pct_por_punto: num(d.pct_por_punto),
      })),
      calibres,
    },
  };
}

export type PrecioFila = PrecioCompra & { clase: string | null; motivo: string; creadoPor: string; creadoEn: string; cerradoEn: string | null };

/** Precios de compra del producto que se acopia (todos, con su historia), del más nuevo al más viejo. */
export async function leerPrecios(supabase: Cliente, productoId: string | null): Promise<PrecioFila[]> {
  if (!productoId) return [];
  const { data } = await supabase.from('acopio_precios')
    .select('id, clase_id, moneda, precio_kg, vigente_desde, vigente_hasta, motivo, creado_por, creado_en, cerrado_en, clase:clases_producto(codigo)')
    .eq('producto_id', productoId).order('vigente_desde', { ascending: false });
  const filas = (data ?? []) as unknown as (PrecioCompra & { motivo: string; creado_por: string | null; creado_en: string; cerrado_en: string | null; clase: { codigo: string } | null })[];
  const nombres = await nombresUsuarios(supabase, filas.map((p) => p.creado_por));
  return filas.map((p) => ({
    id: p.id, clase_id: p.clase_id, moneda: p.moneda, precio_kg: Number(p.precio_kg), vigente_desde: p.vigente_desde, vigente_hasta: p.vigente_hasta,
    clase: p.clase?.codigo ?? null, motivo: p.motivo, creadoPor: (p.creado_por && nombres.get(p.creado_por)) || '—', creadoEn: p.creado_en,
    cerradoEn: p.cerrado_en,
  }));
}

export type DescuentoPactadoFila = DescuentoPactado & {
  proveedor_id: string; productor: string; codigo: string; motivo: string; creadoPor: string; creadoEn: string; cerradoEn: string | null;
};
const aPactado = (p: Record<string, unknown>): DescuentoPactado => ({
  id: String(p.id), regla: String(p.regla), activo: p.activo === true, forma: (p.forma as FormaDescuento | null) ?? null,
  umbral: num(p.umbral as number | string | null), pct_por_punto: num(p.pct_por_punto as number | string | null),
  monto_kg: num(p.monto_kg as number | string | null), moneda: (p.moneda as Moneda | null) ?? null,
  vigente_desde: String(p.vigente_desde), vigente_hasta: (p.vigente_hasta as string | null) ?? null,
});
const COLUMNAS_PACTADO = 'id, proveedor_id, regla, activo, forma, umbral, pct_por_punto, monto_kg, moneda, vigente_desde, vigente_hasta';

/** Descuentos pactados con productores (todos, con su historia), de los más nuevos a los más viejos. [] si no se pueden leer. */
export async function leerDescuentosPactados(supabase: Cliente, limite = 300): Promise<DescuentoPactadoFila[]> {
  const { data, error } = await supabase.from('acopio_descuentos_pactados')
    .select(`${COLUMNAS_PACTADO}, motivo, creado_por, creado_en, cerrado_en, productor:proveedores(nombre, codigo)`)
    .order('vigente_desde', { ascending: false }).limit(limite);
  if (error) return [];
  const filas = (data ?? []) as unknown as (Record<string, unknown> & {
    proveedor_id: string; motivo: string; creado_por: string | null; creado_en: string; cerrado_en: string | null; productor: { nombre: string; codigo: string } | null;
  })[];
  const nombres = await nombresUsuarios(supabase, filas.map((p) => p.creado_por));
  return filas.map((p) => ({
    ...aPactado(p), proveedor_id: p.proveedor_id, productor: p.productor?.nombre ?? '—', codigo: p.productor?.codigo ?? '', motivo: p.motivo,
    creadoPor: (p.creado_por && nombres.get(p.creado_por)) || '—', creadoEn: p.creado_en, cerradoEn: p.cerrado_en,
  }));
}

export type CambioLiquidacion = {
  id: number; tipo: string; referencia: string | null; antes: Record<string, unknown> | null; despues: Record<string, unknown>; motivo: string; usuario: string; en: string;
};
export async function leerCambiosLiquidacion(supabase: Cliente, limite = 15): Promise<CambioLiquidacion[]> {
  const { data } = await supabase.from('acopio_liquidacion_cambios').select('id, tipo, referencia, antes, despues, motivo, usuario, en')
    .order('en', { ascending: false }).limit(limite);
  const filas = (data ?? []) as (Omit<CambioLiquidacion, 'usuario'> & { usuario: string | null })[];
  const nombres = await nombresUsuarios(supabase, filas.map((c) => c.usuario));
  return filas.map((c) => ({ ...c, usuario: (c.usuario && nombres.get(c.usuario)) || '—' }));
}

export type AlertaLiquidacion = {
  id: number; texto: string; estadoLiquidacion: string; en: string;
  resuelta: { nombre: string; en: string; motivo: string } | null;
};
export type LiquidacionDetalle = {
  id: string; numero: number; fecha: string; estado: string; moneda: Moneda; tipo_cambio: number; tipo_cambio_fuente: string;
  /** Fecha del tipo de cambio de la tabla (fuente tipos_cambio). */
  tipo_cambio_fecha: string | null;
  /** Motivo del tipo de cambio escrito a mano. */
  tipo_cambio_motivo: string | null;
  /** Tipo de cambio oficial (de la tabla) a la fecha de la liquidación, para comparar con el escrito a mano. */
  tipo_cambio_oficial: number | null; tipo_cambio_oficial_fecha: string | null;
  /** Aviso de tipo de cambio viejo (más días que el máximo de la configuración). */
  tipo_cambio_aviso: string | null;
  /** Avisos de microlotes que cambiaron después de enviar a revisión o de aprobar (abiertos primero). */
  alertas: AlertaLiquidacion[];
  /** Quien aprobó también la preparó, recalculó o envió (solo el administrador puede). */
  sinSeparacion: boolean;
  total: number; total_kg: number; total_otra_moneda: number; observaciones: string | null; reglas: Record<string, unknown>;
  productor: { id: string; nombre: string; codigo: string; documento: string | null; zona: string | null; municipio: string | null };
  preparado: { id: string | null; nombre: string; en: string }; calculado: { id: string | null; nombre: string; en: string };
  enviado: { id: string | null; nombre: string; en: string } | null; aprobado: { nombre: string; en: string } | null;
  anulada: { nombre: string; en: string; motivo: string; estadoAntes: string | null } | null;
  lineas: (LineaLiquidacion & { orden: number; activa: boolean })[];
  boletas: { id: string; numero: number; fecha: string; neto_kg: number }[];
  eventos: { id: number; evento: string; estado: string; motivo: string | null; usuario: string; en: string; detalle: Record<string, unknown> }[];
  /** Plazo de pago de la liquidación (20271211000100; undefined si la base todavía no lo tiene). dias null = sin plazo. */
  plazo?: { dias: number | null; origen: OrigenPlazo; motivo: string | null };
};

/** Una liquidación con sus líneas (el cálculo guardado), sus boletas y su historia. null si no existe o no se ve. */
export async function leerLiquidacion(supabase: Cliente, id: string): Promise<LiquidacionDetalle | null> {
  if (!/^[0-9a-f-]{36}$/i.test(id)) return null;
  const { data } = await supabase.from('liquidaciones_acopio')
    .select(`id, numero, fecha, estado, moneda, tipo_cambio, tipo_cambio_fuente, tipo_cambio_fecha, tipo_cambio_motivo, tipo_cambio_oficial,
      tipo_cambio_oficial_fecha, tipo_cambio_aviso, total, total_kg, total_otra_moneda, observaciones, reglas,
      preparado_por, preparado_en, calculado_por, calculado_en, enviado_por, enviado_en, aprobado_por, aprobado_en, anulada_por, anulada_en,
      anulada_motivo, estado_al_anular, productor:proveedores(id, nombre, codigo, documento, zona, municipio)`)
    .eq('id', id).maybeSingle();
  if (!data) return null;
  const l = data as unknown as Record<string, unknown> & {
    preparado_por: string | null; calculado_por: string | null; enviado_por: string | null; aprobado_por: string | null; anulada_por: string | null;
    productor: LiquidacionDetalle['productor'];
  };
  const [{ data: lineas }, { data: eventos }, { data: alertas }, { data: plazo, error: errorPlazo }] = await Promise.all([
    supabase.from('lineas_liquidacion_acopio').select('orden, activa, calculo').eq('liquidacion_id', id).order('orden'),
    supabase.from('liquidaciones_acopio_eventos').select('id, evento, estado, motivo, detalle, usuario, en').eq('liquidacion_id', id).order('id'),
    supabase.from('liquidaciones_acopio_alertas').select('id, texto, estado_liquidacion, en, resuelta_en, resuelta_por, resuelta_motivo')
      .eq('liquidacion_id', id).order('id'),
    // Aparte: sin la migración del plazo pactado, la liquidación se sigue viendo (sin plazo).
    supabase.from('liquidaciones_acopio').select('pago_plazo_dias, pago_plazo_origen, pago_plazo_motivo').eq('id', id).maybeSingle(),
  ]);
  const pl = plazo as { pago_plazo_dias: number | null; pago_plazo_origen: OrigenPlazo; pago_plazo_motivo: string | null } | null;
  const evs = (eventos ?? []) as { id: number; evento: string; estado: string; motivo: string | null; detalle: Record<string, unknown>; usuario: string | null; en: string }[];
  const als = (alertas ?? []) as { id: number; texto: string; estado_liquidacion: string; en: string; resuelta_en: string | null; resuelta_por: string | null; resuelta_motivo: string | null }[];
  const nombres = await nombresUsuarios(supabase, [l.preparado_por, l.calculado_por, l.enviado_por, l.aprobado_por, l.anulada_por,
    ...evs.map((e) => e.usuario), ...als.map((a) => a.resuelta_por)]);
  const nombre = (u: string | null) => (u && nombres.get(u)) || '—';
  const filas = ((lineas ?? []) as { orden: number; activa: boolean; calculo: Record<string, unknown> }[]).map((x) => aLinea(x.calculo, x.orden, x.activa));
  const idsBoletas = [...new Set(filas.map((x) => x.boleta_id))];
  const { data: boletas } = idsBoletas.length
    ? await supabase.from('boletas_acopio').select('id, numero, fecha, neto_kg').in('id', idsBoletas).order('numero')
    : { data: [] };
  return {
    id: String(l.id), numero: Number(l.numero), fecha: String(l.fecha), estado: String(l.estado), moneda: l.moneda as Moneda,
    tipo_cambio: Number(l.tipo_cambio), tipo_cambio_fuente: String(l.tipo_cambio_fuente),
    tipo_cambio_fecha: (l.tipo_cambio_fecha as string | null) ?? null, tipo_cambio_motivo: (l.tipo_cambio_motivo as string | null) ?? null,
    tipo_cambio_oficial: num(l.tipo_cambio_oficial as number | string | null), tipo_cambio_oficial_fecha: (l.tipo_cambio_oficial_fecha as string | null) ?? null,
    tipo_cambio_aviso: (l.tipo_cambio_aviso as string | null) ?? null,
    alertas: als.map((a) => ({
      id: a.id, texto: a.texto, estadoLiquidacion: a.estado_liquidacion, en: a.en,
      resuelta: a.resuelta_en ? { nombre: nombre(a.resuelta_por), en: a.resuelta_en, motivo: a.resuelta_motivo ?? '' } : null,
    })).sort((a, b) => Number(a.resuelta != null) - Number(b.resuelta != null) || a.id - b.id),
    sinSeparacion: evs.some((e) => e.evento === 'aprobada' && e.detalle?.sin_separacion === true),
    total: Number(l.total), total_kg: Number(l.total_kg),
    total_otra_moneda: Number(l.total_otra_moneda), observaciones: (l.observaciones as string | null) ?? null, reglas: (l.reglas ?? {}) as Record<string, unknown>,
    productor: l.productor,
    preparado: { id: l.preparado_por, nombre: nombre(l.preparado_por), en: String(l.preparado_en) },
    calculado: { id: l.calculado_por, nombre: nombre(l.calculado_por), en: String(l.calculado_en) },
    enviado: l.enviado_en ? { id: l.enviado_por, nombre: nombre(l.enviado_por), en: String(l.enviado_en) } : null,
    aprobado: l.aprobado_en ? { nombre: nombre(l.aprobado_por), en: String(l.aprobado_en) } : null,
    anulada: l.anulada_en ? { nombre: nombre(l.anulada_por), en: String(l.anulada_en), motivo: String(l.anulada_motivo ?? ''), estadoAntes: (l.estado_al_anular as string | null) ?? null } : null,
    lineas: filas,
    boletas: ((boletas ?? []) as { id: string; numero: number; fecha: string; neto_kg: number | string }[]).map((b) => ({ ...b, neto_kg: Number(b.neto_kg) })),
    eventos: evs.map((e) => ({ ...e, usuario: nombre(e.usuario) })),
    plazo: !errorPlazo && pl ? { dias: pl.pago_plazo_dias == null ? null : Number(pl.pago_plazo_dias), origen: pl.pago_plazo_origen, motivo: pl.pago_plazo_motivo } : undefined,
  };
}

/** Línea guardada (el cálculo en jsonb) con números de verdad. */
function aLinea(c: Record<string, unknown>, orden: number, activa: boolean): LineaLiquidacion & { orden: number; activa: boolean } {
  const n = (v: unknown) => Number(v ?? 0);
  return {
    orden, activa,
    microlote_id: String(c.microlote_id), codigo: String(c.codigo), boleta_id: String(c.boleta_id), boleta_numero: n(c.boleta_numero), kg: n(c.kg),
    estado: String(c.estado), clase_declarada: (c.clase_declarada as string | null) ?? null, clase_liquidada: (c.clase_liquidada as string | null) ?? null,
    reclasificacion: c.reclasificacion as LineaLiquidacion['reclasificacion'],
    tramos: ((c.tramos ?? []) as LineaLiquidacion['tramos']).map((t) => ({ ...t, precio_id: t.precio_id ?? null, pactado: t.pactado === true, kg: n(t.kg), precio_kg: n(t.precio_kg) })),
    descuentos: ((c.descuentos ?? []) as Partial<DescuentoLinea>[]).map(aDescuentoLinea),
    importe_bruto: n(c.importe_bruto), importe: n(c.importe), notas: (c.notas ?? []) as string[],
    regla_calibre: (c.regla_calibre ?? null) as Record<string, unknown> | null,
    // Las líneas calculadas antes de 20271209000100 no traen los kg descontados: todo se pagaba por kg.
    pct_descontado: n(c.pct_descontado), kg_descontados: n(c.kg_descontados),
    kg_pagados: c.kg_pagados == null ? (c.estado === 'rechazado' ? 0 : n(c.kg)) : n(c.kg_pagados),
  };
}

/** Un descuento guardado en una línea (también los de antes de 20271209000100, sin forma ni origen). */
export function aDescuentoLinea(d: Partial<DescuentoLinea>): DescuentoLinea {
  const nn = (v: unknown) => (v == null ? null : Number(v));
  return {
    regla: String(d.regla ?? ''), nombre: String(d.nombre ?? ''), rubro: d.rubro ?? null, valor: nn(d.valor), umbral: nn(d.umbral),
    forma: d.exento ? null : (d.forma ?? 'monto_kg'), pct_por_punto: nn(d.pct_por_punto), monto_kg: nn(d.monto_kg), moneda: d.moneda ?? null,
    aplica: d.aplica === true, exento: d.exento === true, pct_aplicado: Number(d.pct_aplicado ?? 0), kg_descontados: Number(d.kg_descontados ?? 0),
    origen: d.origen === 'pactado' ? 'pactado' : 'general', pactado_id: d.pactado_id ?? null,
  };
}

/**
 * Boletas de un productor que se pueden liquidar (sin anular, más nuevas primero), con sus microlotes sin anular, la
 * calidad que manda para cada uno (su análisis vigente o el de la boleta) y la liquidación sin anular en la que ya está
 * (sin contar p_excluir, la que se recalcula). Para la vista previa del panel; la base vuelve a revisar todo.
 */
export async function leerBoletasParaLiquidar(supabase: Cliente, proveedorId: string, excluir: string | null): Promise<(BoletaLiquidar & { fecha: string })[]> {
  const { data: boletas } = await supabase.from('boletas_acopio').select('id, numero, fecha, neto_kg')
    .eq('proveedor_id', proveedorId).is('anulada_en', null).order('numero', { ascending: false }).limit(200);
  const bs = (boletas ?? []) as { id: string; numero: number; fecha: string; neto_kg: number | string }[];
  if (bs.length === 0) return [];
  const ids = bs.map((b) => b.id);
  const [{ data: mls }, { data: analisis }, { data: pactados }] = await Promise.all([
    supabase.from('microlotes_acopio').select('id, codigo, boleta_id, numero, kg, estado, clase_id, clase:clases_producto(codigo)')
      .in('boleta_id', ids).neq('estado', 'anulado').order('numero'),
    supabase.from('analisis_calidad_acopio')
      .select('boleta_id, microlote_id, valores:valores_calidad_acopio(rubro, valor), calibres:calibres_calidad_acopio(clase_id, codigo, pct, orden)')
      .in('boleta_id', ids).is('reemplazado_en', null),
    supabase.from('acopio_precios_pactados').select('boleta_id, precio_kg, moneda, motivo').in('boleta_id', ids),
  ]);
  // Descuentos pactados del productor (sin la migración 20271209000100 no hay: se usan las reglas generales).
  const { data: dps } = await supabase.from('acopio_descuentos_pactados').select(COLUMNAS_PACTADO).eq('proveedor_id', proveedorId);
  const descuentosPactados = ((dps ?? []) as Record<string, unknown>[]).map(aPactado);
  const pacto = new Map(((pactados ?? []) as { boleta_id: string; precio_kg: number | string; moneda: Moneda; motivo: string }[])
    .map((p) => [p.boleta_id, { precio_kg: Number(p.precio_kg), moneda: p.moneda, motivo: p.motivo } satisfies PrecioPactado]));
  const microlotes = (mls ?? []) as unknown as { id: string; codigo: string; boleta_id: string; numero: number; kg: number | string; estado: string; clase_id: string | null; clase: { codigo: string } | null }[];
  const { data: lineas } = microlotes.length
    ? await supabase.from('lineas_liquidacion_acopio').select('microlote_id, liquidacion_id, liquidacion:liquidaciones_acopio(numero, estado)')
      .in('microlote_id', microlotes.map((m) => m.id)).eq('activa', true)
    : { data: [] };
  const enOtra = new Map(((lineas ?? []) as unknown as { microlote_id: string; liquidacion_id: string; liquidacion: { numero: number; estado: string } | null }[])
    .filter((x) => x.liquidacion_id !== excluir && x.liquidacion).map((x) => [x.microlote_id, x.liquidacion!]));
  type FilaA = { boleta_id: string; microlote_id: string | null; valores: { rubro: string; valor: number | string }[] | null; calibres: { clase_id: string; codigo: string; pct: number | string; orden: number }[] | null };
  const aCalidad = (a: FilaA | undefined, origen: 'microlote' | 'boleta'): CalidadMicrolote => a ? {
    origen,
    valores: Object.fromEntries((a.valores ?? []).map((v) => [v.rubro, Number(v.valor)])),
    calibres: [...(a.calibres ?? [])].sort((x, y) => x.orden - y.orden || (x.codigo < y.codigo ? -1 : 1)).map((k) => ({ clase_id: k.clase_id, codigo: k.codigo, pct: Number(k.pct) })),
  } : null;
  const as = (analisis ?? []) as unknown as FilaA[];
  return bs.map((b) => ({
    id: b.id, numero: b.numero, fecha: b.fecha, neto_kg: Number(b.neto_kg),
    microlotes: microlotes.filter((m) => m.boleta_id === b.id).map((m) => {
      const propio = as.find((a) => a.microlote_id === m.id);
      const deBoleta = as.find((a) => a.boleta_id === b.id && a.microlote_id === null);
      return {
        id: m.id, codigo: m.codigo, kg: Number(m.kg), estado: m.estado, clase_id: m.clase_id, clase: m.clase?.codigo ?? null,
        boleta_id: b.id, boleta_numero: b.numero, fecha: b.fecha,
        calidad: propio ? aCalidad(propio, 'microlote') : aCalidad(deBoleta, 'boleta'),
        pactado: pacto.get(b.id) ?? null,
        descuentosPactados,
        liquidacion: enOtra.get(m.id) ?? null,
      };
    }),
  }));
}

/** Tipo de cambio de hoy (o el último anterior) de la tabla de tipos de cambio, con su fecha, o null. */
export async function tipoCambioDelDia(supabase: Cliente, hoy: string): Promise<{ valor: number; fecha: string } | null> {
  const { data } = await supabase.from('tipos_cambio').select('bs_por_usd, fecha').lte('fecha', hoy).order('fecha', { ascending: false }).limit(1).maybeSingle();
  const f = data as { bs_por_usd: number | string; fecha: string } | null;
  return f ? { valor: Number(f.bs_por_usd), fecha: String(f.fecha).slice(0, 10) } : null;
}

/**
 * Precio pactado de una boleta (para su página): null si no tiene, undefined si no se puede leer (sin la migración de
 * la Parte C o sin permiso de ver liquidaciones).
 */
export async function leerPrecioPactado(supabase: Cliente, boletaId: string): Promise<(PrecioPactado & { pactadoPor: string; pactadoEn: string }) | null | undefined> {
  const { data, error } = await supabase.from('acopio_precios_pactados').select('precio_kg, moneda, motivo, pactado_por, pactado_en').eq('boleta_id', boletaId).maybeSingle();
  if (error) return undefined;
  if (!data) return null;
  const p = data as { precio_kg: number | string; moneda: Moneda; motivo: string; pactado_por: string | null; pactado_en: string };
  const nombres = await nombresUsuarios(supabase, [p.pactado_por]);
  return { precio_kg: Number(p.precio_kg), moneda: p.moneda, motivo: p.motivo, pactadoPor: (p.pactado_por && nombres.get(p.pactado_por)) || '—', pactadoEn: p.pactado_en };
}
