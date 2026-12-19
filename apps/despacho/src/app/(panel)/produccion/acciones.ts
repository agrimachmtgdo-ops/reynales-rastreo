'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { Resultado } from '../misiones/acciones';
import { cargarPlan, repartirPorLinea } from '@/lib/planServidor';
import { mensajeError } from '@/lib/errores';

/** Error de la base en palabras: los avisos propios de las funciones pasan tal cual; los técnicos, con un texto claro. */
function textoError(error: { code?: string; message: string }, sinPermiso: string): string {
  switch (error.code) {
    case '42501': return sinPermiso;
    case 'P0001': return error.message;
    case '22003': return 'Un número es demasiado grande.';
    case '22007': case '22008': return 'Esa fecha no existe.';
    case '22P02': return 'Un dato no tiene el formato esperado. Vuelva a elegirlo.';
    case '23514': return mensajeError(error, 'Un valor está fuera de lo permitido.');
    case '23503': return 'Lo elegido ya no existe. Recargue la página.';
    default: return mensajeError(error, 'No se pudo guardar. Intente de nuevo.');
  }
}

/** Fecha AAAA-MM-DD que existe en el calendario. */
function fechaValida(fecha: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(fecha)) return false;
  const d = new Date(`${fecha}T12:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === fecha;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * PRODUCCIÓN, ALMACÉN, LOGÍSTICA O ADMINISTRADOR: marca una parada. Sin línea = toda la planta; sin horas = el día
 * entero. Una parada de unas horas o de una línea baja la capacidad de ese día en la parte que corresponde.
 */
export async function marcarParada(_: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = String(f.get('fecha') ?? '').trim();
  const motivo = String(f.get('motivo') ?? '').trim();
  const lineaId = String(f.get('linea_id') ?? '').trim() || null;
  const horasTxt = String(f.get('horas') ?? '').trim().replace(',', '.');
  const horas = horasTxt ? Number(horasTxt) : null;
  if (!fechaValida(fecha)) return { ok: false, mensaje: 'Elija el día de la parada.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (lineaId && !UUID.test(lineaId)) return { ok: false, mensaje: 'Vuelva a elegir la línea.', campo: 'linea_id' };
  if (!motivo) return { ok: false, mensaje: 'Escriba el motivo.', campo: 'motivo', errorCampo: 'Ej. Feriado, Mantenimiento programado.' };
  if (horas != null && (!Number.isFinite(horas) || horas < 0.1 || horas > 24)) {
    return { ok: false, mensaje: 'Las horas van de 0,1 a 24.', campo: 'horas', errorCampo: 'Deje vacío si para todo el día.' };
  }
  const supabase = await crearClienteServidor();
  const fila: Record<string, unknown> = { fecha, motivo: motivo.slice(0, 120) };
  if (lineaId) fila.linea_id = lineaId;
  if (horas != null) fila.horas = Math.round(horas * 10) / 10;
  const { error } = await supabase.from('paradas_planta').insert(fila);
  if (error) {
    const mensaje = error.code === '23505' ? (lineaId ? 'Esa línea ya tiene una parada ese día.' : 'Ese día ya está marcado como parada de toda la planta.')
      : textoError(error, 'No tiene permiso para marcar paradas.');
    return { ok: false, mensaje, campo: error.code === '23505' ? 'fecha' : undefined, errorCampo: error.code === '23505' ? mensaje : undefined };
  }
  revalidatePath('/produccion');
  return { ok: true, mensaje: lineaId || horas != null ? 'Parada marcada. El plan baja la capacidad de ese día.' : 'Parada marcada. El plan ya no sugiere producir ese día.' };
}

/**
 * PRODUCCIÓN, GERENCIA O ADMINISTRADOR: aprueba el plan sugerido de hoy como versión nueva. Los días de hoy a hoy + 3
 * quedan como estaban en el plan anterior (congelados); el resto toma lo sugerido, repartido por línea.
 */
export async function aprobarPlan(_: Resultado | null, f: FormData): Promise<Resultado> {
  const nota = String(f.get('nota') ?? '').trim().slice(0, 300);
  const supabase = await crearClienteServidor();
  const datos = await cargarPlan(supabase);
  if (datos.error) return { ok: false, mensaje: `No se pudo leer el plan: ${datos.error}` };
  const { dias, sinLinea } = repartirPorLinea(datos);
  if (dias.length === 0) return { ok: false, mensaje: 'No hay líneas activas con producto asignado para repartir el plan.' };
  const { data, error } = await supabase.rpc('aprobar_plan_produccion', { p_dias: dias, p_nota: nota || null });
  if (error) return { ok: false, mensaje: textoError(error, 'Solo producción, gerencia o el administrador aprueban el plan.') };
  const r = data as { version: number; congelados: number; congelado_hasta: string } | null;
  revalidatePath('/produccion');
  revalidatePath('/produccion/cumplimiento');
  revalidatePath('/planta');
  const extra = sinLinea.length ? ` Sin línea donde producir: ${sinLinea.join(', ')}.` : '';
  return { ok: true, mensaje: `Plan versión ${r?.version ?? ''} aprobado.${r?.congelados ? ' Los próximos días quedaron como en la versión anterior.' : ''}${extra}` };
}

/** PRODUCCIÓN, GERENCIA O ADMINISTRADOR: cambia un día y línea del plan aprobado, con motivo (queda en el historial). */
export async function cambiarDiaPlan(_: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = String(f.get('fecha') ?? '').trim();
  const linea = String(f.get('linea_id') ?? '').trim();
  const tTxt = String(f.get('toneladas') ?? '').trim().replace(',', '.');
  const motivo = String(f.get('motivo') ?? '').trim();
  const t = Number(tTxt);
  if (!fechaValida(fecha)) return { ok: false, mensaje: 'Elija el día.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!UUID.test(linea)) return { ok: false, mensaje: 'Elija la línea.', campo: 'linea_id', errorCampo: 'Dato obligatorio.' };
  if (!tTxt || !Number.isFinite(t) || t < 0 || t > 5000) return { ok: false, mensaje: 'Escriba las toneladas (0 o más).', campo: 'toneladas', errorCampo: 'Ej. 30' };
  if (motivo.length < 3) return { ok: false, mensaje: 'Escriba por qué cambia el plan.', campo: 'motivo', errorCampo: 'Ej. Falta soya, cambio de pedido.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cambiar_dia_plan', { p_fecha: fecha, p_linea: linea, p_kg: Math.round(t * 1000), p_motivo: motivo.slice(0, 300) });
  if (error) return { ok: false, mensaje: textoError(error, 'Solo producción, gerencia o el administrador cambian el plan.') };
  revalidatePath('/produccion');
  revalidatePath('/produccion/cumplimiento');
  revalidatePath('/planta');
  return { ok: true, mensaje: 'Día del plan cambiado. El cambio queda en el historial con su motivo.' };
}

/** PRODUCCIÓN, GERENCIA O ADMINISTRADOR: cambia capacidad, días hasta liberar y stock de seguridad, con motivo. */
export async function guardarParametrosPlan(productoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const num = (k: string) => { const v = String(f.get(k) ?? '').trim().replace(',', '.'); return v === '' ? null : Number(v); };
  const cap = num('capacidad_t');
  const dias = num('dias_liberacion');
  const seg = num('seguridad_t');
  const motivo = String(f.get('motivo') ?? '').trim();
  if (cap != null && (!Number.isFinite(cap) || cap <= 0 || cap > 5000)) return { ok: false, mensaje: 'La capacidad va en t/día, más de 0 (vacío = sin límite).', campo: 'capacidad_t' };
  if (dias == null || !Number.isInteger(dias) || dias < 0 || dias > 30) return { ok: false, mensaje: 'Los días hasta liberar van de 0 a 30.', campo: 'dias_liberacion' };
  if (seg == null || !Number.isFinite(seg) || seg < 0 || seg > 100000) return { ok: false, mensaje: 'El stock de seguridad va en t, 0 o más.', campo: 'seguridad_t' };
  if (motivo.length < 3) return { ok: false, mensaje: 'Escriba por qué cambia los parámetros.', campo: 'motivo', errorCampo: 'Ej. Línea medida, cambio de política.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_parametros_plan', {
    p_producto: productoId, p_capacidad_kg: cap == null ? null : Math.round(cap * 1000),
    p_dias_liberacion: dias, p_seguridad_kg: Math.round(seg * 1000), p_motivo: motivo.slice(0, 300),
  });
  if (error) return { ok: false, mensaje: textoError(error, 'Solo producción, gerencia o el administrador cambian los parámetros.') };
  revalidatePath('/produccion');
  return { ok: true, mensaje: 'Parámetros guardados. El cambio queda en el historial con su motivo.' };
}

/** Quita una parada: el plan vuelve a contar ese día como de trabajo. */
export async function quitarParada(id: string, _previo?: Resultado | null, _f?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error, count } = await supabase.from('paradas_planta').delete({ count: 'exact' }).eq('id', id);
  if (error) return { ok: false, mensaje: textoError(error, 'No tiene permiso para quitar paradas.') };
  if (!count) return { ok: false, mensaje: 'No tiene permiso para quitar paradas.' };
  revalidatePath('/produccion');
  return { ok: true, mensaje: 'Parada quitada.' };
}

/** PRODUCCIÓN, GERENCIA O ADMINISTRADOR: plan nivelado o lo más tarde posible, y lote mínimo por día, con motivo. */
export async function guardarModoPlan(productoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nivelado = String(f.get('modo') ?? '') === 'nivelado';
  const loteTxt = String(f.get('lote_minimo_t') ?? '').trim().replace(',', '.');
  const lote = loteTxt === '' ? null : Number(loteTxt);
  const motivo = String(f.get('motivo') ?? '').trim();
  if (lote != null && (!Number.isFinite(lote) || lote < 0 || lote > 5000)) return { ok: false, mensaje: 'El lote mínimo va en t, de 0 a 5.000 (vacío o 0 = sin lote mínimo).', campo: 'lote_minimo_t' };
  if (motivo.length < 3) return { ok: false, mensaje: 'Escriba por qué cambia el modo del plan.', campo: 'motivo', errorCampo: 'Ej. Turnos parejos, arranque de línea caro.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_modo_plan', {
    p_producto: productoId, p_nivelado: nivelado, p_lote_minimo_kg: lote == null ? null : Math.round(lote * 1000), p_motivo: motivo.slice(0, 300),
  });
  if (error) return { ok: false, mensaje: textoError(error, 'Solo producción, gerencia o el administrador cambian el modo del plan.') };
  revalidatePath('/produccion');
  return { ok: true, mensaje: `Modo guardado: ${nivelado ? 'plan nivelado' : 'lo más tarde posible'}. El cambio queda en el historial con su motivo.` };
}

/** PRODUCCIÓN, GERENCIA O ADMINISTRADOR: materia prima de una línea, rendimiento para planificar y destino del rechazo. */
export async function guardarMateriaPrimaLinea(lineaId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const mp = String(f.get('materia_prima_id') ?? '').trim() || null;
  const num = (k: string) => { const v = String(f.get(k) ?? '').trim().replace(',', '.'); return v === '' ? null : Number(v); };
  const rend = num('rendimiento_pct');
  const rechazo = num('rechazo_pct');
  const destino = String(f.get('rechazo_a_linea_id') ?? '').trim() || null;
  if (rend != null && (!Number.isFinite(rend) || rend < 1 || rend > 100)) return { ok: false, mensaje: 'El rendimiento va de 1 a 100 % (vacío = el medio del rango de la línea).', campo: 'rendimiento_pct' };
  if (rechazo != null && (!Number.isFinite(rechazo) || rechazo < 0 || rechazo > 99)) return { ok: false, mensaje: 'El rechazo va de 0 a 99 %.', campo: 'rechazo_pct' };
  if ((rechazo ?? 0) > 0 && !destino) return { ok: false, mensaje: 'Elija la línea que aprovecha el rechazo.', campo: 'rechazo_a_linea_id' };
  if (rend != null && rechazo != null && rend + rechazo > 100) return { ok: false, mensaje: 'Rendimiento más rechazo no pueden pasar del 100 %.', campo: 'rechazo_pct' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_materia_prima_linea', {
    p_linea: lineaId, p_materia_prima: mp, p_rendimiento_pct: rend, p_rechazo_pct: rechazo, p_rechazo_a_linea: destino,
  });
  if (error) return { ok: false, mensaje: textoError(error, 'Solo producción, gerencia o el administrador cambian la materia prima de una línea.') };
  revalidatePath('/produccion');
  return { ok: true, mensaje: 'Materia prima de la línea guardada. El plan ya muestra cuántos días alcanza.' };
}

/** PRODUCCIÓN, GERENCIA O ADMINISTRADOR: programa un arribo de materia prima (fecha y toneladas). */
export async function agregarArribo(_: Resultado | null, f: FormData): Promise<Resultado> {
  const producto = String(f.get('producto_id') ?? '').trim();
  const fecha = String(f.get('fecha') ?? '').trim();
  const tTxt = String(f.get('toneladas') ?? '').trim().replace(',', '.');
  const t = Number(tTxt);
  const proveedor = String(f.get('proveedor') ?? '').trim();
  const nota = String(f.get('nota') ?? '').trim();
  if (!producto) return { ok: false, mensaje: 'Elija la materia prima.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  if (!/^\d{4}-\d{2}-\d{2}$/.test(fecha)) return { ok: false, mensaje: 'Elija el día en que llega.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!tTxt || !Number.isFinite(t) || t <= 0 || t > 5000) return { ok: false, mensaje: 'Escriba las toneladas (más de 0).', campo: 'toneladas', errorCampo: 'Ej. 30' };
  if (proveedor && proveedor.length < 2) return { ok: false, mensaje: 'El proveedor lleva al menos 2 letras.', campo: 'proveedor' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from('arribos_mp_programados').insert({
    producto_id: producto, fecha, kg: Math.round(t * 1000), proveedor: proveedor ? proveedor.slice(0, 80) : null, nota: nota ? nota.slice(0, 300) : null,
  });
  if (error) return { ok: false, mensaje: textoError(error, 'Solo producción, gerencia o el administrador programan arribos.') };
  revalidatePath('/produccion');
  return { ok: true, mensaje: 'Arribo programado. El plan lo suma a la materia prima ese día.' };
}

/** Marca un arribo como recibido o cancelado: deja de contarse como «por llegar». */
export async function cerrarArribo(id: string, estado: 'recibido' | 'cancelado', _previo?: Resultado | null, _f?: FormData): Promise<Resultado> {
  if (estado !== 'recibido' && estado !== 'cancelado') return { ok: false, mensaje: 'Estado no válido.' };
  const supabase = await crearClienteServidor();
  const { error, count } = await supabase.from('arribos_mp_programados').update({ estado }, { count: 'exact' }).eq('id', id).eq('estado', 'programado');
  if (error) return { ok: false, mensaje: textoError(error, 'No tiene permiso para cambiar los arribos.') };
  if (!count) return { ok: false, mensaje: 'No tiene permiso o el arribo ya estaba cerrado.' };
  revalidatePath('/produccion');
  return { ok: true, mensaje: estado === 'recibido' ? 'Arribo marcado como recibido (la materia prima ya entra por recepción).' : 'Arribo cancelado.' };
}
