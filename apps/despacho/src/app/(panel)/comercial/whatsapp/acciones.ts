'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { FunctionsFetchError, FunctionsHttpError, FunctionsRelayError } from '@supabase/supabase-js';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeError } from '@/lib/errores';

/** Bandeja de WhatsApp (W2b): acciones del equipo. Todas pasan por funciones de la base que revisan el acceso. */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Falta aplicar en Supabase la migración de la bandeja de WhatsApp (W2a).'
  : mensajeError(m));
const refrescar = () => revalidatePath('/comercial/whatsapp');

async function llamar(fn: string, args: Record<string, unknown>): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(fn, args);
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: 'Listo.' };
}

/** «Tomar conversación»: pasa a ser de quien la toma. */
export async function tomar(datos: FormData): Promise<void> {
  const conv = texto(datos, 'conversacion');
  if (conv) await llamar('wa_tomar', { p_conversacion: conv });
}

/** «Pasar a» otra persona de comercial, gerencia o administración. */
export async function pasar(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const usuario = texto(datos, 'usuario');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!usuario) return { ok: false, mensaje: 'Elija a quién pasarla.', campo: 'usuario', errorCampo: 'Dato obligatorio.' };
  const r = await llamar('wa_pasar', { p_conversacion: conv, p_usuario: usuario });
  return r.ok ? { ok: true, mensaje: 'Conversación pasada.' } : r;
}

/** Tipo de contacto: solo cliente y prospecto cuentan para la meta. */
export async function ponerTipo(datos: FormData): Promise<void> {
  const conv = texto(datos, 'conversacion');
  const tipo = texto(datos, 'tipo');
  if (conv) await llamar('wa_poner_tipo', { p_conversacion: conv, p_tipo: tipo === 'ninguno' ? null : tipo });
}

/** Une la conversación a un cliente del catálogo (o la separa). */
export async function unirCliente(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const cliente = texto(datos, 'cliente');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  const r = await llamar('wa_unir_cliente', { p_conversacion: conv, p_cliente: cliente === 'ninguno' ? null : cliente });
  return r.ok ? { ok: true, mensaje: cliente && cliente !== 'ninguno' ? 'Unida al cliente.' : 'Separada del cliente.' } : r;
}

/** Nota interna: el cliente nunca la ve. */
export async function agregarNota(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const nota = texto(datos, 'nota');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!nota) return { ok: false, mensaje: 'Escriba la nota.', campo: 'nota', errorCampo: 'Dato obligatorio.' };
  if (nota.length > 2000) return { ok: false, mensaje: 'La nota admite hasta 2.000 caracteres.', campo: 'nota', errorCampo: 'Demasiado larga.' };
  const r = await llamar('wa_agregar_nota', { p_conversacion: conv, p_texto: nota });
  return r.ok ? { ok: true, mensaje: 'Nota guardada (el cliente no la ve).' } : r;
}

/** Al abrir una conversación con mensajes sin leer. */
export async function marcarLeida(conversacion: string): Promise<void> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_marcar_leida', { p_conversacion: conversacion });
  if (error) console.error(`No se marcó la conversación como leída: ${mensajeError(error)}`);
}

/** Botón «Ausente»: mientras está activo, lo nuevo y los avisos van al respaldo. */
export async function cambiarAusente(datos: FormData): Promise<void> {
  await llamar('wa_marcar_ausente', { p_ausente: texto(datos, 'ausente') === 'si' });
}

/** El aviso ya se mostró (no vuelve a sonar). */
export async function alertaVista(id: number): Promise<void> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_alerta_vista', { p_alerta: id });
  if (error) console.error(`No se marcó el aviso como visto: ${mensajeError(error)}`);
}

// ── W2c: responder desde el panel (función «whatsapp-enviar», 360dialog) ─────────────────────

export type Plantilla = { name: string; language: string; category: string; status?: string; components?: { type: string; text?: string; format?: string }[] };

async function mensajeFuncion(error: unknown): Promise<string> {
  if (error instanceof FunctionsHttpError) {
    const respuesta = error.context as Response;
    if (respuesta.status === 404) return 'La función «whatsapp-enviar» todavía no está instalada en Supabase.';
    try {
      const cuerpo = await respuesta.json();
      if (typeof cuerpo?.error === 'string') return cuerpo.error;
    } catch { /* sin cuerpo JSON */ }
    return `La función de envío respondió con un error (${respuesta.status}).`;
  }
  if (error instanceof FunctionsRelayError || error instanceof FunctionsFetchError) {
    return 'No se pudo conectar con la función de envío. Intente de nuevo en unos minutos.';
  }
  return 'No se pudo enviar.';
}

async function invocar(cuerpo: Record<string, unknown>): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.functions.invoke<{ ok?: boolean; aviso?: string; error?: string }>('whatsapp-enviar', { body: cuerpo });
  if (error) return { ok: false, mensaje: await mensajeFuncion(error) };
  if (!data?.ok) return { ok: false, mensaje: data?.error ?? 'No se pudo enviar.' };
  refrescar();
  return { ok: true, mensaje: data.aviso ?? 'Enviado al cliente.' };
}

/** «Enviar al cliente»: respuesta libre (dentro de la ventana de 24 h). */
export async function responder(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const mensaje = texto(datos, 'texto');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!mensaje) return { ok: false, mensaje: 'Escriba la respuesta.', campo: 'texto', errorCampo: 'Dato obligatorio.' };
  if (mensaje.length > 4096) return { ok: false, mensaje: 'WhatsApp admite hasta 4.096 caracteres.', campo: 'texto', errorCampo: 'Demasiado largo.' };
  return invocar({ accion: 'texto', conversacion: conv, texto: mensaje });
}

/** Envía una plantilla aprobada por Meta (obligatoria pasadas 24 h del último mensaje del cliente). */
export async function enviarPlantilla(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const elegida = texto(datos, 'plantilla');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!elegida) return { ok: false, mensaje: 'Elija la plantilla.', campo: 'plantilla', errorCampo: 'Dato obligatorio.' };
  const [nombre, idioma] = elegida.split('|');
  const parametros: string[] = [];
  for (let i = 1; i <= 20; i++) {
    const v = datos.get(`p${i}`);
    if (v == null) break;
    parametros.push(String(v).trim());
  }
  const vacio = parametros.findIndex((x) => !x);
  if (vacio >= 0) return { ok: false, mensaje: 'Complete todos los datos de la plantilla.', campo: `p${vacio + 1}`, errorCampo: 'Dato obligatorio.' };
  return invocar({ accion: 'plantilla', conversacion: conv, nombre, idioma, parametros });
}

/** Lista de plantillas aprobadas (para el selector). */
export async function leerPlantillas(todas = false): Promise<{ plantillas: Plantilla[]; error?: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.functions.invoke<{ plantillas?: Plantilla[] }>('whatsapp-enviar', { body: { accion: 'plantillas', todas } });
  if (error) return { plantillas: [], error: await mensajeFuncion(error) };
  return { plantillas: data?.plantillas ?? [] };
}

/** «Reintentar» un mensaje que WhatsApp no entregó: se envía de nuevo el mismo texto. */
export async function reintentar(datos: FormData): Promise<void> {
  const id = texto(datos, 'mensaje');
  if (!id) return;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('wa_mensajes').select('conversacion_id, texto, tipo').eq('id', id).maybeSingle();
  const m = data as { conversacion_id: string; texto: string | null; tipo: string } | null;
  if (!m?.texto || m.tipo !== 'text') return;
  await invocar({ accion: 'texto', conversacion: m.conversacion_id, texto: m.texto });
}

/** Administración: modo de envío (prueba, activo, apagado) y mensaje automático fuera de horario. */
export async function configurarEnvio(datos: FormData): Promise<void> {
  const modo = texto(datos, 'modo');
  const fuera = texto(datos, 'fuera_horario');
  await llamar('wa_configurar_envio', { p_modo: modo, p_fuera_horario: fuera == null ? null : fuera === 'si' });
}

// ── W2d: prospecto rápido, reglas de atención y respuestas rápidas ───────────────────────────

const numeroDe = (v: string | null): number | null => {
  if (!v) return null;
  const n = Number(v.replace(',', '.'));
  return Number.isFinite(n) ? n : null;
};

/** Prospecto rápido desde la conversación: la conversación pasa a «prospecto». */
export async function guardarProspecto(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  const empresa = texto(datos, 'empresa');
  if (!empresa) return { ok: false, mensaje: 'Anote la empresa o el nombre del prospecto.', campo: 'empresa', errorCampo: 'Dato obligatorio.' };
  const camiones = numeroDe(texto(datos, 'camiones'));
  if (texto(datos, 'camiones') && (camiones == null || camiones < 0)) return { ok: false, mensaje: 'Camiones al mes: anote un número.', campo: 'camiones', errorCampo: 'Número no válido.' };
  const r = await llamar('wa_guardar_prospecto', {
    p_conversacion: conv, p_empresa: empresa, p_pais: texto(datos, 'pais'), p_camiones_mes: camiones,
    p_producto: texto(datos, 'producto'), p_temperatura: texto(datos, 'temperatura') ?? 'por_aclarar', p_nota: texto(datos, 'nota'),
  });
  return r.ok ? { ok: true, mensaje: 'Prospecto guardado.' } : r;
}

const HORA = /^([01][0-9]|2[0-3]):[0-5][0-9]$/;

/** «Guardar cambios» de Reglas de atención: horario, turnos, alertas y mensaje fuera de horario. */
export async function guardarReglas(_: Resultado | null, datos: FormData): Promise<Resultado> {
  // A1: hasta dos tramos por día (mañana y tarde); el segundo es opcional.
  const horario: Record<string, [string, string][]> = {};
  for (let d = 1; d <= 7; d++) {
    if (datos.get(`cerrado_${d}`) === 'si') continue;
    const tramos: [string, string][] = [];
    for (const [a, c, obligatorio] of [[`abre_${d}`, `cierra_${d}`, true], [`abre2_${d}`, `cierra2_${d}`, false]] as const) {
      const abre = texto(datos, a);
      const cierra = texto(datos, c);
      if (!obligatorio && !abre && !cierra) continue;
      if (!abre || !cierra || !HORA.test(abre) || !HORA.test(cierra)) return { ok: false, mensaje: 'Complete las horas de apertura y cierre (o marque «Cerrado»; la tarde puede quedar vacía).', campo: a, errorCampo: 'Hora no válida.' };
      if (abre >= cierra) return { ok: false, mensaje: 'La hora de cierre debe ser después de la de apertura.', campo: c, errorCampo: 'Revise la hora.' };
      const previo = tramos.at(-1);
      if (previo && abre < previo[1]) return { ok: false, mensaje: 'La tarde debe empezar después de que cierre la mañana.', campo: a, errorCampo: 'Se superpone.' };
      tramos.push([abre, cierra]);
    }
    horario[String(d)] = tramos;
  }
  const aviso = numeroDe(texto(datos, 'aviso'));
  const escalar = numeroDe(texto(datos, 'escalar'));
  if (aviso == null || escalar == null || !Number.isInteger(aviso) || !Number.isInteger(escalar)) return { ok: false, mensaje: 'Anote los minutos de aviso y de escalada en números enteros.', campo: 'aviso', errorCampo: 'Número entero.' };
  if (escalar <= aviso) return { ok: false, mensaje: 'La escalada debe ser después del aviso.', campo: 'escalar', errorCampo: 'Más minutos que el aviso.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_guardar_reglas', {
    p_horario: horario, p_aviso_min: aviso, p_escalar_min: escalar, p_escalar_a: texto(datos, 'escalar_a'),
    p_fuera_texto: texto(datos, 'fuera_texto'), p_fuera_activo: datos.get('fuera_activo') === 'si',
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  for (let d = 1; d <= 7; d++) {
    const resp = texto(datos, `resp_${d}`);
    const resp2 = texto(datos, `resp2_${d}`);
    if (resp && resp === resp2) return { ok: false, mensaje: 'El respaldo debe ser otra persona.', campo: `resp2_${d}`, errorCampo: 'Elija a otra persona.' };
    const { error: e } = await supabase.rpc('wa_guardar_turno', { p_dia: d, p_responsable: resp, p_respaldo: resp2 });
    if (e) return { ok: false, mensaje: amable(e.message) };
  }
  revalidatePath('/comercial/whatsapp/reglas');
  refrescar();
  return { ok: true, mensaje: 'Reglas guardadas.' };
}

/** Cambio de turno por un día (o quitarlo). */
export async function guardarCambioTurno(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const fecha = texto(datos, 'fecha');
  const resp = texto(datos, 'responsable');
  if (!fecha) return { ok: false, mensaje: 'Elija el día.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!resp) return { ok: false, mensaje: 'Elija quién atiende ese día.', campo: 'responsable', errorCampo: 'Dato obligatorio.' };
  const resp2 = texto(datos, 'respaldo');
  if (resp2 === resp) return { ok: false, mensaje: 'El respaldo debe ser otra persona.', campo: 'respaldo', errorCampo: 'Elija a otra persona.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_guardar_cambio_turno', { p_fecha: fecha, p_responsable: resp, p_respaldo: resp2, p_motivo: texto(datos, 'motivo') });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/comercial/whatsapp/reglas');
  refrescar();
  return { ok: true, mensaje: 'Cambio de turno guardado.' };
}

export async function quitarCambioTurno(datos: FormData): Promise<void> {
  const fecha = texto(datos, 'fecha');
  if (!fecha) return;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_guardar_cambio_turno', { p_fecha: fecha, p_responsable: null, p_respaldo: null, p_motivo: null });
  if (error) throw new Error(mensajeError(error));
  revalidatePath('/comercial/whatsapp/reglas');
  refrescar();
}

/** Respuesta rápida nueva o editada. */
export async function guardarRespuesta(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const titulo = texto(datos, 'titulo');
  const cuerpo = texto(datos, 'texto');
  if (!titulo) return { ok: false, mensaje: 'Anote un título corto.', campo: 'titulo', errorCampo: 'Dato obligatorio.' };
  if (!cuerpo) return { ok: false, mensaje: 'Escriba el texto.', campo: 'texto', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_guardar_respuesta', {
    p_id: texto(datos, 'id'), p_titulo: titulo, p_texto: cuerpo, p_orden: numeroDe(texto(datos, 'orden')) ?? 100,
    p_activo: datos.get('activo') !== 'no',
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/comercial/whatsapp/reglas');
  refrescar();
  return { ok: true, mensaje: 'Respuesta guardada.' };
}

/** P1 · «No requiere respuesta»: quita la espera con un motivo y deja constancia en la conversación. */
export async function noRequiereRespuesta(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const motivo = texto(datos, 'motivo');
  const detalle = texto(datos, 'detalle');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!motivo) return { ok: false, mensaje: 'Elija el motivo.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  if (motivo === 'otro' && !detalle) return { ok: false, mensaje: 'Escriba el motivo.', campo: 'detalle', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_no_requiere_respuesta', { p_conversacion: conv, p_motivo: motivo, p_detalle: detalle });
  if (error) {
    return { ok: false, mensaje: error.message.includes('Could not find') || error.message.includes('does not exist')
      ? 'Falta aplicar en Supabase la migración del paquete 1 de WhatsApp (20270528000100_whatsapp_p1).' : mensajeError(error) };
  }
  refrescar();
  return { ok: true, mensaje: 'Quitada de pendientes.' };
}

// ── A1: análisis 24/7 ────────────────────────────────────────────────────────────────────────

/** Interruptor del análisis con IA y límite de gasto mensual (administración y gerencia). */
export async function configurarAnalisis(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const limite = numeroDe(texto(datos, 'limite'));
  if (limite == null || limite < 5 || limite > 500) return { ok: false, mensaje: 'El límite de gasto debe estar entre US$ 5 y US$ 500.', campo: 'limite', errorCampo: 'Entre 5 y 500.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_analisis_configurar', { p_activo: datos.get('activo') === 'si', p_limite: limite });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/comercial/whatsapp/reglas');
  refrescar();
  return { ok: true, mensaje: datos.get('activo') === 'si' ? 'Análisis encendido.' : 'Análisis apagado.' };
}

/** «¿Algo está mal? Corregir»: queda registrado para medir la calidad; si quitó la espera por error, la devuelve. */
export async function corregirAnalisis(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const id = texto(datos, 'analisis');
  if (!id) return { ok: false, mensaje: 'Falta el análisis.' };
  const r = await llamar('wa_analisis_corregir', {
    p_id: id, p_prioridad: texto(datos, 'prioridad'), p_intencion: texto(datos, 'intencion'),
    p_tipo: texto(datos, 'tipo'), p_nota: texto(datos, 'nota'),
  });
  return r.ok ? { ok: true, mensaje: 'Corrección guardada. Gracias: sirve para medir y mejorar el análisis.' } : r;
}

/** A2 · «Lo veo a las 8:00»: calla la alarma urgente de esta conversación hasta la apertura. */
export async function posponerUrgente(datos: FormData): Promise<void> {
  const conv = texto(datos, 'conversacion');
  if (conv) await llamar('wa_urgente_posponer', { p_conversacion: conv });
}

/** A2 · «No es urgente»: corrige el análisis; la alarma se cierra y no vuelve a sonar. */
export async function noEsUrgente(datos: FormData): Promise<void> {
  const id = texto(datos, 'analisis');
  if (id) await llamar('wa_analisis_corregir', { p_id: id, p_prioridad: 'normal', p_intencion: null, p_tipo: null, p_nota: 'No es urgente' });
}

/** A2 · «Enviarme un aviso de prueba» a los celulares con avisos de quien lo pide. */
export async function avisoPrueba(_: Resultado | null, _datos: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('wa_aviso_prueba');
  if (error) return { ok: false, mensaje: amable(error.message) };
  const n = Number(data ?? 0);
  return { ok: true, mensaje: `Enviado a ${n} celular${n === 1 ? '' : 'es'}. Debe llegar en menos de un minuto.` };
}

/** Entrega 1 · «Quién recibe fuera de horario»: también el resumen de las 7:30 y las alarmas de la IA. */
export async function guardarAvisos(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const reciben = datos.getAll('recibe').map(String).filter((v) => /^[0-9a-f-]{36}$/i.test(v));
  if (reciben.length === 0) return { ok: false, mensaje: 'Marque al menos una persona: si no, ningún urgente de la noche le llegaría a nadie.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('wa_avisos_guardar', { p_reciben: reciben });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/comercial/whatsapp/reglas');
  return { ok: true, mensaje: 'Guardado: los avisos fuera de horario van a las personas marcadas.' };
}

/**
 * A3 · «Cotizar con estos datos»: abre la cotización de hoy llenada con lo que la IA leyó del chat.
 * Cliente: el de la conversación; si es un prospecto, se crea el cliente como en «Cotizar» del prospecto.
 */
export async function cotizarDesdeWhatsapp(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  const supabase = await crearClienteServidor();
  const [{ data: c }, { data: pros }] = await Promise.all([
    supabase.from('wa_conversaciones').select('cliente_id').eq('id', conv).maybeSingle(),
    supabase.from('prospectos').select('id').eq('conversacion_id', conv).maybeSingle(),
  ]);
  if (!(c as { cliente_id: string | null } | null)?.cliente_id) {
    const prospecto = (pros as { id: string } | null)?.id;
    if (!prospecto) {
      return { ok: false, mensaje: 'Primero guarde el prospecto (empresa y país) aquí abajo, o una la conversación a un cliente del catálogo. Luego pulse de nuevo «Cotizar con estos datos».' };
    }
    const { error } = await supabase.rpc('prospecto_cotizar', { p_id: prospecto });
    if (error) return { ok: false, mensaje: mensajeError(error) };
  }
  refrescar();
  redirect(`/pedidos/cotizaciones/nueva?conversacion=${conv}`);
}

/** Corrección 1 · el número de la conversación como contacto de su cliente, con el nombre corregido. */
export async function nombrarContacto(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const nombre = texto(datos, 'nombre');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!nombre) return { ok: false, mensaje: 'Anote el nombre del contacto.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const r = await llamar('wa_contacto_agregar', { p_conversacion: conv, p_nombre: nombre });
  if (r.ok) revalidatePath('/catalogos');
  return r.ok ? { ok: true, mensaje: `Guardado: ${nombre} es contacto del cliente.` } : r;
}

/** «Tomar» con confirmación (revisión v2): si ya la tiene otra persona, el panel pregunta antes. */
export async function tomarConfirmando(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  const r = await llamar('wa_tomar', { p_conversacion: conv });
  return r.ok ? { ok: true, mensaje: 'Ahora es suya.' } : r;
}

/** Proveedor o transportista: vincula la conversación al transportista del catálogo (o la desvincula). */
export async function vincularTransportista(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  const t = texto(datos, 'transportista');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!t) return { ok: false, mensaje: 'Elija el transportista.', campo: 'transportista', errorCampo: 'Dato obligatorio.' };
  const r = await llamar('wa_vincular_transportista', { p_conversacion: conv, p_transportista: t === 'ninguno' ? null : t });
  return r.ok ? { ok: true, mensaje: t === 'ninguno' ? 'Desvinculada del transportista.' : 'Vinculada al transportista.' } : r;
}

/** Entrega 2: vuelve a analizar los mensajes que la IA no pudo leer tras 3 intentos. */
export async function reintentarAnalisis(_: Resultado | null, datos: FormData): Promise<Resultado> {
  const conv = texto(datos, 'conversacion');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  const r = await llamar('wa_analisis_reintentar', { p_conversacion: conv });
  return r.ok ? { ok: true, mensaje: 'Se vuelve a analizar en el próximo minuto.' } : r;
}
