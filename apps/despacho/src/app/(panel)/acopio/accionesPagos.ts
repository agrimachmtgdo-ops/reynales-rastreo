'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { aCentavos, leerPlazoDias, textoPlazoPago } from '@/lib/acopioPagos';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';

/**
 * Fase 1 · D · Acciones de las cuentas por pagar a productores: registrar pagos y anticipos, aplicarlos a liquidaciones,
 * anular (gerencia o el administrador, con motivo) y el plazo de pago. Todo pasa por las funciones de la base, que
 * revisan permisos, separación de funciones, saldos y avisos otra vez. La app registra pagos: no mueve dinero.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

/** Mensaje claro para el operador: los de la base ya vienen en español; nunca detalles técnicos. */
function mensaje(error: { code?: string; message?: string }): string {
  const m = (error.message ?? '').replace(/^.*?ERROR:\s*/, '');
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01' || error.code === '42703') {
    return 'Las cuentas de productores no están disponibles en esta base. Avise al administrador del sistema.';
  }
  if (/row-level security|permission denied/i.test(m)) return 'No tiene permiso para esta acción.';
  if (/violates|constraint|syntax|invalid input/i.test(m)) return 'No se pudo guardar. Revise los datos y vuelva a intentar.';
  return m || 'No se pudo guardar.';
}

const falta = (campo: string, m: string): Resultado => ({ ok: false, mensaje: m, campo, errorCampo: 'Revise este dato.' });

/** Monto escrito («1234,5» o «1234.50») → texto con punto para la base, o el error. */
function monto(t: string | null): { valor: string } | { error: string } {
  const c = aCentavos(t);
  if (c === null) return { error: 'Escriba el monto.' };
  if (Number.isNaN(c)) return { error: 'El monto debe ser un número mayor que cero, con hasta 2 decimales (sin separador de miles).' };
  return { valor: (c / 100).toFixed(2) };
}

/** Las aplicaciones del formulario: un campo «aplicar_<cuenta>» por liquidación, con el monto en la moneda del pago. */
function aplicaciones(f: FormData): { lista: { cuenta_id: string; monto: string }[] } | { campo: string; error: string } {
  const lista: { cuenta_id: string; monto: string }[] = [];
  for (const [k, v] of f.entries()) {
    if (!k.startsWith('aplicar_') || typeof v !== 'string' || v.trim() === '') continue;
    const m = monto(v);
    if ('error' in m) return { campo: k, error: m.error };
    lista.push({ cuenta_id: k.slice('aplicar_'.length), monto: m.valor });
  }
  return { lista };
}

const rutas = (proveedor: string | null) => {
  revalidatePath('/acopio/cuentas');
  if (proveedor) revalidatePath(`/acopio/cuentas/${proveedor}`);
};

/** Registrar un pago de liquidaciones (con sus aplicaciones) o un anticipo. Vuelve a la cuenta del productor. */
export async function registrarPago(_: Resultado | null, f: FormData): Promise<Resultado> {
  const proveedor = texto(f, 'proveedor_id');
  if (!proveedor) return { ok: false, mensaje: 'Falta el productor. Recargue la página.' };
  const tipo = texto(f, 'tipo') === 'anticipo' ? 'anticipo' : 'pago';
  const m = monto(texto(f, 'monto'));
  if ('error' in m) return falta('monto', m.error);
  const medio = texto(f, 'medio');
  if (!medio) return falta('medio', 'Elija el medio de pago.');
  if (medio !== 'efectivo' && !texto(f, 'referencia')) return falta('referencia', 'Escriba la referencia: número de operación, de cheque o de depósito.');
  const fuente = texto(f, 'tipo_cambio_fuente') === 'manual' ? 'manual' : 'tipos_cambio';
  const tc = fuente === 'manual' ? (texto(f, 'tipo_cambio') ?? '').replace(/\s+/g, '').replace(',', '.') : null;
  if (fuente === 'manual') {
    if (!tc) return falta('tipo_cambio', 'Escriba el tipo de cambio del pago (bolivianos por dólar).');
    const motivo = texto(f, 'tipo_cambio_motivo');
    if (!motivo || motivo.length < 5) return falta('tipo_cambio_motivo', 'Escriba por qué se usa un tipo de cambio escrito a mano (al menos 5 letras).');
  }
  const apl = tipo === 'pago' ? aplicaciones(f) : { lista: [] };
  if ('error' in apl) return falta(apl.campo, apl.error);
  if (tipo === 'pago' && apl.lista.length === 0) return { ok: false, mensaje: 'Escriba cuánto del pago va a cada liquidación (o regístrelo como anticipo).' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_pago_acopio', {
    p_datos: {
      tipo, proveedor_id: proveedor, fecha: texto(f, 'fecha'), moneda: texto(f, 'moneda'), monto: m.valor, medio,
      referencia: texto(f, 'referencia'), tipo_cambio_fuente: fuente, tipo_cambio: tc,
      tipo_cambio_motivo: fuente === 'manual' ? texto(f, 'tipo_cambio_motivo') : null, observaciones: texto(f, 'observaciones'),
      aplicaciones: apl.lista,
    },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(proveedor);
  redirect(`/acopio/cuentas/${proveedor}?ok=${tipo}&pago=${(data as { id: string }).id}`);
}

/** Aplicar lo disponible de un anticipo (o lo que sobró de un pago) a liquidaciones aprobadas. */
export async function aplicarPago(_: Resultado | null, f: FormData): Promise<Resultado> {
  const proveedor = texto(f, 'proveedor_id');
  const pago = texto(f, 'pago_id');
  if (!proveedor || !pago) return { ok: false, mensaje: 'Falta el comprobante. Recargue la página.' };
  const apl = aplicaciones(f);
  if ('error' in apl) return falta(apl.campo, apl.error);
  if (apl.lista.length === 0) return { ok: false, mensaje: 'Escriba cuánto se aplica a cada liquidación.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aplicar_pago_acopio', { p_pago: pago, p_aplicaciones: apl.lista });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(proveedor);
  redirect(`/acopio/cuentas/${proveedor}?ok=aplicado`);
}

/** Anular un pago o anticipo (y sus aplicaciones), con motivo. Nada se borra. */
export async function anularPago(_: Resultado | null, f: FormData): Promise<Resultado> {
  const proveedor = texto(f, 'proveedor_id');
  const id = texto(f, 'id');
  if (!proveedor || !id) return { ok: false, mensaje: 'Falta el comprobante. Recargue la página.' };
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo de la anulación (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_pago_acopio', { p_id: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(proveedor);
  redirect(`/acopio/cuentas/${proveedor}?ok=anulado`);
}

/** Anular una aplicación (el pago queda con ese monto disponible), con motivo. */
export async function anularAplicacion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const proveedor = texto(f, 'proveedor_id');
  const id = Number(texto(f, 'id'));
  if (!proveedor || !Number.isInteger(id)) return { ok: false, mensaje: 'Falta la aplicación. Recargue la página.' };
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo de la anulación (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_aplicacion_acopio', { p_id: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(proveedor);
  redirect(`/acopio/cuentas/${proveedor}?ok=desaplicado`);
}

/** Plazo de pago de las liquidaciones (días desde la aprobación; vacío = sin plazo). Gerencia o el administrador. */
export async function guardarPlazo(_: Resultado | null, f: FormData): Promise<Resultado> {
  const dias = texto(f, 'plazo_dias');
  if (dias !== null && !/^\d{1,3}$/.test(dias)) return falta('plazo_dias', 'El plazo va en días enteros, de 0 a 365 (vacío = sin plazo).');
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_plazo_pago_acopio', { p_datos: { plazo_dias: dias ?? '', motivo } });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(null);
  return { ok: true, mensaje: dias === null ? 'Sin plazo general desde ahora (vale para las liquidaciones que se preparen o recalculen).' : `Plazo general de ${dias} día(s) desde ahora (vale para las liquidaciones que se preparen o recalculen).` };
}

/** Plazo de pago pactado con un productor (0 = al contado), con vigencia. Gerencia o el administrador, con motivo. */
export async function guardarPlazoPactado(_: Resultado | null, f: FormData): Promise<Resultado> {
  const proveedor = texto(f, 'proveedor_id');
  if (!proveedor) return falta('proveedor_id', 'Elija el productor.');
  const dias = leerPlazoDias(texto(f, 'plazo_dias'));
  if (dias === null) return falta('plazo_dias', 'Escriba el plazo en días (0 = al contado).');
  if (Number.isNaN(dias)) return falta('plazo_dias', 'El plazo va en días enteros, de 0 (al contado) a 365.');
  if (!texto(f, 'vigente_desde')) return falta('vigente_desde', 'Escriba desde qué fecha vale el plazo pactado.');
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo del plazo pactado (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_plazo_pago_pactado_acopio', {
    p_datos: { proveedor_id: proveedor, plazo_dias: dias, vigente_desde: texto(f, 'vigente_desde'), vigente_hasta: texto(f, 'vigente_hasta'), motivo },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(null);
  return { ok: true, mensaje: `Plazo pactado guardado (${textoPlazoPago(dias).toLowerCase()}). Vale para las liquidaciones que se preparen o recalculen.` };
}

/** Cerrar un plazo pactado (o adelantar su cierre) en una fecha, con motivo. */
export async function cerrarPlazoPactado(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  const hasta = texto(f, 'vigente_hasta');
  if (!id) return { ok: false, mensaje: 'Falta el plazo pactado. Recargue la página.' };
  if (!hasta) return falta('vigente_hasta', 'Escriba hasta qué fecha vale el plazo pactado.');
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cerrar_plazo_pago_pactado_acopio', { p_id: id, p_hasta: hasta, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(null);
  return { ok: true, mensaje: 'Plazo pactado cerrado.' };
}

/** Plazo de pago de una liquidación en borrador o en revisión (gerencia o el administrador, con motivo). */
export async function cambiarPlazoLiquidacion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'id');
  if (!id) return { ok: false, mensaje: 'Falta la liquidación. Recargue la página.' };
  const automatico = texto(f, 'modo') === 'automatico';
  const dias = automatico ? null : leerPlazoDias(texto(f, 'plazo_dias'));
  if (Number.isNaN(dias)) return falta('plazo_dias', 'El plazo va en días enteros, de 0 (al contado) a 365 (vacío = sin plazo).');
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cambiar_plazo_pago_liquidacion_acopio', {
    p_id: id, p_datos: automatico ? { automatico: true, motivo } : { plazo_dias: dias ?? '', motivo },
  });
  if (error) return { ok: false, mensaje: mensaje(error) };
  revalidatePath(`/acopio/liquidaciones/${id}`);
  revalidatePath('/acopio/liquidaciones');
  return { ok: true, mensaje: automatico ? 'La liquidación vuelve al plazo pactado del productor o al general.' : `Plazo cambiado: ${textoPlazoPago(dias).toLowerCase()}.` };
}

/** Tipo de cambio escrito («6,96») → texto con punto para la base, o null si no vale. */
function tipoCambioTexto(t: string | null): string | null {
  const v = (t ?? '').replace(/\s+/g, '').replace(',', '.');
  return /^\d{1,2}(\.\d{1,4})?$/.test(v) ? v : null;
}

/** Poner el tipo de cambio a un anticipo registrado sin él (gerencia o el administrador, con motivo). */
export async function fijarTipoCambio(_: Resultado | null, f: FormData): Promise<Resultado> {
  const proveedor = texto(f, 'proveedor_id');
  const id = texto(f, 'id');
  if (!proveedor || !id) return { ok: false, mensaje: 'Falta el comprobante. Recargue la página.' };
  const tc = tipoCambioTexto(texto(f, 'tipo_cambio'));
  if (!tc) return falta('tipo_cambio', 'Escriba el tipo de cambio (bolivianos por dólar), por ejemplo 6,96.');
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba por qué se usa ese tipo de cambio (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_tipo_cambio_pago_acopio', { p_pago: id, p_datos: { tipo_cambio: tc, motivo } });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(proveedor);
  redirect(`/acopio/cuentas/${proveedor}?ok=tipo_cambio`);
}

/** Reglas de los pagos: banda del tipo de cambio escrito por tesorería y días hacia atrás. Gerencia o el administrador. */
export async function guardarReglasPagos(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tol = (texto(f, 'tc_manual_tolerancia_pct') ?? '').replace(',', '.');
  if (!/^\d{1,2}(\.\d{1,2})?$/.test(tol) || Number(tol) > 20) return falta('tc_manual_tolerancia_pct', 'La banda va en %, de 0 a 20, con hasta 2 decimales.');
  const dias = texto(f, 'fecha_atras_dias') ?? '';
  if (!/^\d{1,3}$/.test(dias) || Number(dias) > 366) return falta('fecha_atras_dias', 'Los días hacia atrás van en días enteros, de 0 a 366.');
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return falta('motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_reglas_pagos_acopio', { p_datos: { tc_manual_tolerancia_pct: tol, fecha_atras_dias: dias, motivo } });
  if (error) return { ok: false, mensaje: mensaje(error) };
  rutas(null);
  return { ok: true, mensaje: `Reglas guardadas: tesorería escribe un tipo de cambio dentro de ±${tol.replace('.', ',')} % del cargado y registra hasta ${dias} día(s) atrás.` };
}
