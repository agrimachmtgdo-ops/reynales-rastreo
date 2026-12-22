'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { COMPONENTES_COSTO, nombreMes } from '@/lib/costoCierre';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Etapa 2B · Costo de cierre: cargar (administración), conciliar (otra persona de administración) y aprobar (gerencia). */

const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
  : mensajeError(m));
const refrescar = () => {
  revalidatePath('/precios/costo-cierre');
  revalidatePath('/precios');
};
/** Acepta «395», «395,50» o «1.395,50». Vacío = null. */
const numero = (v: unknown): number | null => {
  if (typeof v !== 'string' || v.trim() === '') return null;
  const t = v.trim().replace(/\s/g, '');
  const n = Number(t.includes(',') ? t.replace(/\./g, '').replace(',', '.') : t);
  return Number.isFinite(n) ? n : NaN;
};

/** Datos del mes para la carga: turnos aprobados y cortes quincenales de las líneas del producto. */
export interface DatosMes {
  turnos: number;
  cortes: number;
  cortesKg: number | null;
  envasadoKg: number;
  consumoKg: number;
  mermaKg: number;
  horasEfectivas: number;
  kwh: number | null;
  medidores: number;
  lineas: { nombre: string; registro_produccion: string }[];
}

export async function leerDatosMes(producto: string, lugar: string, mes: string): Promise<{ ok: true; datos: DatosMes } | { ok: false; mensaje: string }> {
  if (!producto || !lugar || !/^\d{4}-\d{2}$/.test(mes)) return { ok: false, mensaje: 'Elija producto, planta y mes.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('datos_mes_costo', { p_producto: producto, p_lugar: lugar, p_mes: `${mes}-01` });
  if (error) return { ok: false, mensaje: amable(error.message) };
  const d = (data ?? {}) as Record<string, unknown>;
  const n = (k: string) => Number(d[k] ?? 0) || 0;
  return {
    ok: true,
    datos: {
      turnos: n('turnos_aprobados'),
      cortes: Array.isArray(d.cortes) ? d.cortes.length : 0,
      cortesKg: d.cortes_kg == null ? null : Number(d.cortes_kg),
      envasadoKg: n('envasado_kg'),
      consumoKg: n('consumo_kg'),
      mermaKg: n('merma_kg'),
      horasEfectivas: n('horas_efectivas'),
      kwh: d.kwh == null ? null : Number(d.kwh),
      medidores: Array.isArray(d.energia) ? d.energia.length : 0,
      lineas: (Array.isArray(d.lineas) ? d.lineas : []) as DatosMes['lineas'],
    },
  };
}

/** Administración Financiera carga el costo del mes (o corrige su borrador o una versión devuelta). */
export async function cargarCosto(_: Resultado | null, f: FormData): Promise<Resultado> {
  const producto = String(f.get('producto') ?? '');
  const lugar = String(f.get('lugar') ?? '');
  const mes = String(f.get('mes') ?? '');
  if (!producto) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto', errorCampo: 'Dato obligatorio.' };
  if (!lugar) return { ok: false, mensaje: 'Elija la planta.', campo: 'lugar', errorCampo: 'Dato obligatorio.' };
  if (!/^\d{4}-\d{2}$/.test(mes)) return { ok: false, mensaje: 'Elija el mes.', campo: 'mes', errorCampo: 'Dato obligatorio.' };
  const valores: Record<string, number> = {};
  for (const [k, nombre] of COMPONENTES_COSTO) {
    const v = numero(f.get(k));
    if (v != null && (Number.isNaN(v) || v < 0)) return { ok: false, mensaje: `${nombre}: anote un número de 0 o más.`, campo: k, errorCampo: 'Número de 0 o más.' };
    valores[k] = v ?? 0;
  }
  if (Object.values(valores).reduce((s, x) => s + x, 0) <= 0) return { ok: false, mensaje: 'El costo por tonelada debe ser mayor que cero.', campo: 'materia_prima', errorCampo: 'Anote al menos un componente.' };
  const toneladas = numero(f.get('toneladas'));
  if (toneladas != null && (Number.isNaN(toneladas) || toneladas < 0)) return { ok: false, mensaje: 'Las toneladas deben ser un número de 0 o más.', campo: 'toneladas', errorCampo: 'Número de 0 o más.' };
  const tc = numero(f.get('tipo_cambio'));
  if (tc != null && (Number.isNaN(tc) || tc <= 0)) return { ok: false, mensaje: 'El tipo de cambio debe ser mayor que cero.', campo: 'tipo_cambio', errorCampo: 'Mayor que cero.' };
  const nota = String(f.get('nota') ?? '').trim();
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cargar_costo_cierre', {
    p_mes: `${mes}-01`, p_lugar: lugar, p_producto: producto,
    p_materia_prima: valores.materia_prima, p_energia: valores.energia, p_mano_obra: valores.mano_obra, p_envases: valores.envases,
    p_mantenimiento_depreciacion: valores.mantenimiento_depreciacion, p_otros: valores.otros,
    p_toneladas: toneladas, p_tipo_cambio: tc, p_nota: nota || null,
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: 'Costo guardado. Ahora lo concilia otra persona de administración.' };
}

/** Contabilidad concilia o devuelve (con comentario). */
export async function conciliarCosto(id: string, ok: boolean, comentario: string): Promise<Resultado> {
  const c = comentario.trim();
  if (!ok && c.length < 3) return { ok: false, mensaje: 'Escriba por qué lo devuelve.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('conciliar_costo_cierre', { p_id: id, p_ok: ok, p_comentario: c || null });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: ok ? 'Costo conciliado. Ahora lo aprueba gerencia.' : 'Costo devuelto con su comentario.' };
}

/**
 * Gerencia aprueba o devuelve. Al aprobar puede fijar un piso FCA nuevo en la planta (desde hoy, con la misma lista):
 * el piso no cambia sin esta acción.
 */
export async function aprobarCosto(id: string, ok: boolean, comentario: string, pisoNuevo: string): Promise<Resultado> {
  const c = comentario.trim();
  if (!ok && c.length < 3) return { ok: false, mensaje: 'Escriba por qué lo devuelve.' };
  const piso = ok ? numero(pisoNuevo) : null;
  if (piso != null && (Number.isNaN(piso) || piso <= 0)) return { ok: false, mensaje: 'El piso nuevo debe ser un número mayor que cero.' };
  const supabase = await crearClienteServidor();
  const { data: fila } = await supabase.from('costos_cierre').select('mes, lugar_id, producto_id').eq('id', id).maybeSingle();
  const { error } = await supabase.rpc('aprobar_costo_cierre', { p_id: id, p_ok: ok, p_comentario: c || null });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  if (!ok) return { ok: true, mensaje: 'Costo devuelto con su comentario.' };
  if (piso == null || !fila) return { ok: true, mensaje: 'Costo aprobado. El piso no cambió.' };
  const f = fila as { mes: string; lugar_id: string; producto_id: string };
  const hoy = hoyLaPaz();
  const { data: vigente } = await supabase.rpc('precio_vigente', { p_producto: f.producto_id, p_incoterm: 'FCA', p_lugar: f.lugar_id, p_fecha: hoy }).maybeSingle();
  const lista = (vigente as { precio_lista: number | null } | null)?.precio_lista ?? null;
  const { error: e2 } = await supabase.rpc('fijar_precio_referencia', {
    p_producto: f.producto_id, p_incoterm: 'FCA', p_lugar: f.lugar_id, p_lista: lista != null ? Number(lista) : null, p_piso: piso,
    p_desde: hoy, p_hasta: null, p_nota: `Costo de cierre ${nombreMes(f.mes)}`,
  });
  if (e2) return { ok: false, mensaje: `Costo aprobado, pero el piso no se pudo fijar: ${mensajeError(e2)}` };
  return { ok: true, mensaje: `Costo aprobado y piso FCA fijado en USD ${piso.toLocaleString('es-BO', { minimumFractionDigits: 2 })} desde hoy.` };
}
