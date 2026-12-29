'use server';
import { esPunto } from '@/lib/causasFalla';
import { revalidatePath } from 'next/cache';
import { leerNumero } from '@/lib/numeros';
import { crearClienteServidor } from '@/lib/supabase/server';
import { CAUSAS, MOTIVOS_CIERRE, esPrioridad, NOMBRE_PRIORIDAD, type Prioridad } from '@/lib/pedidos';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { esPresentacion, type Plazo, type Presentacion } from '@/lib/nuevoPedido';
import { mensajeError } from '@/lib/errores';
import { LARGO_MOTIVO_VINCULO } from '@/lib/pedidoVinculado';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const esCausa = (c: string | null): c is string => !!c && CAUSAS.some((x) => x.id === c);
const esFecha = (v: string | null): v is string => !!v && /^\d{4}-\d{2}-\d{2}$/.test(v);

export interface DatosPedido {
  cliente_id: string;
  orden_compra: string | null;
  producto: string;
  toneladas: number;
  entrega_desde: string | null;
  entrega_hasta: string;
  destino_id: string;
  incoterm: string;
  notas: string | null;
  origen?: 'manual' | 'excel';
}
/** Prioridad de despacho que se anota al crear el pedido (se guarda aparte, con su historial). */
export interface PrioridadNueva { prioridad: Prioridad; motivo: string | null }
export interface EnvioNuevo { toneladas: number; entrega: string; carga: string | null }
export type ResultadoGuardar = { ok: true; id: string; aviso?: string } | { ok: false; mensaje: string };

/** Crea (id = null) o cambia un pedido en borrador: lo que pidió el cliente, sin el programa. */
export async function guardarPedido(id: string | null, datos: DatosPedido, prioridad?: PrioridadNueva, presentacion?: Presentacion | null): Promise<ResultadoGuardar> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_pedido', { p_pedido: id, p_datos: datos });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  const nuevo = data as string;
  revalidatePath('/pedidos');
  if (presentacion !== undefined) {
    const { error: e1 } = await supabase.rpc('fijar_presentacion_pedido', { p_pedido: nuevo, p_presentacion: presentacion });
    if (e1) return { ok: true, id: nuevo, aviso: `El pedido se guardó, pero no la presentación. ${mensajeAmable(e1.message)}` };
  }
  if (prioridad && prioridad.prioridad !== 'normal') {
    const { error: e2 } = await supabase.rpc('cambiar_prioridad_pedido', { p_pedido: nuevo, p_prioridad: prioridad.prioridad, p_motivo: prioridad.motivo });
    // El pedido ya quedó guardado: se abre su ficha y desde ahí se puede volver a anotar la prioridad.
    if (e2) return { ok: true, id: nuevo, aviso: `El pedido se guardó, pero no la prioridad. ${mensajePrioridad(e2.message)}` };
  }
  return { ok: true, id: nuevo };
}

/**
 * Pedido nuevo a partir de uno cancelado: se guarda junto con el vínculo, el motivo y las condiciones del anterior. `uid` es de
 * la solicitud: un reintento o un doble clic devuelve el mismo pedido.
 */
export async function crearPedidoVinculado(anterior: string, uid: string, motivo: string, datos: DatosPedido, prioridad: PrioridadNueva, presentacion: Presentacion | null): Promise<ResultadoGuardar> {
  if (motivo.trim().length < LARGO_MOTIVO_VINCULO) return { ok: false, mensaje: `Escriba por qué se crea el pedido nuevo (al menos ${LARGO_MOTIVO_VINCULO} letras).` };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('crear_pedido_vinculado', {
    p_anterior: anterior, p_datos: { ...datos, presentacion, prioridad: prioridad.prioridad, prioridad_motivo: prioridad.motivo }, p_motivo: motivo.trim(), p_uid: uid,
  });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) }; // control-errores: permitido (mensajeAmable termina en mensajeError)
  revalidatePath('/pedidos');
  revalidatePath(`/pedidos/${anterior}`);
  return { ok: true, id: data as string };
}

/** Cambia la prioridad de despacho de un pedido (queda en su historial). */
export async function cambiarPrioridad(pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const prioridad = texto(f, 'prioridad');
  const motivo = texto(f, 'motivo');
  if (!esPrioridad(prioridad)) return { ok: false, mensaje: 'Elija la prioridad.', campo: 'prioridad', errorCampo: 'Dato obligatorio.' };
  if (prioridad !== 'normal' && (!motivo || motivo.length < 3)) {
    return { ok: false, mensaje: 'Escriba el motivo de la prioridad (por ejemplo, «cliente sin stock»).', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cambiar_prioridad_pedido', { p_pedido: pedido, p_prioridad: prioridad, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajePrioridad(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  revalidatePath('/pedidos');
  revalidatePath('/programa');
  revalidatePath('/almacen');
  return { ok: true, mensaje: prioridad === 'normal' ? 'El pedido volvió a prioridad normal.' : `Prioridad cambiada a «${NOMBRE_PRIORIDAD[prioridad]}». Programa y Almacén lo ponen primero.` };
}

function mensajePrioridad(m: string): string {
  return m.includes('cambiar_prioridad_pedido') && m.includes('Could not find')
    ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
    : mensajeAmable(m);
}

/** Guarda los envíos planificados del pedido (los confirmados no cambian aquí). */
export async function guardarPrograma(
  pedido: string, envios: EnvioNuevo[], version: string | null = null, causaPlazo: string | null = null,
): Promise<{ ok: boolean; mensaje: string; fueraPlazo?: boolean; cambioAjeno?: boolean }> {
  const supabase = await crearClienteServidor();
  const args: Record<string, unknown> = { p_pedido: pedido, p_envios: envios };
  if (version) args.p_version = version;
  if (causaPlazo) args.p_causa_plazo = causaPlazo;
  const { error } = await supabase.rpc('guardar_programa', args);
  if (error) {
    if (error.message.startsWith('FUERA_DE_PLAZO')) return { ok: false, fueraPlazo: true, mensaje: mensajeAmable(error.message) };
    if (error.message.startsWith('PROGRAMA_CAMBIO')) return { ok: false, cambioAjeno: true, mensaje: mensajeAmable(error.message) };
    return { ok: false, mensaje: mensajeAmable(error.message) };
  }
  revalidatePath(`/pedidos/${pedido}`);
  revalidatePath('/pedidos');
  return { ok: true, mensaje: envios.length ? 'Programa guardado como planificado.' : 'Se quitaron los envíos planificados.' };
}

/** Confirma los envíos planificados: sus fechas pasan a ser el compromiso con el cliente. */
export async function confirmarPrograma(pedido: string, _: Resultado | null): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('confirmar_programa', { p_pedido: pedido });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  revalidatePath('/pedidos');
  const n = Number(data);
  return { ok: true, mensaje: `Programa confirmado: ${n} ${n === 1 ? 'envío queda' : 'envíos quedan'} como compromiso con el cliente.` };
}

/** Importación desde Excel: crea cada pedido con su programa planificado y devuelve el resultado de cada uno. */
export async function importarPedidos(lista: { clave: string; datos: DatosPedido; envios: EnvioNuevo[]; prioridad?: Prioridad; motivoPrioridad?: string | null }[]) {
  const supabase = await crearClienteServidor();
  const resultados: { clave: string; ok: boolean; mensaje: string; id?: string }[] = [];
  for (const p of lista) {
    const { data, error } = await supabase.rpc('crear_pedido_con_programa', {
      p_datos: { ...p.datos, origen: 'excel' }, p_envios: p.envios,
    });
    if (error) { resultados.push({ clave: p.clave, ok: false, mensaje: mensajeAmable(error.message) }); continue; }
    let mensaje = 'Creado en borrador';
    if (p.prioridad && esPrioridad(p.prioridad) && p.prioridad !== 'normal') {
      const { error: e2 } = await supabase.rpc('cambiar_prioridad_pedido', {
        p_pedido: data, p_prioridad: p.prioridad, p_motivo: p.motivoPrioridad || 'Indicada en el Excel importado',
      });
      mensaje = e2 ? `Creado en borrador, sin la prioridad (${mensajePrioridad(e2.message)})` : `Creado en borrador · ${NOMBRE_PRIORIDAD[p.prioridad]}`;
    }
    resultados.push({ clave: p.clave, ok: true, mensaje, id: data as string });
  }
  revalidatePath('/pedidos');
  return resultados;
}

/** Confirma el pedido: las fechas de entrega pasan a ser el compromiso con el cliente. */
export async function confirmarPedido(id: string, _: Resultado | null, f?: FormData): Promise<Resultado> {
  const oc = f ? texto(f, 'orden_compra') : null;
  if (oc && oc.length > 60) {
    return { ok: false, mensaje: 'La orden de compra puede tener hasta 60 caracteres.', campo: 'orden_compra', errorCampo: 'Hasta 60 caracteres.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('confirmar_pedido', { p_pedido: id, p_orden_compra: oc });
  if (error) {
    const campo = error.message.includes('orden de compra') ? { campo: 'orden_compra', errorCampo: 'Revise la orden de compra.' } : {};
    return { ok: false, mensaje: mensajeAmable(error.message), ...campo };
  }
  revalidatePath(`/pedidos/${id}`);
  revalidatePath('/pedidos');
  return { ok: true, mensaje: 'Pedido confirmado: la orden del cliente queda aceptada. Ahora arme y confirme el programa de envíos.' };
}

/** Anota (o corrige) la orden de compra del cliente en un pedido ya confirmado. */
export async function anotarOrdenCompra(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const oc = texto(f, 'orden_compra');
  if (!oc) return { ok: false, mensaje: 'Escriba la orden de compra.', campo: 'orden_compra', errorCampo: 'Obligatoria.' };
  if (oc.length > 60) return { ok: false, mensaje: 'La orden de compra puede tener hasta 60 caracteres.', campo: 'orden_compra', errorCampo: 'Hasta 60 caracteres.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anotar_orden_compra', { p_pedido: id, p_orden_compra: oc });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message), campo: 'orden_compra', errorCampo: 'Revise la orden de compra.' };
  revalidatePath(`/pedidos/${id}`);
  revalidatePath('/pedidos');
  return { ok: true, mensaje: `Orden de compra ${oc} anotada.` };
}

/** Cambia la fecha (y si hace falta las toneladas) de un envío, con la causa obligatoria. */
export async function reprogramarEnvio(envio: string, pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = texto(f, 'fecha');
  const toneladas = leerNumero(String(f.get('toneladas') ?? '')) ?? NaN;
  const causa = texto(f, 'causa');
  const nota = texto(f, 'nota');
  if (!esFecha(fecha)) return { ok: false, mensaje: 'Elija la nueva fecha de entrega.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!Number.isFinite(toneladas) || toneladas <= 0) {
    return { ok: false, mensaje: 'Las toneladas deben ser un número mayor que 0.', campo: 'toneladas', errorCampo: 'Número mayor que 0.' };
  }
  if (!esCausa(causa)) return { ok: false, mensaje: 'Elija la causa del cambio.', campo: 'causa', errorCampo: 'Dato obligatorio.' };
  if (causa === 'otra' && !nota) return { ok: false, mensaje: 'Explique la causa en la nota.', campo: 'nota', errorCampo: 'Explique la causa.' };
  if (causa === 'cliente' && (!nota || nota.length < 3)) {
    return { ok: false, mensaje: 'Escriba quién lo pidió y cómo (por ejemplo, «correo de Juan Pérez del 05/12»).', campo: 'nota', errorCampo: 'Quién lo pidió y cómo.' };
  }
  const fueraPlazo = f.get('fuera_plazo') === 'si';
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reprogramar_envio', {
    p_envio: envio, p_fecha: fecha, p_toneladas: toneladas, p_causa: causa, p_nota: nota, p_fuera_plazo: fueraPlazo,
  });
  if (error) {
    if (error.message.includes('FUERA_DE_PLAZO')) {
      return { ok: false, mensaje: `${mensajeAmable(error.message)} Marque la casilla de confirmación si es correcto.`, campo: 'fuera_plazo', errorCampo: 'Confirme o elija otra fecha.' };
    }
    return { ok: false, mensaje: mensajeAmable(error.message) };
  }
  revalidatePath(`/pedidos/${pedido}`);
  revalidatePath('/pedidos');
  return {
    ok: true,
    mensaje: causa === 'cliente'
      ? 'Envío reprogramado a pedido del cliente: la fecha comprometida también cambió.'
      : 'Envío reprogramado. La fecha comprometida con el cliente no cambia, así que el cumplimiento se mide contra ella.',
  };
}

/** Corrige la fecha de carga en fábrica de un envío confirmado (no mueve el compromiso). */
export async function cambiarFechaCarga(envio: string, pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = texto(f, 'carga');
  const causa = texto(f, 'causa');
  const nota = texto(f, 'nota');
  if (!esFecha(fecha)) return { ok: false, mensaje: 'Elija la nueva fecha de carga.', campo: 'carga', errorCampo: 'Dato obligatorio.' };
  if (!esCausa(causa)) return { ok: false, mensaje: 'Elija la causa del cambio.', campo: 'causa', errorCampo: 'Dato obligatorio.' };
  if (causa === 'otra' && !nota) return { ok: false, mensaje: 'Explique la causa en la nota.', campo: 'nota', errorCampo: 'Explique la causa.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('cambiar_fecha_carga', { p_envio: envio, p_fecha: fecha, p_causa: causa, p_nota: nota });
  if (error) {
    return { ok: false, mensaje: error.message.includes('Could not find the function') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  revalidatePath(`/pedidos/${pedido}`);
  revalidatePath('/programa');
  revalidatePath(`/programa/${envio}`);
  // Desde la Entrega 2 la base mueve la hora de presentación y dice a quién reenviar el mensaje.
  const avisar = Array.isArray(data) ? (data as string[]) : [];
  const aviso = avisar.length
    ? ` La presentación de los camiones se movió con la carga: reenvíe el mensaje de WhatsApp a ${avisar.join(', ')} desde la ficha del envío en Programa.`
    : '';
  return { ok: true, mensaje: `Fecha de carga corregida. El compromiso con el cliente no cambia.${aviso}` };
}

/** Cancela un envío del programa, con la causa obligatoria. */
export async function cancelarEnvio(envio: string, pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const causa = texto(f, 'causa');
  const nota = texto(f, 'nota');
  if (!esCausa(causa)) return { ok: false, mensaje: 'Elija la causa de la cancelación.', campo: 'causa', errorCampo: 'Dato obligatorio.' };
  if (causa === 'otra' && !nota) return { ok: false, mensaje: 'Explique la causa en la nota.', campo: 'nota', errorCampo: 'Explique la causa.' };
  if (causa === 'cliente' && (!nota || nota.length < 3)) {
    return { ok: false, mensaje: 'Escriba quién lo pidió y cómo.', campo: 'nota', errorCampo: 'Quién lo pidió y cómo.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cancelar_envio', { p_envio: envio, p_causa: causa, p_nota: nota });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  revalidatePath('/pedidos');
  return { ok: true, mensaje: 'Envío cancelado.' };
}

/** Cancela el pedido completo (y sus envíos pendientes). */
export async function cancelarPedido(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo) return { ok: false, mensaje: 'Escriba el motivo de la cancelación.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cancelar_pedido', { p_pedido: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath(`/pedidos/${id}`);
  revalidatePath('/pedidos');
  return { ok: true, mensaje: 'Pedido cancelado.' };
}

/** Ajusta las toneladas o el plazo de un pedido confirmado (causa obligatoria; queda en el historial). */
export async function ajustarPedido(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const toneladas = leerNumero(String(f.get('toneladas') ?? '')) ?? NaN;
  const desde = texto(f, 'entrega_desde');
  const hasta = texto(f, 'entrega_hasta');
  const causa = texto(f, 'causa');
  const nota = texto(f, 'nota');
  if (!Number.isFinite(toneladas) || toneladas <= 0) {
    return { ok: false, mensaje: 'Las toneladas deben ser un número mayor que 0.', campo: 'toneladas', errorCampo: 'Número mayor que 0.' };
  }
  if (!esFecha(hasta)) return { ok: false, mensaje: 'Elija la fecha límite.', campo: 'entrega_hasta', errorCampo: 'Dato obligatorio.' };
  if (desde && !esFecha(desde)) return { ok: false, mensaje: 'Revise la fecha «desde».', campo: 'entrega_desde', errorCampo: 'Fecha no válida.' };
  if (!esCausa(causa)) return { ok: false, mensaje: 'Elija la causa del ajuste.', campo: 'causa', errorCampo: 'Dato obligatorio.' };
  if ((causa === 'cliente' || causa === 'otra') && (!nota || nota.length < 3)) {
    return { ok: false, mensaje: 'Escriba quién lo pidió y cómo (por ejemplo, «correo de Juan Pérez del 05/12»).', campo: 'nota', errorCampo: 'Dato obligatorio.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('ajustar_pedido', {
    p_pedido: id, p_datos: { toneladas, entrega_desde: desde ?? '', entrega_hasta: hasta, causa, nota },
  });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath(`/pedidos/${id}`);
  revalidatePath('/pedidos');
  return { ok: true, mensaje: 'Pedido ajustado. El cambio queda en el historial del pedido.' };
}

/** Cierra el pedido con lo entregado: los envíos que no salieron se cancelan y el saldo no se despacha. */
export async function cerrarPedido(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  const nota = texto(f, 'nota');
  if (!motivo || !MOTIVOS_CIERRE.some((m) => m.id === motivo)) {
    return { ok: false, mensaje: 'Elija el motivo del cierre.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  }
  if (motivo === 'otro' && (!nota || nota.length < 3)) {
    return { ok: false, mensaje: 'Explique el cierre en la nota.', campo: 'nota', errorCampo: 'Dato obligatorio.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cerrar_pedido_entregado', { p_pedido: id, p_motivo: motivo, p_nota: nota });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath(`/pedidos/${id}`);
  revalidatePath('/pedidos');
  revalidatePath('/programa');
  return { ok: true, mensaje: 'Pedido cerrado con lo entregado. Los envíos que no salieron quedaron cancelados.' };
}

/** GERENCIA O ADMINISTRADOR: reabre un pedido cerrado, con motivo. Sus reservas no reviven. */
export async function reabrirPedido(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 10) return { ok: false, mensaje: 'Explique por qué se reabre (al menos 10 letras).', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reabrir_pedido', { p_pedido: id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/pedidos/${id}`);
  revalidatePath('/pedidos');
  revalidatePath('/programa');
  revalidatePath('/existencias', 'layout');
  return { ok: true, mensaje: 'Pedido reabierto. Sus reservas liberadas se reabren aparte, en Reservas.' };
}

/** Traduce los errores técnicos más comunes a un mensaje que el usuario entiende. */
/** Crea el pedido (o los pedidos, uno por producto) desde una cotización aprobada, con la fecha límite de ENTREGA. */
export async function crearPedidoDesdeCotizacion(cotizacion: string, entregaHasta: string): Promise<{ ok: true; ruta: string } | { ok: false; mensaje: string }> {
  if (!esFecha(entregaHasta)) return { ok: false, mensaje: 'Elija la fecha límite de entrega.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('generar_pedido_cotizacion', { p_id: cotizacion, p_entrega_hasta: entregaHasta });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath('/pedidos');
  revalidatePath(`/pedidos/cotizaciones/${cotizacion}`);
  const { count } = await supabase.from('cotizacion_lineas').select('id', { count: 'exact', head: true }).eq('cotizacion_id', cotizacion);
  // Con varios productos se generan varios pedidos: se abre la cotización, que los lista.
  return { ok: true, ruta: (count ?? 1) > 1 ? `/pedidos/cotizaciones/${cotizacion}` : `/pedidos/${data as string}` };
}

/** Plazo del pedido: llegada posible, último día de carga y días de carga que quedan (paso 3). */
export async function consultarPlazo(cliente: string | null, destino: string, fechaLimite: string): Promise<Plazo | null> {
  if (!destino || !esFecha(fechaLimite)) return null;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('plazo_pedido', { p_cliente: cliente || null, p_destino: destino, p_fecha_limite: fechaLimite });
  if (error || !data) return null;
  return data as Plazo;
}

/** Cambia la presentación (sacos, granel, big bag) de un pedido abierto. */
export async function fijarPresentacion(pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const v = texto(f, 'presentacion');
  if (!esPresentacion(v)) return { ok: false, mensaje: 'Elija la presentación.', campo: 'presentacion', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_presentacion_pedido', { p_pedido: pedido, p_presentacion: v });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  return { ok: true, mensaje: 'Presentación guardada.' };
}

/** Vincula un pedido cargado a mano con su cotización aprobada (sin crear otro pedido). */
export async function vincularCotizacion(pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const cot = texto(f, 'cotizacion');
  if (!cot) return { ok: false, mensaje: 'Elija la cotización.', campo: 'cotizacion', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('vincular_pedido_cotizacion', { p_pedido: pedido, p_cotizacion: cot, p_nota: texto(f, 'nota') });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  revalidatePath('/pedidos');
  revalidatePath(`/pedidos/cotizaciones/${cot}`);
  return { ok: true, mensaje: 'Pedido vinculado a la cotización.' };
}

function mensajeAmable(m: string): string {
  if (m.startsWith('FUERA_DE_PLAZO: ')) return m.slice('FUERA_DE_PLAZO: '.length).replace(/^./, (c) => c.toUpperCase());
  if (m.startsWith('PROGRAMA_CAMBIO: ')) return m.slice('PROGRAMA_CAMBIO: '.length).replace(/^./, (c) => c.toUpperCase());
  if (m.includes('pedidos_oc_unica')) return 'Ya existe un pedido de este cliente con esa orden de compra.';
  if (m.includes('Could not find the function')) return 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
  return mensajeError(m);
}

/** R2b: dónde se mide la entrega del pedido (OTIF). Pide motivo si se aparta del sugerido o cambia uno fijado. */
export async function fijarPuntoMedicion(pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const punto = texto(f, 'punto') ?? '';
  const motivo = texto(f, 'motivo') ?? '';
  if (!esPunto(punto)) return { ok: false, mensaje: 'Elija dónde se mide la entrega.' };
  const actual = texto(f, 'actual') ?? '';
  if ((actual || punto !== texto(f, 'sugerido')) && motivo.length < 5)
    return { ok: false, mensaje: 'Escriba el motivo del cambio.', campo: 'motivo', errorCampo: 'Escriba el motivo.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_punto_medicion', { p_pedido: pedido, p_punto: punto, p_motivo: motivo || null });
  if (error) return { ok: false, mensaje: mensajeAmable(error.message) };
  revalidatePath(`/pedidos/${pedido}`);
  revalidatePath('/pedidos/punto-medicion');
  revalidatePath('/cumplimiento');
  return { ok: true, mensaje: 'Punto de medición guardado.' };
}

/** Propone reconocer hechos anteriores al sistema (entrega, venta local, cobro, factura). No cambia nada hasta que Gerencia la aplique. */
export async function proponerRegularizacion(pedido: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const monto = texto(f, 'cobro_monto');
  const importe = monto ? leerNumero(monto) : null;
  if (monto && (importe == null || importe <= 0)) return { ok: false, mensaje: 'Revise el importe cobrado.', campo: 'cobro_monto', errorCampo: 'Número no válido.' };
  const entrega = f.get('entrega') === 'si';
  if (entrega && !esFecha(texto(f, 'entrega_fecha'))) return { ok: false, mensaje: 'Escriba la fecha de la última entrega.', campo: 'entrega_fecha', errorCampo: 'Dato obligatorio.' };
  if (importe != null && !texto(f, 'archivo')) return { ok: false, mensaje: 'Adjunte el comprobante del cobro.' };
  // Los datos del cobro solo viajan si hay importe: una moneda elegida sin importe no es un cobro.
  const cobro = importe == null ? {} : Object.fromEntries(['cobro_moneda', 'cobro_fecha', 'cobro_cuenta', 'cobro_operacion'].map((k) => [k, texto(f, k)]));
  const datos = {
    entrega, entrega_fecha: texto(f, 'entrega_fecha'), notas: f.getAll('nota').map(String), cobro_monto: importe, ...cobro,
    ...Object.fromEntries(['factura_numero', 'factura_fecha', 'motivo', 'respaldo', 'diferencia_motivo', 'archivo'].map((k) => [k, texto(f, k)])),
  };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reg_pedido_proponer', { p_pedido: pedido, p_datos: datos });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/pedidos/${pedido}`);
  return { ok: true, mensaje: 'Propuesta enviada. Falta que Gerencia General la aplique.' };
}

/** Gerencia General aplica o rechaza la regularización. */
export async function decidirRegularizacion(pedido: string, id: string, aplicar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reg_pedido_decidir', { p_id: id, p_aplicar: aplicar, p_nota: texto(f, 'motivo') });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/pedidos', 'layout');
  return { ok: true, mensaje: aplicar ? 'Regularización aplicada.' : 'Propuesta rechazada.' };
}

export async function anularRegularizacion(pedido: string, id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reg_pedido_anular', { p_id: id, p_motivo: texto(f, 'motivo') });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/pedidos', 'layout');
  return { ok: true, mensaje: 'Regularización anulada. El pedido volvió a como estaba.' };
}
