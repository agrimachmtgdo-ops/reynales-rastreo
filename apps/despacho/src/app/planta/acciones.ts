'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { cookies } from 'next/headers';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { ResultadoFormulario } from '@/componentes/errorCampo';

/**
 * Resultado de las acciones de planta. C5, para la cola de la tableta:
 * - pidePin: falta o venció la firma del jefe (o el PIN no es correcto): la tableta pide el PIN de nuevo.
 * - sinSesion: la sesión venció o no tiene permiso: la cola se detiene sin marcar nada y avisa «inicie sesión».
 */
type Resultado = ResultadoFormulario & { pidePin?: boolean; sinSesion?: boolean };
import { COOKIE_FIRMA_JEFE, leerFirmaVigente } from '@/lib/firmaJefe';
import { SELECT_EVENTO, kgTexto, leerEnProceso, leerHorometros, leerLecturas, mensajePin, type EventoTurno, type RespuestaPin } from '@/lib/turnos';
import { avisoRegistro } from '@/lib/turnoPlanta';
import { textoCascada, type AsientoCierre } from '@/lib/estimado';
import { leerKg } from '@/lib/pesos';
import { horaLocalAIso } from '@/lib/borradorMermas';
import { netoPesaje, pesoCierre, type ResumenCierre } from '@/lib/cierreCaptura';
import { mensajeError } from '@/lib/errores';
import { resumenPersonal, type FilaPersonal } from '@/lib/personalTurno';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function errorBase(error: { code?: string; message: string }): Resultado {
  if (error.code === 'PGRST202' || error.code === '42883') {
    return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
  }
  // Turnos · E0: un 42501 con texto propio de la base («Usted registró este turno…», «Solo producción…») es una
  // regla del negocio y se muestra tal cual. Solo el rechazo genérico de Postgres («permission denied…», sesión
  // vencida que llega como anónimo) o un JWT vencido se tratan como sesión.
  const sinPermisoGenerico = error.code === '42501' && /^permission denied/i.test(error.message);
  if (sinPermisoGenerico || error.code === 'PGRST301' || error.code === 'PGRST303' || /jwt/i.test(error.message)) {
    return { ok: false, mensaje: 'La sesión venció o no tiene permiso: inicie sesión de nuevo.', sinSesion: true };
  }
  return { ok: false, mensaje: mensajeError(error) };
}

/** ¿El PIN se puede volver a pedir (incorrecto o firma vencida)? Bloqueado o jefe inactivo no. */
const repidePin = (r: RespuestaPin) => r.estado === 'pin_incorrecto' || r.estado === 'firma_vencida';

/** Firma común: jefe y PIN. */
function firma(f: FormData): { jefe: string; pin: string } | Resultado {
  const jefe = texto(f, 'jefe_id');
  if (!jefe) return { ok: false, mensaje: 'Elija el jefe de turno.', campo: 'jefe_id', errorCampo: 'Dato obligatorio.' };
  const pin = texto(f, 'pin');
  if (!pin || !/^[0-9]{4,8}$/.test(pin)) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 8 números).', campo: 'pin', errorCampo: 'De 4 a 8 números.' };
  return { jefe, pin };
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: abre el turno de una línea con la firma del jefe y las lecturas de energía. */
export async function abrirTurno(lineaId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const turno = texto(f, 'turno_id');
  if (!turno) return { ok: false, mensaje: 'Elija el turno.', campo: 'turno_id', errorCampo: 'Dato obligatorio.' };
  const { lecturas, error: errLectura } = leerLecturas(f);
  if (errLectura) return { ok: false, mensaje: 'Escriba la lectura del medidor tal como aparece (solo números).', campo: errLectura.campo, errorCampo: 'Revise la lectura.' };
  const fir = firma(f);
  if ('ok' in fir) return fir;
  // Turno atrasado: el formulario «Registrar turno atrasado» manda el motivo.
  const motivoTardio = texto(f, 'motivo_tardio');
  if (f.has('motivo_tardio') && (!motivoTardio || motivoTardio.length < 5)) {
    return { ok: false, mensaje: 'Escriba por qué se registra tarde el turno.', campo: 'motivo_tardio', errorCampo: 'Al menos 5 letras.' };
  }
  if (f.has('motivo_tardio') && !/^\d{4}-\d{2}-\d{2}$/.test(texto(f, 'fecha') ?? '')) {
    return { ok: false, mensaje: 'Elija la fecha del turno atrasado.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  }

  const supabase = await crearClienteServidor();
  // J2a: revisa la asistencia antes de abrir (así un dato que falta no deja el turno abierto sin su equipo).
  const personal = leerPersonal(f);
  if (personal && personal.lista.length) {
    const { data: pl } = await supabase.from('turnos_plantilla').select('hora_inicio, hora_fin').eq('id', turno).maybeSingle();
    const h = pl as { hora_inicio: string; hora_fin: string } | null;
    const errores = h ? resumenPersonal(personal.lista as FilaPersonal[], h.hora_inicio.slice(0, 5), h.hora_fin.slice(0, 5)).errores : [];
    if (errores.length) return { ok: false, mensaje: `Revise el equipo y las horas: ${errores[0]}` };
  }
  const { data, error } = await supabase.rpc('abrir_turno', {
    p_linea: lineaId, p_turno: turno, p_fecha: texto(f, 'fecha'), p_jefe: fir.jefe, p_pin: fir.pin, p_lecturas: lecturas,
    // T2a: el jefe que abre recibe la línea del turno anterior (leyó las novedades).
    p_recibe: f.get('recibe') === 'si',
    ...(motivoTardio ? { p_motivo_tardio: motivoTardio.slice(0, 250) } : {}),
  });
  if (error) return errorBase(error);
  const r = data as RespuestaPin;
  const m = mensajePin(r);
  if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' };
  revalidatePath('/planta');
  revalidatePath('/produccion/turnos');
  // J2a: equipo y asistencia del turno. El turno ya quedó abierto: si esto falla, se corrige en la ficha del turno.
  if (personal && personal.lista.length) {
    const { error: errPer } = await supabase.rpc('fijar_personal_turno', { p_turno: r.turno_id, p_equipo: personal.equipo, p_personal: personal.lista });
    if (errPer) redirect(`/planta/${r.turno_id}?personal=${encodeURIComponent(mensajeError(errPer).slice(0, 200))}`);
  }
  redirect(`/planta/${r.turno_id}`);
}

/** J2a: equipo (equipo_id) y lista de personas (personal, JSON) del formulario. Null si el formulario no los trae. */
function leerPersonal(f: FormData): { equipo: string | null; lista: unknown[] } | null {
  const crudo = texto(f, 'personal');
  if (crudo == null) return null;
  try {
    const lista = JSON.parse(crudo) as unknown;
    return Array.isArray(lista) ? { equipo: texto(f, 'equipo_id'), lista } : null;
  } catch {
    return null;
  }
}

/** J2a: corrige el equipo y la asistencia de un turno (abierto, o cerrado en corrección / por producción). */
export async function guardarPersonalTurno(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const personal = leerPersonal(f);
  if (!personal || !personal.lista.length) return { ok: false, mensaje: 'Anote al menos una persona en el turno.' };
  const supabase = await crearClienteServidor();
  const datos = { p_turno: turnoId, p_equipo: personal.equipo, p_personal: personal.lista };
  // Turno ya firmado: va con el motivo de la corrección. Sin la migración 20280819000100, se guarda como antes.
  const motivo = texto(f, 'motivo_personal');
  let { data, error } = await supabase.rpc(motivo ? 'corregir_personal_turno' : 'fijar_personal_turno', motivo ? { ...datos, p_motivo: motivo } : datos);
  if (error?.code === 'PGRST202' && motivo) ({ data, error } = await supabase.rpc('fijar_personal_turno', datos));
  if (error) return errorBase(error);
  const r = data as { personas: number; horas_hombre: number };
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: `Guardado: ${r.personas} ${r.personas === 1 ? 'persona' : 'personas'}, ${String(r.horas_hombre).replace('.', ',')} horas-hombre.` };
}

/**
 * J3: borrador de mermas del turno (líneas con cierre del día). Campos borrador_<motivo_id> con la cantidad
 * (big bag por cuartos o n.º de bolsas). No mueve inventario: reparte el peso del cierre del día entre los turnos.
 */
export async function guardarBorradorMermas(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const items: { motivo_id: string; cantidad: number }[] = [];
  for (const [k, v] of f.entries()) {
    if (!k.startsWith('borrador_') || typeof v !== 'string') continue;
    const n = Number(v.replace(',', '.'));
    if (!Number.isFinite(n) || n < 0) return { ok: false, mensaje: 'Revise las cantidades del borrador.' };
    items.push({ motivo_id: k.slice(9), cantidad: n });
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_borrador_mermas', { p_turno: turnoId, p_items: items });
  if (error) return errorBase(error);
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath(`/planta/${turnoId}/cerrar`);
  revalidatePath('/produccion/turnos/cierre');
  return { ok: true, mensaje: 'Borrador de mermas guardado. Se puede corregir hasta que se registre el cierre del día.' };
}

/**
 * Cierra y entrega el turno: lecturas finales, novedades y firma del jefe que cierra.
 * C5: lleva el identificador del envío (`uid`) que genera la pantalla; si la respuesta se pierde y se
 * reintenta (o lo envía la cola al volver la señal), la base no lo registra dos veces.
 */
/** P4 · Llenado en cascada al cerrar (harina estimada): silos por los que pasó y si quedaron todos llenos. */
type SiloLleno = { cascada: string[]; llenos: boolean; lineaId: string };

async function cerrarTurnoNucleo(turnoId: string, f: FormData): Promise<Resultado & { siloLleno?: SiloLleno }> {
  const { lecturas: medidor, error: errLectura } = leerLecturas(f);
  if (errLectura) return { ok: false, mensaje: 'Escriba la lectura final del medidor (solo números).', campo: errLectura.campo, errorCampo: 'Revise la lectura.' };
  // Plan harina: horómetro de cada extrusora al cerrar (las horas de marcha y la energía salen de ahí).
  const { lecturas: horometros, error: errHoro } = leerHorometros(f);
  if (errHoro) return { ok: false, mensaje: 'Escriba la lectura del horómetro (horas, con coma decimal; ej. 4.523,6).', campo: errHoro.campo, errorCampo: 'Revise la lectura.' };
  const lecturas: Record<string, unknown>[] = medidor.map((m) => ({ ...m }));
  for (const h of horometros) {
    const m = lecturas.find((x) => x.equipo_id === h.equipo_id);
    if (m) Object.assign(m, h); else lecturas.push({ ...h });
  }
  const novedades = texto(f, 'novedades');
  if (novedades && novedades.length > 1000) return { ok: false, mensaje: 'Las novedades van hasta 1.000 letras.', campo: 'novedades', errorCampo: 'Demasiado largo.' };
  const proceso = leerEnProceso(f);
  if (proceso.error) return { ok: false, mensaje: 'Escriba los kg en proceso como número (de 0 a 100.000).', campo: proceso.error.campo, errorCampo: 'Revise los kg.' };
  const fir = firma(f);
  if ('ok' in fir) return fir;
  const uid = texto(f, 'uid');
  if (uid && !/^[0-9a-f-]{36}$/i.test(uid)) return { ok: false, mensaje: 'Falta el identificador del cierre. Recargue la pantalla.' };

  const supabase = await crearClienteServidor();
  // Reintento de un cierre que ya llegó: no se vuelve a guardar nada.
  if (uid) {
    const { data: previo } = await supabase.from('turnos_planta').select('cierre_uid').eq('id', turnoId).maybeSingle();
    if ((previo as { cierre_uid?: string | null } | null)?.cierre_uid === uid) return { ok: true, mensaje: 'Turno cerrado.' };
  }
  // E3 (M1): turno de harina abierto tarde → hora desde la que corrió la línea (el estimado cuenta desde ahí).
  const fijaMarcha = f.has('marcha_desde');
  const hora = fijaMarcha ? texto(f, 'marcha_desde') : null;
  if (hora && !/^([01]\d|2[0-3]):[0-5]\d$/.test(hora)) return { ok: false, mensaje: 'Escriba la hora como HH:MM (por ejemplo 08:40).', campo: 'marcha_desde', errorCampo: 'Hora HH:MM.' };
  // Plan de datos reales (16-dic): horas efectivas de cada extrusora anotadas al cerrar (mientras no funcione el
  // horómetro automático).
  const horas = leerHorasEfectivas(f);
  if ('ok' in horas) return horas;
  // Auditoría de turnos · Fase A: la base verifica el PIN y que el turno siga abierto ANTES de guardar la marcha y las
  // horas, y todo va en una sola operación: con un PIN incorrecto, un cierre que falla o un cierre en cola que llega
  // tarde (turno ya cerrado por otro equipo) no queda nada guardado. Lo «en proceso» también se guarda dentro (T1b).
  const { data, error } = await supabase.rpc('cerrar_turno_con_horas', {
    p_turno: turnoId, p_jefe: fir.jefe, p_pin: fir.pin, p_novedades: novedades, p_lecturas: lecturas, p_uid: uid || null,
    p_en_proceso: proceso.anotado ? proceso.items : null,
    p_fijar_marcha: fijaMarcha, p_marcha: hora || null, p_horas: horas.length ? horas : null,
  });
  if (error) {
    // El rechazo deshizo la operación: se anota aparte lo que se escribió (nunca el PIN). Si esto falla, no cambia la respuesta.
    if (error.code === 'P0001') await supabase.rpc('anotar_cierre_rechazado', { p_turno: turnoId, p_jefe: fir.jefe, p_mensaje: error.message, p_marcha: hora || null, p_horas: horas });
    const r = errorBase(error);
    return /hora de marcha/i.test(error.message) ? { ...r, campo: 'marcha_desde', errorCampo: 'Revise la hora.' } : r;
  }
  const r = data as RespuestaPin;
  const m = mensajePin(r);
  if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.', pidePin: repidePin(r) };
  revalidatePath('/planta');
  revalidatePath('/produccion/turnos');
  // P4 · regla de planta: la harina pasa sola de un silo al siguiente; solo se avisa si todos quedaron llenos.
  const asiento = (data as { asiento?: AsientoCierre } | null)?.asiento;
  const cascada = (asiento?.reparto ?? []).map((r) => r.silo);
  const llenos = !!(asiento?.todos_llenos ?? asiento?.sobre_capacidad);
  if (asiento && (llenos || cascada.length > 1)) {
    const { data: tl } = await supabase.from('turnos_planta').select('linea_id').eq('id', turnoId).maybeSingle();
    return {
      ok: true,
      mensaje: llenos
        ? `Turno cerrado. Los silos de harina quedaron llenos (${asiento.silo ?? ''} con ${kgTexto(Number(asiento.saldo_silo_kg ?? 0))}): envase desde silo antes del próximo turno.`
        : `Turno cerrado. La harina pasó sola de ${textoCascada(asiento.reparto)}.`,
      siloLleno: tl?.linea_id ? { cascada, llenos, lineaId: tl.linea_id as string } : undefined,
    };
  }
  return { ok: true, mensaje: 'Turno cerrado.' };
}

export async function cerrarTurno(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const r = await cerrarTurnoNucleo(turnoId, f);
  if (!r.ok) return r;
  if (r.siloLleno) {
    const q = new URLSearchParams({ cerrado: turnoId, silo_linea: r.siloLleno.lineaId });
    if (r.siloLleno.cascada.length) q.set('cascada', r.siloLleno.cascada.join(','));
    if (r.siloLleno.llenos) q.set('llenos', '1');
    redirect(`/planta?${q.toString()}`);
  }
  redirect(`/planta?cerrado=${turnoId}`);
}

/** C5 · El cierre que quedó en la cola de la tableta (sin señal): los mismos datos, sin saltar de pantalla. */
export async function cerrarTurnoEnCola(turnoId: string, entradas: [string, string][], pin: string): Promise<Resultado> {
  const f = new FormData();
  for (const [k, v] of entradas) if (k !== 'pin') f.append(k, v);
  f.set('pin', pin);
  const { siloLleno: _lleno, ...r } = await cerrarTurnoNucleo(turnoId, f);
  return r;
}

/** Producto en proceso al abrir (T1b): reemplaza lo que dejó el turno anterior. */
export async function guardarEnProcesoApertura(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const proceso = leerEnProceso(f);
  if (proceso.error) return { ok: false, mensaje: 'Escriba los kg en proceso como número (de 0 a 100.000).', campo: proceso.error.campo, errorCampo: 'Revise los kg.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_en_proceso', { p_turno: turnoId, p_momento: 'apertura', p_items: proceso.items });
  if (error) return errorBase(error);
  revalidatePath(`/planta/${turnoId}`);
  const total = Number((data as { total_kg?: number } | null)?.total_kg ?? 0);
  return { ok: true, mensaje: `Guardado: ${Math.round(total).toLocaleString('es-BO')} kg en proceso al abrir.` };
}

/** Muestra de 5 sacos del turno (T1b): el promedio corrige los sacos de esa presentación en el balance. */
export async function registrarMuestra(turnoId: string, datos: { uid: string; presentacion: string; pesos: number[] }): Promise<Resultado> {
  if (!/^[0-9a-f-]{36}$/i.test(datos.uid)) return { ok: false, mensaje: 'Falta el identificador del evento. Recargue la pantalla.' };
  if (datos.pesos.length !== 5 || datos.pesos.some((p) => !Number.isFinite(p))) return { ok: false, mensaje: 'Escriba el peso de los 5 sacos.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_muestra_sacos', { p_turno: turnoId, p_datos: datos });
  if (error) return errorBase(error);
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath(`/planta/${turnoId}/envasar`);
  return { ok: true, mensaje: 'Muestra registrada.' };
}

/** PRODUCCIÓN O ADMINISTRADOR: aprueba un turno cerrado. */
export async function aprobarTurno(turnoId: string, _?: Resultado | null, f?: FormData): Promise<Resultado> {
  // Turnos v3: fuera de la tolerancia, la base exige el motivo (queda quién aprobó y por qué).
  // Turnos E0: también cuando el administrador aprueba un turno que él mismo registró.
  const motivo = f ? texto(f, 'motivo') : null;
  if (f?.has('motivo') && (!motivo || motivo.length < 5)) {
    return { ok: false, mensaje: 'Escriba el motivo de la aprobación: queda con su nombre en el historial.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_turno', { p_turno: turnoId, p_motivo: motivo ? motivo.slice(0, 300) : null });
  if (error) return errorBase(error);
  revalidatePath('/produccion/turnos');
  revalidatePath(`/produccion/turnos/${turnoId}`);
  return { ok: true, mensaje: motivo ? 'Turno aprobado con motivo.' : 'Turno aprobado.' };
}

/** GERENCIA O ADMINISTRADOR: aprueba un turno histórico sin horas. La base limita la lista y exige todos los demás controles. */
export async function aprobarTurnoExcepcional(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo') ?? '';
  if (motivo.length < 20) return { ok: false, mensaje: 'Escriba el motivo de la excepción (al menos 20 letras).', campo: 'motivo', errorCampo: 'Al menos 20 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_turno_excepcional', {
    p_turno: turnoId, p_motivo: motivo, p_respaldo: texto(f, 'respaldo') || null, p_archivo: texto(f, 'archivo') || null,
  });
  if (error) return errorBase(error);
  revalidatePath('/produccion/turnos');
  revalidatePath('/produccion/turnos/excepciones');
  revalidatePath(`/produccion/turnos/${turnoId}`);
  return { ok: true, mensaje: 'Turno aprobado por excepción. Sus horas quedan como «Sin registro histórico».' };
}

/** Corregir (reabrir con motivo) 2 horas: el ADMINISTRADOR siempre; PRODUCCIÓN un turno sin aprobar dentro del plazo (sigue cerrado; la línea no se bloquea). */
export async function reabrirTurno(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se corrige el turno.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reabrir_turno', { p_turno: turnoId, p_motivo: motivo.slice(0, 300) });
  if (error) return errorBase(error);
  revalidatePath('/produccion/turnos');
  revalidatePath(`/produccion/turnos/${turnoId}`);
  revalidatePath('/planta');
  revalidatePath(`/planta/${turnoId}`);
  return { ok: true, mensaje: 'Turno en corrección por 2 horas: se pueden agregar o anular registros. Después vuelve a «Por aprobar».' };
}

/** T2a: termina la corrección antes de las 2 horas; el turno queda «Por aprobar». */
/** J2c · SUPERVISOR: devuelve un turno cerrado al jefe con una observación; el jefe tiene 12 h para corregir. */
export async function devolverTurno(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const obs = texto(f, 'observacion');
  if (!obs || obs.length < 10) return { ok: false, mensaje: 'Escriba la observación para el jefe (al menos 10 letras).', campo: 'observacion', errorCampo: 'Al menos 10 letras.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('devolver_turno', { p_turno: turnoId, p_observacion: obs.slice(0, 500) });
  if (error) return errorBase(error);
  const hasta = (data as { hasta?: string } | null)?.hasta;
  revalidatePath(`/produccion/turnos/${turnoId}`);
  revalidatePath('/produccion/turnos');
  revalidatePath(`/planta/${turnoId}`);
  return { ok: true, mensaje: `Devuelto al jefe${hasta ? `: tiene hasta las ${new Date(hasta).toLocaleTimeString('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: 'America/La_Paz' })} para corregir` : ''}.` };
}

/** Cancela un turno abierto por error (administrador o producción). Con registros vigentes la base no lo permite y dice cuáles son. */
export async function cancelarTurno(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 10) return { ok: false, mensaje: 'Escriba por qué se cancela el turno (al menos 10 letras).', campo: 'motivo', errorCampo: 'Al menos 10 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cancelar_turno', { p_turno: turnoId, p_motivo: motivo.slice(0, 300) });
  if (error) return errorBase(error);
  revalidatePath('/produccion/turnos');
  revalidatePath('/planta');
  redirect('/produccion/turnos?estado=cancelado&hecho=1');
}

export async function terminarCorreccion(turnoId: string, _?: Resultado | null, _f?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('terminar_correccion', { p_turno: turnoId });
  if (error) return errorBase(error);
  revalidatePath('/produccion/turnos');
  revalidatePath(`/produccion/turnos/${turnoId}`);
  revalidatePath(`/planta/${turnoId}`);
  return { ok: true, mensaje: 'Corrección terminada. El turno queda «Por aprobar».' };
}

/** T2a: PRODUCCIÓN O ADMINISTRADOR desbloquean el PIN de un jefe de turno (queda quién y cuándo). */
export async function desbloquearPin(jefeId: string, _?: Resultado | null, _f?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('desbloquear_pin_jefe', { p_jefe: jefeId });
  if (error) return errorBase(error);
  revalidatePath('/catalogos/planta');
  return { ok: true, mensaje: 'PIN desbloqueado.' };
}

/** Lo que la tableta manda al registrar un evento (lo arma la pantalla Registrar). */
export interface EventoNuevo {
  uid: string; tipo: 'consumo' | 'merma' | 'parada' | 'humedad' | 'energia' | 'nota';
  kg?: number | null; silo_id?: string | null; lote_id?: string | null; clase?: string | null; etapa_id?: string | null;
  equipo_id?: string | null; motivo_id?: string | null; minutos?: number | null; valor?: number | null; estimada?: boolean; nota?: string | null;
  /** Merma: la base toma siempre el grupo del motivo (M1); se ignora si llega. */
  destino?: string | null;
  /** Parada (T2c): tipo y horas «09:15» de La Paz; sin fin, la parada queda abierta. */
  parada_tipo?: 'planificada' | 'no_planificada' | 'externa'; inicio?: string | null; fin?: string | null;
  /** Producción · Fase 2: hora real «09:15» de La Paz, si el hecho pasó antes de cargarlo. */
  hora_real?: string | null;
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: registra un evento del turno. Un envío repetido (mismo uid) no se duplica. */
export async function registrarEvento(turnoId: string, evento: EventoNuevo, contexto?: { linea?: string | null; punto?: string | null; origen?: { dispositivo: string | null; anotado_en: string; usuario: string | null } }): Promise<Resultado & { retenido?: boolean }> {
  if (!/^[0-9a-f-]{36}$/i.test(evento.uid)) return { ok: false, mensaje: 'Falta el identificador del evento. Recargue la pantalla.' };
  const supabase = await crearClienteServidor();
  const origen = contexto?.origen;
  // Etapa 02: un consumo o una merma de antes de un corte de inventario que llega después espera su regularización.
  if (evento.tipo === 'consumo' || evento.tipo === 'merma') {
    const { data: ret, error: e } = await supabase.rpc('op_corte_retener', { p_turno: turnoId, p_evento: { ...evento, ...(origen ?? {}) } });
    if (e && e.code !== 'PGRST202' && e.code !== '42883') return errorBase(e);
    if ((ret as { retenido?: boolean } | null)?.retenido) {
      revalidatePath(`/planta/${turnoId}`);
      return { ok: true, retenido: true, mensaje: 'Recibido. Es de antes del corte del inventario: no cambia las existencias hasta que Producción lo compare con el conteo.' };
    }
  }
  const { data, error } = await supabase.rpc('registrar_evento_turno', { p_turno: turnoId, p_evento: evento });
  if (error) return errorBase(error);
  // De qué equipo salió y cuándo se anotó. Es información: si no se guarda, el registro vale igual.
  if (origen?.dispositivo) await supabase.rpc('op_turno_origen_informar', { p_turno: turnoId, p_evento: { uid: evento.uid, ...origen } });
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath('/produccion/turnos');
  // Aviso completo (observación 15): qué, cuánto, motivo, dónde y en qué lote quedó, leído de lo que guardó la base.
  let mensaje = 'Registrado.';
  const eventoId = (data as { evento_id?: string } | null)?.evento_id;
  if (eventoId) {
    const { data: e } = await supabase.from('eventos_turno').select(SELECT_EVENTO).eq('id', eventoId).maybeSingle();
    const ev = e as unknown as (EventoTurno & { lote_id?: string | null }) | null;
    if (ev) {
      const hora = (iso?: string | null) => (iso ? new Date(iso).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false }) : null);
      mensaje = avisoRegistro({
        tipo: ev.tipo, kg: ev.kg, valor: ev.valor, minutos: ev.minutos, clase: ev.clase, destino: ev.destino,
        motivo: ev.motivo?.nombre, etapa: ev.etapa?.nombre, equipo: ev.equipo?.nombre, silo: ev.silo?.codigo,
        lote: ev.tipo === 'consumo' ? (ev.detalle ?? []).map((d) => d.codigo).join(' y ') || null : ev.lote_id ? ev.detalle?.[0]?.codigo ?? null : null,
        linea: contexto?.linea, punto: contexto?.punto,
        inicio: hora(ev.parada_inicio), fin: hora(ev.parada_fin), inicioPedido: evento.tipo === 'parada' && evento.inicio ? evento.inicio.padStart(5, '0') : null,
      });
    }
  }
  // Auditoría de turnos · Fase B: el aditivo pesado pasó el saldo del sistema; se avisa cuánto falta registrar.
  const aviso = (data as { aviso?: string } | null)?.aviso;
  if (aviso) mensaje = `${mensaje} ${aviso}`;
  return { ok: true, mensaje };
}

/** T2c: termina una parada abierta a la hora escrita («09:15») o ahora. */
export async function terminarParada(turnoId: string, eventoId: string, fin: string | null): Promise<Resultado> {
  if (fin && !/^\d{1,2}:\d{2}$/.test(fin)) return { ok: false, mensaje: 'Escriba la hora como 09:15.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('terminar_parada', { p_evento: eventoId, p_fin: fin || null });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
    return errorBase(error);
  }
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath(`/produccion/turnos/${turnoId}`);
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Parada terminada.' };
}

/** Anula un evento con motivo (un consumo devuelve los kg a sus lotes). */
export async function anularEvento(eventoId: string, turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba por qué se anula (ej. un cero de más).', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  // Producción fase 3: con «Anular con la firma del jefe» encendido, el formulario trae jefe y PIN.
  let firmaAnula: { jefe: string; pin: string } | null = null;
  if (f.has('jefe_id')) {
    const fir = firma(f);
    if ('ok' in fir) return fir;
    firmaAnula = fir;
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('anular_evento_turno', {
    p_evento: eventoId, p_motivo: motivo.slice(0, 300), ...(firmaAnula ? { p_jefe: firmaAnula.jefe, p_pin: firmaAnula.pin } : {}),
  });
  if (error) return errorBase(error);
  const r = data as RespuestaPin | null;
  const aviso = r ? mensajePin(r) : null;
  if (aviso) return { ok: false, mensaje: aviso, ...(repidePin(r!) ? { campo: 'pin', errorCampo: 'Revise el PIN.' } : {}) };
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath(`/produccion/turnos/${turnoId}`);
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Anulado.' };
}

export interface EnvasadoNuevo {
  uid: string; producto_id: string; presentacion: string; unidades?: number | null; kg?: number | null; jefe_id: string;
  /** Vacío si el jefe tiene una firma vigente en este navegador (T2a). */
  pin: string; nota?: string | null;
  /** Big bag (T1b): peso de balanza; sin él queda «nominal». */
  kg_balanza?: number | null;
  /** E3b: silo de producto del que sale lo envasado (harina integral). */
  silo_id?: string | null;
  /** Peso real del último bulto, con su respaldo. */
  kg_ultimo?: number; respaldo_tipo?: string; respaldo?: string; kg_ultimo_confirmado?: true;
  /** E3 (M7): el jefe confirma una cantidad que pasa lo que la línea puede dar en el turno. */
  confirmar_exceso?: boolean;
}
export interface TransferenciaNueva { uid: string; producto_id: string; silo_id: string; kg: number; nota?: string | null }
export type ResultadoLote = Resultado & { codigo?: string };

const sinMigracionEnvasado = (error: { code?: string; message: string }) =>
  error.code === 'PGRST202' || error.code === '42883'
    ? { ok: false as const, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' }
    : errorBase(error);

/** «Cambiar jefe»: olvida la firma vigente de este navegador. */
export async function olvidarFirma(): Promise<void> {
  (await cookies()).delete(COOKIE_FIRMA_JEFE);
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: envasa con la firma del jefe; suma al lote del turno o crea uno «en análisis». */
export async function envasar(turnoId: string, datos: EnvasadoNuevo): Promise<ResultadoLote> {
  if (!/^[0-9a-f-]{36}$/i.test(datos.uid)) return { ok: false, mensaje: 'Falta el identificador del evento. Recargue la pantalla.' };
  const vigente = await leerFirmaVigente();
  const firma = vigente && vigente.jefe === datos.jefe_id && !datos.pin ? vigente.firma : null;
  if (!firma && !/^[0-9]{4,8}$/.test(datos.pin)) return { ok: false, mensaje: 'Escriba el PIN del jefe de turno (4 a 8 números).', pidePin: true };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('envasar_turno', { p_turno: turnoId, p_datos: { ...datos, firma } });
  if (error) return sinMigracionEnvasado(error);
  const r = data as RespuestaPin & { codigo?: string };
  const aviso = mensajePin(r);
  if (r.estado === 'firma_vencida') await olvidarFirma();
  if (aviso) return { ok: false, mensaje: aviso, pidePin: repidePin(r) };
  if (r.firma && r.vence) {
    (await cookies()).set(COOKIE_FIRMA_JEFE, JSON.stringify({ jefe: datos.jefe_id, firma: r.firma, vence: r.vence }), {
      httpOnly: true, secure: true, sameSite: 'lax', path: '/', expires: new Date(r.vence),
    });
  }
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath('/produccion/turnos');
  revalidatePath('/lotes');
  return { ok: true, mensaje: 'Envasado registrado.', codigo: r.codigo };
}

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: pasa subproducto de la línea a un silo (lote de clase subproducto). */
export async function transferir(turnoId: string, datos: TransferenciaNueva): Promise<ResultadoLote> {
  if (!/^[0-9a-f-]{36}$/i.test(datos.uid)) return { ok: false, mensaje: 'Falta el identificador del evento. Recargue la pantalla.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('transferir_subproducto', { p_turno: turnoId, p_datos: datos });
  if (error) return sinMigracionEnvasado(error);
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath('/produccion/turnos');
  return { ok: true, mensaje: 'Transferencia registrada.', codigo: (data as { codigo?: string })?.codigo };
}

// ---------------------------------------------------------------------------
// Turnos · E1: Cierre del día (línea con consumo y mermas por día)
// ---------------------------------------------------------------------------
const rutasCierre = (lineaId: string, fecha: string) => {
  revalidatePath('/produccion/turnos');
  revalidatePath('/produccion/turnos/cierre');
  revalidatePath(`/produccion/turnos/cierre?linea=${lineaId}&fecha=${fecha}`);
};

/**
 * JEFE DE DÍA (tableta, producción o administrador): registra las mermas pesadas del día y firma con su PIN.
 * Campos: silo_id, merma_<motivo_id> (kg, como se escriben en Bolivia), etapa_<motivo_id> (punto de rechazo, opcional),
 * consumo_kg, consumo_fuente, consumo_nota (Fase 1: soya medida en la tolva o por nivel del silo, opcional salvo que el
 * control esté encendido), jefe_id, pin, novedades, uid.
 */
export async function registrarCierreDia(lineaId: string, fecha: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const silo = texto(f, 'silo_id');
  if (!silo) return { ok: false, mensaje: 'Elija el silo de soya del que salió la materia prima.', campo: 'silo_id', errorCampo: 'Dato obligatorio.' };
  const mermas: { motivo_id: string; kg: number; etapa_id?: string }[] = [];
  for (const [k, v] of f.entries()) {
    if (!k.startsWith('merma_') || typeof v !== 'string' || v.trim() === '') continue;
    const kg = leerKg(v);
    if (kg == null) continue;
    if (Number.isNaN(kg) || kg < 0) return { ok: false, mensaje: 'Revise los kg de las mermas: escriba solo números (ej. 3.100,4).', campo: k, errorCampo: 'Número no válido.' };
    if (kg > 0) {
      const etapa = texto(f, `etapa_${k.slice(6)}`);
      mermas.push({ motivo_id: k.slice(6), kg: Math.round(kg * 10) / 10, ...(etapa ? { etapa_id: etapa } : {}) });
    }
  }
  // Fase 1: soya medida (báscula de tolva o nivel del silo). Si se escribe, es lo que sale del silo.
  const consumoTexto = texto(f, 'consumo_kg');
  let consumo: { kg: number; fuente: string; nota: string | null } | null = null;
  if (consumoTexto) {
    const kg = leerKg(consumoTexto);
    if (kg == null || Number.isNaN(kg) || kg <= 0) return { ok: false, mensaje: 'Revise los kg de soya medidos: escriba solo números (ej. 36.100).', campo: 'consumo_kg', errorCampo: 'Número no válido.' };
    consumo = { kg: Math.round(kg * 10) / 10, fuente: texto(f, 'consumo_fuente') ?? 'tolva', nota: (texto(f, 'consumo_nota') ?? '').slice(0, 300) || null };
  }
  const fir = firma(f);
  if ('ok' in fir) return { ...fir, mensaje: fir.mensaje?.replace('jefe de turno', 'jefe de día') };
  const uid = texto(f, 'uid');
  if (!uid) return { ok: false, mensaje: 'Recargue la página e inténtelo de nuevo.' };
  // J3: quién pesó las mermas del día y a qué hora (hora de La Paz).
  const pesadoPor = texto(f, 'pesado_por');
  const pesadoEn = horaLocalAIso(texto(f, 'pesado_en'));
  if (f.has('pesado_por') && !pesadoPor) return { ok: false, mensaje: 'Elija quién pesó las mermas del día.', campo: 'pesado_por', errorCampo: 'Dato obligatorio.' };
  if (f.has('pesado_en') && !pesadoEn) return { ok: false, mensaje: 'Anote la hora del pesaje.', campo: 'pesado_en', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_cierre_dia', {
    p_linea: lineaId, p_fecha: fecha, p_silo: silo, p_mermas: mermas, p_jefe: fir.jefe, p_pin: fir.pin,
    p_novedades: (texto(f, 'novedades') ?? '').slice(0, 500) || null, p_uid: uid, p_consumo: consumo,
    p_pesaje: pesadoPor ? { pesado_por: pesadoPor, pesado_en: pesadoEn } : null,
  });
  if (error) return errorBase(error);
  const r = data as RespuestaPin & { salida_kg?: number; merma_no_explicada_kg?: number | null; aviso_silo?: string | null; reparto_por?: string | null; misma_persona_pesaje?: boolean };
  const m = mensajePin(r);
  if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' };
  rutasCierre(lineaId, fecha);
  // E3 (M6): la salida salió de otro silo que el de la línea: se registra igual y se avisa.
  const sinExplicar = r.merma_no_explicada_kg != null ? ` Medido en el silo: ${Number(r.merma_no_explicada_kg).toLocaleString('es-BO')} kg más que lo envasado y las mermas (diferencia pendiente de investigación).` : '';
  const reparto = r.reparto_por === 'borrador' ? ' Mermas repartidas por el borrador de cada jefe.' : r.reparto_por === 'envasado' ? ' Algún turno no dejó borrador: las mermas se repartieron por lo envasado.' : '';
  const misma = r.misma_persona_pesaje ? ' Pesó y registró la misma persona: lo aprueba gerencia o el administrador.' : '';
  return { ok: true, mensaje: `Cierre del día registrado: salida de soya ${Number(r.salida_kg ?? 0).toLocaleString('es-BO')} kg.${reparto}${misma}${sinExplicar}${r.aviso_silo ? ` ${r.aviso_silo}` : ''}` };
}

// ── Cierre del día con pesajes individuales (Yacuiba) ────────────────────────────────────────────────────────────
/** Cierre del día: agrega (version nula) o corrige un pesaje. No mueve inventario. `id` lo pone la pantalla: repetir el envío no lo duplica. */
export async function guardarPesaje(lineaId: string, fecha: string, motivoId: string, id: string, version: number | null, f: FormData): Promise<Resultado> {
  const n = netoPesaje({ bruto: texto(f, 'bruto') ?? '', tara: texto(f, 'tara') ?? '', neto: texto(f, 'neto') ?? '' });
  if (n.problema) return { ok: false, mensaje: n.problema.mensaje, campo: n.problema.campo };
  const hora = horaLocalAIso(texto(f, 'pesado_en'));
  if (!hora) return { ok: false, mensaje: 'Anote la fecha y la hora del pesaje.', campo: 'pesado_en' };
  const quien = texto(f, 'pesado_por');
  if (!quien) return { ok: false, mensaje: 'Elija quién pesó.', campo: 'pesado_por' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cierre_pesaje_guardar', { p_linea: lineaId, p_fecha: fecha, p_motivo: motivoId, p_id: id, p_version: version,
    p_datos: { bruto: n.bruto, tara: n.tara, neto: n.neto, recipiente: texto(f, 'recipiente')?.slice(0, 60) ?? null, pesado_en: hora, pesado_por: quien } });
  if (error) return errorBase(error);
  rutasCierre(lineaId, fecha);
  return { ok: true, mensaje: version == null ? 'Pesaje agregado.' : 'Pesaje corregido.' };
}

/** Cierre del día: elimina un pesaje que todavía no se registró. Queda en el historial. */
export async function eliminarPesaje(lineaId: string, fecha: string, id: string, version: number): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cierre_pesaje_eliminar', { p_id: id, p_version: version });
  if (error) return errorBase(error);
  rutasCierre(lineaId, fecha);
  return { ok: true, mensaje: 'Pesaje eliminado. Queda en el historial.' };
}

/** Cierre del día: cero confirmado, dato sin respaldo o ninguno (retira lo declarado), el punto de proceso del concepto y si va en lote aparte. */
export async function declararConcepto(lineaId: string, fecha: string, motivoId: string, d: { estado: 'cero' | 'sin_respaldo' | null; nota?: string | null; etapa_id: string | null; aparte: boolean }): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cierre_concepto_declarar', { p_linea: lineaId, p_fecha: fecha, p_motivo: motivoId, p_estado: d.estado, p_nota: d.nota ?? null, p_etapa: d.etapa_id, p_lote_aparte: d.aparte });
  if (error) return errorBase(error);
  rutasCierre(lineaId, fecha);
  return { ok: true, mensaje: 'Guardado.' };
}

/** Datos comunes del resumen y del registro. Las cantidades no viajan: la base usa los pesajes guardados. */
function datosCierre(lineaId: string, fecha: string, f: FormData) {
  const silo = texto(f, 'silo_id');
  if (!silo) return { error: { ok: false, mensaje: 'Elija el silo de soya del que salió la materia prima.', campo: 'silo_id', errorCampo: 'Dato obligatorio.' } as Resultado };
  const medidoTexto = texto(f, 'consumo_kg');
  const medido = medidoTexto ? pesoCierre(medidoTexto) : null;
  if (medidoTexto && !(medido != null && medido > 0)) return { error: { ok: false, mensaje: 'Revise los kg de soya medidos.', campo: 'consumo_kg', errorCampo: 'Escriba kg con un decimal como máximo, por ejemplo 36.100,5.' } as Resultado };
  // Solo si el día no tiene ningún pesaje (todo en cero): quién lo comprobó y cuándo.
  const pesadoPor = texto(f, 'pesado_por');
  const pesadoEn = horaLocalAIso(texto(f, 'pesado_en'));
  if (f.has('pesado_por') && !pesadoPor) return { error: { ok: false, mensaje: 'Elija quién comprobó los ceros.', campo: 'pesado_por', errorCampo: 'Dato obligatorio.' } as Resultado };
  if (f.has('pesado_en') && !pesadoEn) return { error: { ok: false, mensaje: 'Anote cuándo se comprobó.', campo: 'pesado_en', errorCampo: 'Dato obligatorio.' } as Resultado };
  const fir = firma(f);
  if ('ok' in fir) return { error: { ...fir, mensaje: fir.mensaje?.replace('jefe de turno', 'jefe de día') } as Resultado };
  const uid = texto(f, 'uid');
  if (!uid) return { error: { ok: false, mensaje: 'Recargue la página e inténtelo de nuevo.' } as Resultado };
  return { datos: {
    p_linea: lineaId, p_fecha: fecha, p_silo: silo, p_jefe: fir.jefe, p_pin: fir.pin, p_novedades: (texto(f, 'novedades') ?? '').slice(0, 500) || null, p_uid: uid,
    p_consumo: medido != null ? { kg: medido, fuente: texto(f, 'consumo_fuente') ?? 'tolva', nota: (texto(f, 'consumo_nota') ?? '').slice(0, 300) || null } : null,
    p_pesaje: pesadoPor ? { pesado_por: pesadoPor, pesado_en: pesadoEn } : null,
  } };
}
type RespuestaCierre = { estado: string } & Partial<ResumenCierre>;
const pinCierre = (r: RespuestaCierre): Resultado | null => {
  const p = r as unknown as RespuestaPin;
  const m = r.estado === 'repetido' ? null : mensajePin(p);
  return m ? { ok: false, mensaje: m, campo: p.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: p.estado === 'jefe_inactivo' ? 'Jefe inactivo.' : 'Revise el PIN.' } : null;
};
const YA_REGISTRADO = 'Este cierre ya estaba registrado: no se duplicó ningún movimiento.';

/** JEFE DE DÍA: los movimientos que haría el cierre. No registra nada (un PIN errado sí cuenta como intento). */
export async function previsualizarCierreDia(lineaId: string, fecha: string, f: FormData): Promise<Resultado & { resumen?: ResumenCierre }> {
  const supabase = await crearClienteServidor();
  const d = datosCierre(lineaId, fecha, f);
  if (d.error) return d.error;
  const { data, error } = await supabase.rpc('cierre_dia_previsualizar', d.datos);
  if (error) return errorBase(error);
  const r = data as RespuestaCierre;
  if (r.estado === 'repetido') { rutasCierre(lineaId, fecha); return { ok: false, mensaje: YA_REGISTRADO }; }
  return pinCierre(r) ?? { ok: true, mensaje: '', resumen: r as ResumenCierre };
}

/** JEFE DE DÍA: registra el cierre que confirmó. `huella` es la del resumen: si algo cambió después, la base no registra. */
export async function registrarCierreDeclarado(lineaId: string, fecha: string, huella: string, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const d = datosCierre(lineaId, fecha, f);
  if (d.error) return d.error;
  const { data, error } = await supabase.rpc('cierre_dia_registrar', { ...d.datos, p_huella: huella });
  if (error) return errorBase(error);
  const r = data as RespuestaCierre;
  const pin = pinCierre(r);
  if (pin) return pin;
  rutasCierre(lineaId, fecha);
  return { ok: true, mensaje: r.estado === 'repetido' ? YA_REGISTRADO : `Cierre del día registrado: salida de soya ${Number(r.consumo_kg ?? 0).toLocaleString('es-BO')} kg.` };
}

/** PRODUCCIÓN O ADMINISTRADOR: aprueba el día (y con él sus turnos). Si lo registró, solo el administrador y con motivo. */
export async function aprobarCierreDia(cierreId: string, lineaId: string, fecha: string, _?: Resultado | null, f?: FormData): Promise<Resultado> {
  // Producción · Fase 2: «motivo_extra» es opcional (lo pide la base si el día está fuera de tolerancia).
  const motivo = f ? (texto(f, 'motivo') ?? texto(f, 'motivo_extra')) : null;
  if (f?.has('motivo') && (!motivo || motivo.length < 5)) {
    return { ok: false, mensaje: 'Escriba el motivo de la aprobación: queda con su nombre en el historial.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_cierre_dia', { p_cierre: cierreId, p_motivo: motivo ? motivo.slice(0, 300) : null });
  if (error) return errorBase(error);
  rutasCierre(lineaId, fecha);
  return { ok: true, mensaje: 'Día aprobado: sus turnos quedan aprobados.' };
}

/** GERENCIA O ADMINISTRADOR: si un motivo es descarte que se vende o merma real. Rige desde el siguiente cierre. */
export async function clasificarMotivo(motivoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const clasificacion = texto(f, 'clasificacion');
  const nota = texto(f, 'nota');
  if (!clasificacion) return { ok: false, mensaje: 'Elija la clasificación.', campo: 'clasificacion', errorCampo: 'Dato obligatorio.' };
  if (!nota || nota.length < 5) return { ok: false, mensaje: 'Escriba por qué.', campo: 'nota', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('motivo_clasificar', { p_motivo: motivoId, p_clasificacion: clasificacion, p_nota: nota.slice(0, 300) });
  if (error) return errorBase(error);
  revalidatePath('/produccion/turnos/jornadas');
  revalidatePath('/produccion/turnos/cierre');
  return { ok: true, mensaje: 'Clasificación guardada. Rige desde el siguiente cierre.' };
}

/** Anular el cierre para corregirlo: producción antes de aprobar; el administrador siempre. Devuelve la soya y las mermas. */
export async function anularCierreDia(cierreId: string, lineaId: string, fecha: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba por qué se anula el cierre del día.', campo: 'motivo', errorCampo: 'Al menos 3 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_cierre_dia', { p_cierre: cierreId, p_motivo: motivo.slice(0, 300) });
  if (error) return errorBase(error);
  rutasCierre(lineaId, fecha);
  return { ok: true, mensaje: 'Cierre del día anulado: la soya y las mermas volvieron a sus silos. Ya puede registrarlo de nuevo.' };
}

/** E3b: asienta el estimado de un turno cerrado (cuando al cerrarlo faltaba el silo). */
export async function asentarEstimado(turnoId: string, _?: Resultado | null, _f?: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('asentar_estimado', { p_turno: turnoId });
  if (error) return errorBase(error);
  revalidatePath(`/produccion/turnos/${turnoId}`);
  const r = data as { falta_silo?: boolean; faltan_horas?: boolean; equipos?: string } | null;
  if (r?.falta_silo) return { ok: false, mensaje: 'La línea no tiene silos de producto: márquelos en Catálogos → Planta → Silos.' };
  // Auditoría de turnos · Fase A: sin horas anotadas no entra producción al stock.
  if (r?.faltan_horas) return { ok: false, mensaje: `Faltan las horas de ${r.equipos ?? 'las extrusoras'}: anótelas y la producción entra sola al stock.` };
  return { ok: true, mensaje: 'Estimado asentado en el stock.' };
}

/**
 * TABLETA, PRODUCCIÓN O ADMINISTRADOR: anota las horas efectivas de cada extrusora. Con el plan de datos reales no se
 * aceptan vacías, y en un turno cerrado solo se cambian en corrección (queda en el historial).
 */
/** Registro manual de una máquina: arranque y parada (HH:MM) y horas efectivas. Sin las horas, la base las calcula. */
type HorasEquipo = { equipo_id: string; horas: string; arranque: string; parada: string; motivo?: string };
const HORA_HHMM = /^([01]\d|2[0-3]):[0-5]\d$/;

/** Campos `horas_<equipo>`, `arranque_<equipo>` y `parada_<equipo>` del formulario. */
function leerHorasEfectivas(f: FormData): HorasEquipo[] | Resultado {
  const horas: HorasEquipo[] = [];
  for (const [k, v] of f.entries()) {
    if (!k.startsWith('horas_') || typeof v !== 'string') continue;
    const id = k.slice('horas_'.length);
    if (!/^[0-9a-f-]{36}$/i.test(id)) continue;
    const t = v.trim().replace(/\s*h$/i, '');
    if (t !== '' && !/^\d{1,2}([.,]\d{1,2})?$/.test(t)) {
      return { ok: false, mensaje: 'Escriba las horas con números, por ejemplo 11,5.', campo: k, errorCampo: 'Solo números, con coma decimal.' };
    }
    const arranque = texto(f, `arranque_${id}`) ?? '';
    const parada = texto(f, `parada_${id}`) ?? '';
    for (const [campo, h] of [[`arranque_${id}`, arranque], [`parada_${id}`, parada]] as const) {
      if (h && !HORA_HHMM.test(h)) return { ok: false, mensaje: 'Escriba la hora como HH:MM (por ejemplo 08:40).', campo, errorCampo: 'Hora HH:MM.' };
    }
    const motivo = texto(f, `motivo_${id}`)?.slice(0, 300);
    horas.push({ equipo_id: id, horas: t, arranque, parada, ...(motivo ? { motivo } : {}) });
  }
  return horas;
}

export async function fijarHorasEfectivas(turnoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const horas = leerHorasEfectivas(f);
  if ('ok' in horas) return horas;
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_horas_efectivas_turno', { p_turno: turnoId, p_horas: horas });
  if (error) return errorBase(error);
  revalidatePath(`/produccion/turnos/${turnoId}`);
  revalidatePath(`/planta/${turnoId}`);
  return { ok: true, mensaje: 'Horas guardadas: la producción del turno se calculó con ellas.' };
}

/**
 * IA1 · Revisor del cierre de turno: el jefe de turno escribe el motivo de una diferencia de horas con el ESP32 que
 * pasa el margen; sin motivo, el turno no se cierra.
 */
export async function guardarMotivoRevisor(turnoId: string, clave: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5 || motivo.length > 300) {
    return { ok: false, mensaje: 'Escriba el motivo (de 5 a 300 letras).', campo: 'motivo', errorCampo: 'De 5 a 300 letras.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_motivo_revisor', { p_turno: turnoId, p_clave: clave, p_texto: motivo });
  if (error) return errorBase(error);
  revalidatePath(`/planta/${turnoId}`);
  revalidatePath(`/planta/${turnoId}/cerrar`);
  return { ok: true, mensaje: 'Motivo guardado.' };
}

// ---------------------------------------------------------------------------
// Harina · envasado desde silo, sin turno de producción abierto (sale el lote más antiguo primero).
// ---------------------------------------------------------------------------
const PRESENTACIONES_SILO = ['saco_50', 'saco_40', 'big_bag_1200'] as const;

/** TABLETA, PRODUCCIÓN O ADMINISTRADOR: envasa harina de un silo de producto con la firma del encargado. */
export async function envasarDesdeSilo(_: Resultado | null, f: FormData): Promise<Resultado> {
  const uid = texto(f, 'uid');
  if (!uid || !/^[0-9a-f-]{36}$/i.test(uid)) return { ok: false, mensaje: 'Recargue la página e inténtelo de nuevo.' };
  const silo = texto(f, 'silo_id');
  if (!silo) return { ok: false, mensaje: 'Elija el silo del que sale lo envasado.', campo: 'silo_id', errorCampo: 'Dato obligatorio.' };
  const producto = texto(f, 'producto_id');
  if (!producto) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  const pres = texto(f, 'presentacion');
  if (!pres || !(PRESENTACIONES_SILO as readonly string[]).includes(pres)) return { ok: false, mensaje: 'Elija la presentación.', campo: 'presentacion', errorCampo: 'Dato obligatorio.' };
  const unidades = Number((texto(f, 'unidades') ?? '').replace(/\./g, ''));
  if (!Number.isInteger(unidades) || unidades < 1) return { ok: false, mensaje: 'Escriba cuántos sacos o big bags se envasaron.', campo: 'unidades', errorCampo: 'Número entero mayor que cero.' };
  const balanzaTxt = texto(f, 'kg_balanza');
  const balanza = balanzaTxt ? leerKg(balanzaTxt) : null;
  if (balanza != null && (Number.isNaN(balanza) || balanza <= 0)) return { ok: false, mensaje: 'Revise el peso de balanza.', campo: 'kg_balanza', errorCampo: 'Número no válido.' };
  const fecha = texto(f, 'envasado_en');
  // datetime-local en hora de La Paz (UTC−4, sin horario de verano).
  const envasadoEn = fecha && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(fecha) ? `${fecha}:00-04:00` : null;
  if (!envasadoEn) return { ok: false, mensaje: 'Escriba la fecha y hora del envasado.', campo: 'envasado_en', errorCampo: 'Dato obligatorio.' };
  const fir = firma(f);
  if ('ok' in fir) return { ...fir, mensaje: fir.mensaje?.replace('jefe de turno', 'encargado') };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('envasar_desde_silo', { p_datos: {
    uid, silo_id: silo, producto_id: producto, presentacion: pres, unidades, kg_balanza: balanza, envasado_en: envasadoEn,
    destino: (texto(f, 'destino') ?? '').slice(0, 120) || null, nota: (texto(f, 'nota') ?? '').slice(0, 500) || null,
    jefe_id: fir.jefe, pin: fir.pin,
  } });
  if (error) {
    if (error.code === 'PGRST202' || error.code === '42883') return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
    return errorBase(error);
  }
  const r = data as RespuestaPin & { silo?: string; partes?: { codigo: string; kg: number; unidades: number }[]; ajuste_kg?: number; saldo_silo_kg?: number; propone_cierre_lote?: boolean };
  const m = mensajePin(r);
  if (m) return { ok: false, mensaje: m, campo: r.estado === 'jefe_inactivo' ? 'jefe_id' : 'pin', errorCampo: r.estado === 'jefe_inactivo' ? 'Encargado inactivo.' : 'Revise el PIN.' };
  if ((r.estado as string) === 'repetido') return { ok: true, mensaje: 'Este envasado ya estaba registrado.' };
  revalidatePath('/planta/envasar-silo');
  revalidatePath('/produccion/silos');
  revalidatePath('/produccion/turnos');
  revalidatePath('/lotes');
  const partes = (r.partes ?? []).map((p) => `${p.codigo} (${kgTexto(p.kg)})`).join(', ');
  return { ok: true, mensaje: [
    `Envasado registrado desde ${r.silo ?? 'el silo'}: ${partes}.`,
    r.ajuste_kg ? `El silo tenía ${kgTexto(r.ajuste_kg)} menos que lo envasado: se anotó como ajuste (se revisa en el corte).` : '',
    `Queda en el silo ≈ ${kgTexto(Number(r.saldo_silo_kg ?? 0))}.`,
    r.propone_cierre_lote ? 'El silo quedó vacío: registre el cierre de lote en Producción → Silos.' : '',
  ].filter(Boolean).join(' ') };
}

/** PRODUCCIÓN O ADMINISTRADOR: anula un envasado desde silo (la harina vuelve al silo si los sacos no salieron). */
export async function anularEnvasadoSilo(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba por qué se anula (al menos 5 letras).', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_envasado_silo', { p_id: id, p_motivo: motivo.slice(0, 300) });
  if (error) return errorBase(error);
  revalidatePath('/planta/envasar-silo');
  revalidatePath('/produccion/silos');
  revalidatePath('/lotes');
  return { ok: true, mensaje: 'Envasado anulado: la harina volvió al silo.' };
}
