'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import { mensajeLlamada, reglasDesdeFormulario } from '@/lib/atencionComercial';
import { mensajeError } from '@/lib/errores';

/**
 * Atención comercial (encargo v3.1, PR 2): solicitudes, llamadas, rescate y reglas de atención.
 * Todas pasan por funciones de la base que revisan el perfil y el acceso (errcode 42501). Ninguna envía WhatsApp.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const amable = (m: string) => (m.includes('Could not find') || m.includes('does not exist')
  ? 'Falta aplicar en Supabase la migración de atención comercial (20271006000100).'
  : mensajeError(m));
const refrescar = () => {
  for (const r of ['/comercial/whatsapp', '/comercial/atencion', '/comercial/llamadas', '/comercial/rescate', '/comercial/tareas']) revalidatePath(r);
};

async function llamar(fn: string, args: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(fn, args);
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  return { ok: true, mensaje: ok };
}

/** «Precio enviado»: cierra el plazo de precio y, si se elige, vincula la cotización. */
export async function solicitudPrecioEnviado(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'solicitud');
  if (!id) return { ok: false, mensaje: 'Falta la solicitud.' };
  return llamar('wa_solicitud_precio_enviado', { p_id: id, p_cotizacion: texto(f, 'cotizacion'), p_nota: texto(f, 'nota') }, 'Precio enviado registrado.');
}

/** «Pedir dato»: la única pausa del plazo de precio; se reanuda cuando el cliente vuelve a escribir. */
export async function solicitudPedirDato(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'solicitud');
  const dato = texto(f, 'dato');
  if (!id) return { ok: false, mensaje: 'Falta la solicitud.' };
  if (!dato) return { ok: false, mensaje: 'Escriba qué dato le pidió al cliente.', campo: 'dato', errorCampo: 'Dato obligatorio.' };
  return llamar('wa_solicitud_pedir_dato', { p_id: id, p_dato: dato }, 'Plazo en pausa hasta que el cliente responda.');
}

/** Postergar, Perdida, Descartada o Pedido: ningún cierre pasa sin motivo (lo revisa la base). */
export async function solicitudCerrar(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'solicitud');
  const estado = texto(f, 'estado');
  if (!id) return { ok: false, mensaje: 'Falta la solicitud.' };
  if (estado === 'postergada' && !texto(f, 'fecha')) return { ok: false, mensaje: 'Elija la fecha para retomarla.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (estado === 'perdida' && !texto(f, 'motivo')) return { ok: false, mensaje: 'Elija el motivo de la pérdida.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const ok = estado === 'postergada' ? 'Solicitud postergada.' : estado === 'perdida' ? 'Solicitud cerrada como perdida.'
    : estado === 'pedido' ? 'Solicitud cerrada con pedido.' : 'Solicitud descartada.';
  return llamar('wa_solicitud_cerrar', {
    p_id: id, p_estado: estado, p_motivo: texto(f, 'motivo'), p_nota: texto(f, 'nota'), p_fecha_postergada: texto(f, 'fecha'),
  }, ok);
}

/** «Nueva solicitud» a mano (por ejemplo, si la IA no la clasificó). */
export async function solicitudNueva(_: Resultado | null, f: FormData): Promise<Resultado> {
  const conv = texto(f, 'conversacion');
  const intencion = texto(f, 'intencion');
  if (!conv) return { ok: false, mensaje: 'Falta la conversación.' };
  if (!intencion) return { ok: false, mensaje: 'Elija qué pide el cliente.', campo: 'intencion', errorCampo: 'Dato obligatorio.' };
  return llamar('wa_solicitud_nueva', { p_conversacion: conv, p_intencion: intencion, p_nota: texto(f, 'nota') }, 'Solicitud creada.');
}

/** «Tomarla» o «Pasar a suplente»: con la versión, para que una sola persona quede activa. */
export async function solicitudPasar(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'solicitud');
  const version = Number(texto(f, 'version'));
  let usuario = texto(f, 'usuario');
  if (!id || !Number.isInteger(version)) return { ok: false, mensaje: 'Falta la solicitud.' };
  if (usuario === 'yo') {
    const supabase = await crearClienteServidor();
    const { data } = await supabase.auth.getClaims();
    usuario = data?.claims.sub ?? null;
  }
  if (!usuario) return { ok: false, mensaje: 'Elija a quién pasarla.', campo: 'usuario', errorCampo: 'Dato obligatorio.' };
  return llamar('wa_solicitud_pasar', { p_id: id, p_usuario: usuario, p_version: version },
    texto(f, 'usuario') === 'yo' ? 'Ahora la atiende usted.' : 'Solicitud pasada.');
}

/** La hora del formulario (datetime-local) es de La Paz (UTC−4, sin horario de verano). */
const deLaPaz = (v: string | null) => (v && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v) ? `${v}:00-04:00` : null);

/** «Registrar llamada»: atendida o perdida; «pidió precio» abre una solicitud de precio. */
export async function registrarLlamada(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo = texto(f, 'tipo');
  if (tipo !== 'recibida' && tipo !== 'perdida') return { ok: false, mensaje: 'Elija si la llamada fue atendida o perdida.', campo: 'tipo', errorCampo: 'Dato obligatorio.' };
  const pidio = f.get('pidio_precio') === 'si';
  const supabase = await crearClienteServidor();
  const { data: id, error } = await supabase.rpc('llamada_registrar', {
    p_tipo: tipo, p_nombre: texto(f, 'nombre'), p_numero: texto(f, 'numero'), p_cliente: texto(f, 'cliente'),
    p_prospecto: texto(f, 'prospecto'), p_conversacion: texto(f, 'conversacion'), p_producto: texto(f, 'producto'),
    p_nota: texto(f, 'nota'), p_pidio_precio: pidio, p_momento: deLaPaz(texto(f, 'momento')),
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar();
  // C9: el mensaje dice lo que la base hizo (tarea creada o no; solicitud nueva o insistencia en la abierta).
  const { data: llamada } = await supabase.from('llamadas_comerciales')
    .select('tarea_id, solicitud_id, creado_en').eq('id', id as string).maybeSingle();
  let solicitud: 'nueva' | 'insistencia' | null = null;
  if (llamada?.solicitud_id) {
    const { data: sol } = await supabase.from('wa_solicitudes').select('creado_en').eq('id', llamada.solicitud_id).maybeSingle();
    // La solicitud nueva nace en la misma transacción que la llamada; la insistencia es de antes.
    solicitud = sol && new Date(sol.creado_en) < new Date(llamada.creado_en) ? 'insistencia' : 'nueva';
  }
  return { ok: true, mensaje: mensajeLlamada({ tipo, pidioPrecio: pidio, tareaCreada: !!llamada?.tarea_id, solicitud, leida: !!llamada }) };
}

/** «Devuelta»: registra la devolución y cierra la tarea «Devolver llamada». */
export async function devolverLlamada(_: Resultado | null, f: FormData): Promise<Resultado> {
  const id = texto(f, 'llamada');
  if (!id) return { ok: false, mensaje: 'Falta la llamada.' };
  return llamar('llamada_devuelta', { p_id: id, p_nota: texto(f, 'nota') }, 'Llamada devuelta.');
}

/** Rescate: solo registra qué se hizo con la consulta antigua. No envía nada. */
export async function registrarRescate(_: Resultado | null, f: FormData): Promise<Resultado> {
  const conv = texto(f, 'conversacion');
  const fecha = texto(f, 'fecha');
  const resultado = texto(f, 'resultado');
  if (!conv || !fecha) return { ok: false, mensaje: 'Falta la consulta.' };
  if (!resultado) return { ok: false, mensaje: 'Elija el resultado.', campo: 'resultado', errorCampo: 'Dato obligatorio.' };
  return llamar('wa_rescate_registrar', { p_conversacion: conv, p_fecha: fecha, p_resultado: resultado, p_nota: texto(f, 'nota') }, 'Resultado guardado.');
}

/** Reglas de atención comercial (solo administración y gerencia; la base lo exige). */
export async function guardarReglasAtencion(_: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data: actual } = await supabase.rpc('wa_reglas_atencion');
  const lim = (actual ?? {}) as { alerta_min?: number; escalar_min?: number };
  const personas = f.getAll('relevo_a').map((v) => (typeof v === 'string' ? v.trim() : '')).filter(Boolean);
  const r = reglasDesdeFormulario((k) => texto(f, k), personas, { aviso: Number(lim.alerta_min ?? 15), escalar: Number(lim.escalar_min ?? 30) });
  if (!r.ok) return { ok: false, mensaje: r.mensaje, campo: r.campo, errorCampo: r.mensaje };
  return llamar('wa_guardar_reglas_atencion', { p: r.valor }, 'Reglas de atención guardadas.');
}
