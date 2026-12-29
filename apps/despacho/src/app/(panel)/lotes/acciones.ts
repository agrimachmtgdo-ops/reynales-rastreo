'use server';
import { revalidatePath } from 'next/cache';
import { leerKg } from '@/lib/pesos';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { Resultado } from '../misiones/acciones';
import { mensajeError } from '@/lib/errores';
import { leerUltimo } from '@/lib/ultimoSaco';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const numero = (f: FormData, k: string) => {
  const v = texto(f, k);
  if (v === null) return null;
  // «1.250» con punto de miles o «1250,5» con coma decimal.
  const limpio = /^\d{1,3}(\.\d{3})+$/.test(v) ? v.replace(/\./g, '') : v.replace(',', '.');
  const n = Number(limpio);
  return Number.isFinite(n) ? n : NaN;
};

/** PRODUCCIÓN, ALMACÉN, LOGÍSTICA O ADMINISTRADOR: registra un lote producido (o del inventario inicial). */
export async function registrarLote(_: Resultado | null, f: FormData): Promise<Resultado> {
  const producto = texto(f, 'producto_id');
  if (!producto) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  const presentacion = texto(f, 'presentacion') ?? 'saco_50';
  const cantidad = numero(f, 'cantidad');
  if (cantidad === null || Number.isNaN(cantidad) || cantidad <= 0) {
    return { ok: false, mensaje: 'Escriba la cantidad producida.', campo: 'cantidad', errorCampo: 'Un número mayor que cero.' };
  }
  if (presentacion !== 'granel' && !Number.isInteger(cantidad)) {
    return { ok: false, mensaje: 'Los sacos o big bags van en números enteros.', campo: 'cantidad', errorCampo: 'Número entero.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_lote_producido', {
    p_datos: {
      producto_id: producto,
      codigo: texto(f, 'codigo'),
      fecha_produccion: texto(f, 'fecha_produccion'),
      presentacion,
      unidades: presentacion === 'granel' ? null : cantidad,
      kg: presentacion === 'granel' ? cantidad : null,
      // «Otra…» toma el texto escrito a mano.
      nave: texto(f, 'nave') === '__otra' ? texto(f, 'nave_otra') : texto(f, 'nave'),
      observaciones: texto(f, 'observaciones'),
      inicial: f.get('inicial') === 'on',
    },
  });
  if (error) {
    const campo = /lote/i.test(error.message) && /existe|admite/.test(error.message) ? 'codigo' : /fecha/i.test(error.message) ? 'fecha_produccion' : undefined;
    return { ok: false, mensaje: mensajeError(error), campo, errorCampo: campo ? error.message : undefined }; // control-errores: permitido (detalle bajo el campo; el mensaje general ya pasa por mensajeError)
  }
  revalidatePath('/lotes', 'layout');
  redirect(`/lotes/${data}?nuevo=1`);
}

/** Corrige número, fecha, nave u observaciones de un lote. */
export async function corregirLote(loteId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('corregir_lote_producido', {
    p_lote: loteId,
    p_datos: {
      codigo: texto(f, 'codigo'),
      fecha_produccion: texto(f, 'fecha_produccion'),
      nave: texto(f, 'nave') ?? '',
      observaciones: texto(f, 'observaciones') ?? '',
    },
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: 'Datos del lote corregidos.' };
}

const kgTexto = (kg: number) => `${Math.abs(kg).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
type RespuestaAjuste = { estado: 'aplicado' | 'pendiente'; kg: number; limite_kg?: number } | null;

/**
 * Ajuste de inventario con motivo (L1): sumar solo por conteo físico o reproceso; sobre el límite del lote
 * (1.000 kg o 2 %) queda pendiente de aprobación de gerencia o del administrador.
 */
export async function ajustarLote(loteId: string, granel: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const cantidad = numero(f, 'cantidad');
  if (cantidad === null || Number.isNaN(cantidad) || cantidad <= 0) {
    return { ok: false, mensaje: 'Escriba la cantidad del ajuste.', campo: 'cantidad', errorCampo: 'Un número mayor que cero.' };
  }
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 10) return { ok: false, mensaje: 'Explique el motivo del ajuste.', campo: 'motivo', errorCampo: 'Al menos 10 letras.' };
  const signo = f.get('sentido') === 'entra' ? 1 : -1;
  const tipo = texto(f, 'motivo_tipo');
  if (signo > 0 && tipo !== 'conteo' && tipo !== 'reproceso') {
    return { ok: false, mensaje: 'Solo un conteo físico o un reproceso pueden sumar al saldo. Si un registro quedó mal, use «Corregir» en ese movimiento.', campo: 'motivo_tipo', errorCampo: 'Elija Conteo físico o Reproceso.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('ajustar_lote', {
    p_lote: loteId, p_cantidad: signo * cantidad, p_motivo_tipo: tipo, p_motivo: motivo,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  const r = data as RespuestaAjuste;
  if (r?.estado === 'pendiente') {
    return { ok: true, mensaje: `Supera el límite de este lote (${kgTexto(r.limite_kg ?? 0)}): quedó pendiente de aprobación de gerencia o del administrador. El saldo no cambia hasta entonces.` };
  }
  const que = granel ? `${cantidad.toLocaleString('es-BO')} kg` : `${cantidad.toLocaleString('es-BO')} ${cantidad === 1 ? 'unidad' : 'unidades'}`;
  return { ok: true, mensaje: `Ajuste guardado: ${signo > 0 ? 'entraron' : 'salieron'} ${que}.` };
}

/** L1: anula un ajuste o un inventario inicial con un movimiento contrario enlazado (no se borra nada). */
export async function corregirMovimiento(movimientoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 10) return { ok: false, mensaje: 'Explique por qué se corrige.', campo: 'motivo', errorCampo: 'Al menos 10 letras.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('corregir_movimiento_lote', { p_movimiento: movimientoId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  const r = data as RespuestaAjuste;
  if (r?.estado === 'pendiente') {
    return { ok: true, mensaje: `La corrección supera el límite del lote (${kgTexto(r.limite_kg ?? 0)}): quedó pendiente de aprobación.` };
  }
  return { ok: true, mensaje: `Movimiento corregido: ${r && r.kg > 0 ? 'volvieron' : 'salieron'} ${kgTexto(r?.kg ?? 0)} al saldo.` };
}

/** GERENCIA O ADMINISTRADOR: aprueba un ajuste o una corrección pendiente; recién ahí mueve el saldo. */
export async function aprobarAjusteLote(solicitudId: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_ajuste_lote', { p_solicitud: solicitudId });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  revalidatePath('/pendientes');
  return { ok: true, mensaje: 'Aprobado: el saldo del lote ya cambió.' };
}

/** GERENCIA O ADMINISTRADOR: rechaza con motivo; el saldo no cambia. */
export async function rechazarAjusteLote(solicitudId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nota = texto(f, 'nota');
  if (!nota || nota.length < 5) return { ok: false, mensaje: 'Escriba por qué se rechaza.', campo: 'nota', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('rechazar_ajuste_lote', { p_solicitud: solicitudId, p_nota: nota });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  revalidatePath('/pendientes');
  return { ok: true, mensaje: 'Rechazado. El saldo no cambia.' };
}

/** Prueba de rojo fenol (las fotos ya están subidas en calidad/<lote>/). */
export async function registrarRojoFenol(loteId: string, resultado: string, fotos: string[], nota: string | null): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_rojo_fenol', { p_lote: loteId, p_resultado: resultado, p_fotos: fotos, p_nota: nota });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  return {
    ok: true,
    mensaje: resultado === 'crudo' ? 'Prueba guardada. El lote quedó RETENIDO por «Crudo»; avise a calidad.'
      : resultado === 'revisar' ? 'Prueba guardada con «Revisar»: el laboratorio lo confirma.'
      : 'Prueba guardada: «Adecuado».',
  };
}

export interface DatosAnalisis {
  laboratorio: string | null;
  numero_informe: string | null;
  fecha_muestra: string | null;
  /** Muestra de aflatoxinas (inicio, medio o final) en productos con muestreo en 3 etapas. */
  etapa?: 'inicio' | 'medio' | 'final' | null;
  valores: Record<string, string | boolean>;
  archivos: string[];
  nota: string | null;
}

/** Control en planta o informe de laboratorio (los archivos ya están subidos). */
export async function registrarAnalisis(loteId: string, tipo: 'planta' | 'laboratorio', d: DatosAnalisis): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_analisis', { p_lote: loteId, p_tipo: tipo, p_datos: d });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  const [{ data: a }, { data: l }] = await Promise.all([
    supabase.from('analisis_lote').select('fuera_limite, fuera_rechazo').eq('id', data).maybeSingle(),
    supabase.from('lotes_producidos').select('estado').eq('id', loteId).maybeSingle(),
  ]);
  const fuera = (a?.fuera_limite ?? []) as string[];
  const rechazo = (a?.fuera_rechazo ?? []) as string[];
  const evaluacion = fuera.filter((n) => !rechazo.includes(n));
  if (l?.estado === 'retenido' && rechazo.length) {
    return { ok: true, mensaje: `Guardado. El lote quedó RETENIDO por rechazo: ${rechazo.join(', ')} fuera de límite.${evaluacion.length ? ` En evaluación: ${evaluacion.join(', ')}.` : ''}` };
  }
  if (l?.estado === 'retenido' && fuera.length) return { ok: true, mensaje: `Guardado. El lote quedó RETENIDO: ${fuera.join(', ')} fuera de límite.` };
  if (fuera.length) return { ok: true, mensaje: `Guardado. Fuera de límite (evaluación): ${fuera.join(', ')}. Para liberar habrá que escribir el motivo.` };
  return { ok: true, mensaje: 'Guardado: todos los valores están dentro de límite.' };
}

/** L4: la nave elegida con un toque o escrita en «Otra…». */
const naveElegida = (f: FormData) => (texto(f, 'nave') === '__otra' ? texto(f, 'nave_otra') : texto(f, 'nave'));

const errorDecision = (mensaje: string): Resultado => {
  const campo = /nave/i.test(mensaje) ? 'nave' : /motivo/i.test(mensaje) ? 'motivo' : undefined;
  return { ok: false, mensaje, campo, errorCampo: campo === 'nave' ? 'Elija la nave.' : campo ? 'Escriba el motivo.' : undefined };
};

/** Liberar (con nave, L4) o retener el lote. */
export async function decidirLote(loteId: string, decision: 'liberar' | 'retener', _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  const nave = naveElegida(f);
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('decidir_lote', { p_lote: loteId, p_decision: decision, p_motivo: motivo, p_nave: decision === 'liberar' ? nave : null });
  if (error) return errorDecision(mensajeError(error));
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: decision === 'liberar' ? `Lote liberado${nave ? ` en ${nave}` : ''}: ya se puede cargar.` : 'Lote retenido. No se debe cargar hasta liberarlo.' };
}

/** Rechaza el lote (o una parte) o lo envía a reproceso. La evidencia ya está subida en calidad/<lote>/. */
export async function decidirNoConforme(loteId: string, decision: 'rechazar' | 'reprocesar', d: Record<string, string>, evidencias: string[]): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const cantidad = (d.cantidad ?? '').trim();
  if (cantidad && !/^\d+$/.test(cantidad)) return { ok: false, mensaje: 'Escriba la cantidad en unidades enteras.' };
  const { error } = await supabase.rpc('calidad_decidir_no_conforme', { p_lote: loteId, p_datos: {
    decision, cantidad, ubicacion: d.ubicacion, motivo: d.motivo, responsable_id: d.responsable_id, evidencias, exige_analisis: decision === 'rechazar' || d.exige_analisis === 'on' } });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: decision === 'rechazar' ? 'Rechazado: ya no se puede cargar, vender ni consumir.' : 'En reproceso: no se puede cargar, vender ni consumir hasta terminarlo.' };
}

/** Termina el reproceso: recuperado vuelve a análisis; no recuperado queda rechazado. */
export async function cerrarReproceso(casoId: string, d: Record<string, string>, evidencias: string[]): Promise<Resultado> {
  const peso = leerKg(d.kg ?? '');
  if (peso == null || !Number.isFinite(peso) || peso < 0) return { ok: false, mensaje: 'Escriba el peso en kg, como 4.950.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('calidad_cerrar_reproceso', { p_caso: casoId, p_datos: { resultado: d.resultado, kg: peso, nota: d.nota, evidencias } });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: d.resultado === 'recuperado' ? 'Reproceso terminado: el lote volvió a análisis.' : 'Reproceso terminado: el lote queda rechazado.' };
}

/** Fase 2b: pasa el lote a otra clase de tamaño de su familia (y, si se pide, lo libera en el mismo paso). */
export async function reclasificarLote(loteId: string, liberar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const productoId = texto(f, 'producto_id');
  if (!productoId) return { ok: false, mensaje: 'Elija la clase a la que pasa el lote.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reclasificar_lote', {
    p_lote: loteId, p_producto: productoId, p_motivo: texto(f, 'motivo'), p_liberar: liberar, p_nave: liberar ? naveElegida(f) : null,
  });
  if (error) return errorDecision(mensajeError(error));
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: liberar ? 'Lote reclasificado y liberado: ya se puede cargar.' : 'Lote reclasificado. El número de lote no cambia.' };
}

/** LOGÍSTICA O ADMINISTRADOR: agrega o cambia un parámetro de la plantilla de análisis. */
export async function guardarParametro(parametroId: string | null, productoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nombre = texto(f, 'nombre');
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre del parámetro.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const tipo = texto(f, 'tipo') === 'si_no' ? 'si_no' : 'numero';
  const minimo = tipo === 'numero' ? numero(f, 'minimo') : null;
  const maximo = tipo === 'numero' ? numero(f, 'maximo') : null;
  if (Number.isNaN(minimo) || Number.isNaN(maximo)) return { ok: false, mensaje: 'El mínimo y el máximo deben ser números.' };
  if (minimo != null && maximo != null && minimo > maximo) return { ok: false, mensaje: 'El mínimo no puede ser mayor que el máximo.' };
  const aceptadoTexto = texto(f, 'aceptado');
  const fila = {
    producto_id: productoId,
    momento: texto(f, 'momento') === 'planta' ? 'planta' : 'laboratorio',
    nombre,
    unidad: tipo === 'numero' ? texto(f, 'unidad') : null,
    tipo,
    minimo,
    maximo,
    aceptado: tipo === 'si_no' && aceptadoTexto ? aceptadoTexto === 'si' : null,
    referencia: texto(f, 'referencia'),
    obligatorio: f.get('obligatorio') === 'on',
    retiene: f.get('retiene') === 'on',
    orden: numero(f, 'orden') ?? 0,
  };
  const supabase = await crearClienteServidor();
  const { error } = parametroId
    ? await supabase.from('parametros_analisis').update(fila).eq('id', parametroId)
    : await supabase.from('parametros_analisis').insert(fila);
  if (error) {
    return { ok: false, mensaje: error.code === '23505' ? 'Ya hay un parámetro con ese nombre para este producto.' : error.code === '42501' ? 'Solo logística o el administrador cambian la plantilla.' : mensajeError(error) };
  }
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: parametroId ? 'Parámetro actualizado.' : 'Parámetro agregado a la plantilla.' };
}

/** Activa o quita un parámetro (no se borra: los análisis anteriores lo siguen mostrando). */
export async function alternarParametro(parametroId: string, activo: boolean, _?: Resultado | null, __?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from('parametros_analisis').update({ activo }).eq('id', parametroId);
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: activo ? 'Parámetro activado.' : 'Parámetro quitado de la plantilla.' };
}

/** ADMINISTRADOR: activa o quita el bloqueo de carga de lotes no liberados o vencidos (B3). */
export async function fijarBloqueoLotes(valor: boolean, _?: Resultado | null, __?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_lotes_bloquear_no_liberado', { p_valor: valor });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: valor ? 'Bloqueo activo: no se cargan lotes no liberados ni vencidos.' : 'Modo alerta: se pueden cargar, con alerta en la misión.' };
}

/** Último bulto con su peso real: declararlo, pedir el ajuste de la diferencia, conciliar o anular la declaración. Las reglas viven en la base. */
async function sobreUltimoSaco(rpc: 'saco_declarar' | 'saco_pedir_ajuste' | 'saco_conciliar' | 'saco_anular', datos: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(rpc, datos);
  if (error && (error.code === 'PGRST202' || error.code === '42883')) return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: ok };
}
export async function declararUltimoSaco(_: Resultado | null, f: FormData): Promise<Resultado> {
  const lote = texto(f, 'lote_id');
  if (!lote) return { ok: false, mensaje: 'Elija el lote.', campo: 'lote_id', errorCampo: 'Dato obligatorio.' };
  const u = leerUltimo((k) => f.get(k));
  if (!u.ok) return { ok: false, mensaje: u.error, campo: u.campo, errorCampo: u.error };
  if (!u.datos) return { ok: false, mensaje: 'Anote el peso real del último bulto y su respaldo.' };
  return sobreUltimoSaco('saco_declarar', { p_lote: lote, p_datos: u.datos }, 'Peso declarado. El saldo del lote no cambia: si hay diferencia, pida el ajuste abajo.');
}
export async function pedirAjusteUltimoSaco(id: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  return sobreUltimoSaco('saco_pedir_ajuste', { p_id: id }, 'Ajuste pedido. El saldo no cambia hasta que gerencia lo apruebe.');
}
export async function conciliarUltimoSaco(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return sobreUltimoSaco('saco_conciliar', { p_id: id, p_nota: texto(f, 'nota') }, 'Diferencia conciliada. No se movió inventario.');
}
export async function anularUltimoSaco(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  return sobreUltimoSaco('saco_anular', { p_id: id, p_motivo: texto(f, 'motivo') }, 'Declaración anulada: el lote vuelve a su peso nominal.');
}
