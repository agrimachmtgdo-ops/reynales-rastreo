'use server';
import { revalidatePath } from 'next/cache';
import { crearClienteServidor } from '@/lib/supabase/server';
import type { Resultado } from '../misiones/acciones';
import { mensajeError } from '@/lib/errores';
import { leerEstibaje } from '@/lib/estibaLocal';
import { leerMonto } from '@/lib/erp';

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};

function refrescar(misionId: string) {
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/almacen', 'layout');
}

export interface DatosInspeccion {
  puntos: Record<string, boolean>;
  cargaAnterior: string | null;
  resultado: 'aprobado' | 'rechazado';
  motivo: string | null;
  fotos: string[];
}

/** ALMACÉN: registra la inspección del camión (las fotos ya están subidas en <misión>/insp-…). */
export async function registrarInspeccion(asignacionId: string, misionId: string, d: DatosInspeccion): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_inspeccion', {
    p_asignacion: asignacionId, p_puntos: d.puntos, p_carga_anterior: d.cargaAnterior, p_resultado: d.resultado,
    p_motivo: d.motivo, p_fotos: d.fotos,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar(misionId);
  return {
    ok: true,
    mensaje: d.resultado === 'aprobado'
      ? 'Inspección aprobada. Ya puede cargar el camión.'
      : 'Camión rechazado. Que lo limpien y vuelva a inspeccionarlo.',
  };
}

export interface DatosCierre {
  precintos: { numero: string; posicion: string }[];
  muestra: string | null;
  /** Rutas ya subidas en <misión>/cierre-…; se agregan a las que ya tenía el camión. */
  fotosPrecinto: string[];
  fotosCarga: string[];
  /** C2: sacos o big bags contados (solo si el camión lleva lotes en sacos). */
  sacos?: { contados: number; rotos: number; loteRepuesto: string | null } | null;
  /** D2: cuadrilla de estiba elegida (null = sin elegir). */
  cuadrilla?: string | null;
  /** Relevo de cuadrilla: null = sin relevo (lo quita si había); undefined = no se toca. */
  relevo?: { cuadrilla: string; sacos: number | null; hora: string | null } | null;
  /** P1b: trabajos adicionales hechos (reemplaza la lista); undefined = no se toca. cuadrilla null = la que cerró. */
  trabajos?: { trabajo: string; cantidad: number; cuadrilla: string | null }[];
}

/** ALMACÉN: cierra la carga (o corrige el cierre) con sus precintos, la muestra testigo y las fotos. */
export async function cerrarCarga(asignacionId: string, misionId: string, d: DatosCierre): Promise<Resultado> {
  const precintos = d.precintos.map((p) => ({ numero: p.numero.replace(/\s/g, '').toUpperCase(), posicion: p.posicion })).filter((p) => p.numero);
  if (!precintos.length) return { ok: false, mensaje: 'Escriba el número de precinto.' };
  const supabase = await crearClienteServidor();
  // I2: conteo, cuadrilla, relevo, trabajos y precintos en una sola función de la base: se guarda todo o nada.
  const { error } = await supabase.rpc('cerrar_carga_estiba', {
    p_asignacion: asignacionId,
    p_sacos: d.sacos ? { contados: d.sacos.contados, rotos: d.sacos.rotos, lote_repuesto: d.sacos.loteRepuesto } : null,
    p_cuadrilla: d.cuadrilla ?? null,
    p_con_relevo: d.relevo !== undefined,
    p_relevo: d.relevo ? { cuadrilla: d.relevo.cuadrilla, sacos: d.relevo.sacos, hora: d.relevo.hora } : null,
    p_trabajos: d.trabajos === undefined ? null
      : d.trabajos.map((t) => ({ trabajo_id: t.trabajo, cantidad: t.cantidad, cuadrilla_id: t.cuadrilla })),
    p_precintos: precintos, p_muestra: d.muestra,
    p_fotos_precinto: d.fotosPrecinto, p_fotos_carga: d.fotosCarga,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar(misionId);
  revalidatePath('/almacen/precintos');
  revalidatePath('/almacen/estiba');
  const lista = precintos.map((p) => p.numero).join(', ');
  return {
    ok: true,
    mensaje: `Carga cerrada con ${precintos.length === 1 ? 'el precinto' : 'los precintos'} ${lista}${d.muestra ? ` y la muestra ${d.muestra.toUpperCase()}` : ''}. El chofer ya puede iniciar el viaje.`,
  };
}

/** ALMACÉN: comprobación en puerta (placa y chofer asignados). La foto ya está subida en <misión>/ident-…. */
export async function verificarIdentidad(
  asignacionId: string, misionId: string, d: { coincide: boolean; nota: string | null; foto: string | null },
): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('verificar_identidad', {
    p_asignacion: asignacionId, p_coincide: d.coincide, p_nota: d.nota, p_foto: d.foto,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar(misionId);
  return {
    ok: true,
    mensaje: d.coincide ? 'Listo: placa y chofer coinciden.' : 'Queda la alerta en la misión para logística. Puede seguir con la inspección.',
  };
}

/** ALMACÉN: anula un precinto roto o mal puesto (su número no vuelve a usarse). */
export async function anularPrecinto(asignacionId: string | null, misionId: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const numero = texto(f, 'numero');
  const motivo = texto(f, 'motivo');
  if (!numero) return { ok: false, mensaje: 'Escriba el número del precinto.', campo: 'numero', errorCampo: 'Dato obligatorio.' };
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_precinto', { p_numero: numero, p_motivo: motivo, p_asignacion: asignacionId });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  if (misionId) refrescar(misionId);
  revalidatePath('/almacen/precintos');
  return { ok: true, mensaje: `Precinto ${numero.replace(/\s/g, '').toUpperCase()} anulado. Su número ya no se puede usar.` };
}

/** ALMACÉN: registra un talonario de precintos (prefijo y rango). */
export async function registrarTalonario(_: Resultado | null, f: FormData): Promise<Resultado> {
  const desde = texto(f, 'desde');
  const hasta = texto(f, 'hasta');
  if (!desde) return { ok: false, mensaje: 'Escriba el primer número.', campo: 'desde', errorCampo: 'Dato obligatorio.' };
  if (!hasta) return { ok: false, mensaje: 'Escriba el último número.', campo: 'hasta', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_talonario', {
    p_prefijo: texto(f, 'prefijo') ?? '', p_desde: desde, p_hasta: hasta, p_recibido: texto(f, 'recibido'), p_nota: texto(f, 'nota'),
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/precintos');
  return { ok: true, mensaje: 'Talonario registrado.' };
}

/** ALMACÉN: oculta (terminado) o vuelve a mostrar un talonario. */
export async function fijarTalonarioActivo(talonarioId: string, activo: boolean, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_talonario_activo', { p_talonario: talonarioId, p_activo: activo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/precintos');
  return { ok: true, mensaje: activo ? 'Talonario activo.' : 'Talonario marcado como terminado.' };
}

/** ALMACÉN: la muestra testigo se descartó (pasado el plazo de guarda). */
export async function descartarMuestra(asignacionId: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('descartar_muestra', { p_asignacion: asignacionId });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/precintos');
  return { ok: true, mensaje: 'Muestra marcada como descartada.' };
}

/** ADMINISTRADOR: fotos del cierre obligatorias y días de guarda de la muestra testigo. */
export async function fijarAjustesCierre(_: Resultado | null, f: FormData): Promise<Resultado> {
  const dias = Number(texto(f, 'dias'));
  if (!Number.isInteger(dias)) return { ok: false, mensaje: 'Escriba los días de guarda.', campo: 'dias', errorCampo: 'Número entero.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_ajustes_cierre', { p_fotos_obligatorias: f.get('fotos') === 'on', p_retencion_dias: dias });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: 'Ajustes del cierre guardados.' };
}

/** ADMINISTRADOR: tolerancia de la tara habitual y viajes mínimos para compararla (C2). */
export async function fijarAjustesTara(_: Resultado | null, f: FormData): Promise<Resultado> {
  const tol = Number(String(texto(f, 'tolerancia') ?? '').replace(',', '.'));
  const viajes = Number(texto(f, 'viajes'));
  if (!Number.isFinite(tol)) return { ok: false, mensaje: 'Escriba la tolerancia.', campo: 'tolerancia', errorCampo: 'Un número, por ejemplo 3.' };
  if (!Number.isInteger(viajes)) return { ok: false, mensaje: 'Escriba los viajes mínimos.', campo: 'viajes', errorCampo: 'Número entero.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_ajustes_tara', { p_tolerancia_pct: tol, p_viajes_minimos: viajes });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: 'Ajustes de la tara guardados.' };
}

/** ADMINISTRADOR: metas y turnos del reporte de almacén (Fase D1). */
export async function fijarAjustesAlmacen(_: Resultado | null, f: FormData): Promise<Resultado> {
  const n = (k: string) => Number(String(texto(f, k) ?? '').replace(',', '.'));
  const valores = { puerta: n('puerta'), a_tiempo: n('a_tiempo'), lotes_fuera: n('lotes_fuera'), sin_liberar: n('sin_liberar'), sin_muestra: n('sin_muestra') };
  const malo = Object.entries(valores).find(([, v]) => !Number.isFinite(v));
  if (malo) return { ok: false, mensaje: 'Revise las metas: todas son números.', campo: malo[0], errorCampo: 'Un número.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_ajustes_almacen', {
    p_puerta_horas: valores.puerta, p_a_tiempo_pct: valores.a_tiempo, p_lotes_fuera_pct: valores.lotes_fuera,
    p_sin_liberar: Math.round(valores.sin_liberar), p_sin_muestra: Math.round(valores.sin_muestra),
    p_turno_dia: texto(f, 'turno_dia'), p_turno_noche: texto(f, 'turno_noche'),
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/reportes/calidad');
  return { ok: true, mensaje: 'Metas y turnos guardados.' };
}

/** ADMINISTRADOR: libera un camión por excepción (sale sin inspección aprobada o sin carga cerrada). */
export async function liberarCamion(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo de la excepción.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('liberar_camion', { p_asignacion: asignacionId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar(misionId);
  return { ok: true, mensaje: 'Camión liberado por excepción. Queda registrado en el historial.' };
}

/** ADMINISTRADOR: bloqueo (true) o solo alerta (false). */
export async function fijarInspeccionObligatoria(_: Resultado | null, f: FormData): Promise<Resultado> {
  const valor = f.get('valor') === 'true';
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_inspeccion_obligatoria', { p_valor: valor });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  return {
    ok: true,
    mensaje: valor
      ? 'Bloqueo activado: sin inspección aprobada no se carga, y sin carga cerrada el camión no sale.'
      : 'Modo alerta: los camiones salen igual y queda una alerta si faltó la inspección o el precinto.',
  };
}

/** ALMACÉN, LOGÍSTICA O ADMINISTRADOR: el camión llegó a fábrica (ahora, o a la hora indicada para corregir). */
export async function registrarLlegadaFabrica(asignacionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const hora = texto(f, 'hora');
  let momento = new Date().toISOString();
  if (hora) {
    if (!/^\d{2}:\d{2}$/.test(hora)) return { ok: false, mensaje: 'Escriba la hora como 07:30.', campo: 'hora', errorCampo: 'Formato HH:MM.' };
    const hoy = new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 10);
    momento = new Date(`${hoy}T${hora}:00-04:00`).toISOString();
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_llegada', { p_asignacion: asignacionId, p_momento: momento });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  revalidatePath('/programa', 'layout');
  revalidatePath('/misiones', 'layout');
  return { ok: true, mensaje: hora ? `Llegada corregida a las ${hora}.` : 'Llegada registrada. El reloj de permanencia ya corre.' };
}

/** ADMINISTRADOR: umbrales del semáforo del tiempo en planta, en horas. */
export async function fijarEsperaAlmacen(_: Resultado | null, f: FormData): Promise<Resultado> {
  const amarilla = Math.round(Number(String(f.get('amarilla') ?? '').replace(',', '.')) * 60);
  const roja = Math.round(Number(String(f.get('roja') ?? '').replace(',', '.')) * 60);
  if (!amarilla || !roja) return { ok: false, mensaje: 'Escriba las dos horas.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_espera_almacen', { p_amarilla: amarilla, p_roja: roja });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: 'Semáforo actualizado.' };
}

// ---------------------------------------------------------------------------
// Fase D2: estiba por saco
// ---------------------------------------------------------------------------
const numeroBs = (v: string | null) => (v == null ? NaN : Number(v.replace(/\s/g, '').replace(/\.(?=\d{3}(\D|$))/g, '').replace(',', '.')));

/** ALMACÉN: registra o corrige una cuadrilla (con su jefe). */
export async function guardarCuadrilla(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nombre = texto(f, 'nombre');
  const jefe = texto(f, 'jefe');
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre de la cuadrilla.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  if (!jefe) return { ok: false, mensaje: 'Escriba el nombre del jefe.', campo: 'jefe', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_cuadrilla', {
    p_id: id, p_nombre: nombre, p_jefe: jefe, p_telefono: texto(f, 'telefono'), p_activa: id ? f.get('activa') === 'on' : true,
    p_tipo: f.get('tipo') === 'planta' ? 'planta' : f.get('tipo') === 'externa' ? 'externa' : null,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba');
  return { ok: true, mensaje: id ? 'Cuadrilla guardada.' : `Cuadrilla ${nombre} registrada.` };
}

const PRESENTACIONES = ['saco_50', 'saco_40', 'big_bag_1200', 'granel'];
const fechaValida = (v: string | null) => (v && /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v)) ? v : null);

/**
 * ADMINISTRADOR (P1b): tarifa de una presentación o de un trabajo adicional desde una fecha.
 * Campos: «que» = presentación (saco_50…) o «t:<id del trabajo>», «monto» y «desde».
 */
export async function fijarTarifaDesde(_: Resultado | null, f: FormData): Promise<Resultado> {
  const que = texto(f, 'que');
  const monto = numeroBs(texto(f, 'monto'));
  const desde = fechaValida(texto(f, 'desde'));
  if (!que) return { ok: false, mensaje: 'Elija la presentación o el trabajo.', campo: 'que', errorCampo: 'Dato obligatorio.' };
  if (!Number.isFinite(monto) || monto < 0) return { ok: false, mensaje: 'La tarifa es un monto en Bs (ej. 0,70).', campo: 'monto', errorCampo: 'Un monto en Bs.' };
  if (!desde) return { ok: false, mensaje: 'Elija desde qué fecha rige.', campo: 'desde', errorCampo: 'Dato obligatorio.' };
  const trabajo = que.startsWith('t:') ? que.slice(2) : null;
  if (!trabajo && !PRESENTACIONES.includes(que)) return { ok: false, mensaje: 'Presentación no válida.', campo: 'que', errorCampo: 'Elija de la lista.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_tarifa_estiba_desde', {
    p_presentacion: trabajo ? null : que, p_trabajo: trabajo, p_monto: monto, p_desde: desde,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: 'Tarifa guardada. Cada camión se paga con la tarifa vigente el día de su cierre de carga.' };
}

/** ADMINISTRADOR (P1b): quita una tarifa del historial (cargada por error); no si rige en una semana pagada. */
export async function quitarTarifaEstiba(id: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('quitar_tarifa_estiba', { p_id: id });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: 'Tarifa quitada. Rige la anterior.' };
}

/** ADMINISTRADOR (P1b): crea o corrige un trabajo adicional; al crearlo, puede cargar su precio desde una fecha. */
export async function guardarTrabajoEstiba(id: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nombre = texto(f, 'nombre');
  const unidad = texto(f, 'unidad');
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre del trabajo.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  if (unidad !== 'saco' && unidad !== 'camion') return { ok: false, mensaje: 'Elija si se cobra por saco o por camión.', campo: 'unidad', errorCampo: 'Dato obligatorio.' };
  const precio = texto(f, 'precio');
  const monto = precio == null ? null : numeroBs(precio);
  if (monto != null && (!Number.isFinite(monto) || monto < 0)) return { ok: false, mensaje: 'El precio es un monto en Bs (ej. 0,20).', campo: 'precio', errorCampo: 'Un monto en Bs.' };
  const desde = fechaValida(texto(f, 'desde'));
  if (monto != null && !desde) return { ok: false, mensaje: 'Elija desde qué fecha rige el precio.', campo: 'desde', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_trabajo_estiba', {
    p_id: id, p_nombre: nombre, p_unidad: unidad, p_activo: id ? f.get('activo') === 'on' : true,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  if (monto != null) {
    const { error: e } = await supabase.rpc('fijar_tarifa_estiba_desde', { p_presentacion: null, p_trabajo: data as string, p_monto: monto, p_desde: desde });
    if (e) return { ok: false, mensaje: `Trabajo guardado, pero el precio no: ${mensajeError(e)}` };
  }
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: id ? 'Trabajo guardado.' : `Trabajo ${nombre} creado${monto != null ? ' con su precio' : ''}.` };
}

/** ADMINISTRADOR: cuadrilla obligatoria (true) u opcional con alerta (false) al cerrar la carga. */
export async function fijarEstibaObligatoria(_: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_estiba_obligatoria', { p_obligatoria: f.get('obligatoria') === 'on' });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: f.get('obligatoria') === 'on' ? 'Desde ahora no se cierra la carga sin cuadrilla.' : 'La cuadrilla queda opcional (con alerta si falta).' };
}

/** ALMACÉN: cuadrilla de un camión ya cerrado al que le faltó. */
export async function asignarCuadrilla(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const cuadrilla = texto(f, 'cuadrilla');
  if (!cuadrilla) return { ok: false, mensaje: 'Elija la cuadrilla.', campo: 'cuadrilla', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('asignar_cuadrilla', { p_asignacion: asignacionId, p_cuadrilla: cuadrilla });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescar(misionId);
  revalidatePath('/almacen/estiba');
  return { ok: true, mensaje: 'Cuadrilla guardada.' };
}

/** ALMACÉN, LOGÍSTICA O ADMIN: una cuadrilla para varios camiones sin cuadrilla a la vez (casillas «camion»). */
export async function asignarCuadrillaVarios(_: Resultado | null, f: FormData): Promise<Resultado> {
  const cuadrilla = texto(f, 'cuadrilla');
  const camiones = [...new Set(f.getAll('camion').filter((v): v is string => typeof v === 'string' && v !== ''))];
  if (!camiones.length) return { ok: false, mensaje: 'Marque al menos un camión.' };
  if (!cuadrilla) return { ok: false, mensaje: 'Elija la cuadrilla.', campo: 'cuadrilla', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const fallos: string[] = [];
  for (const id of camiones) {
    const { error } = await supabase.rpc('asignar_cuadrilla', { p_asignacion: id, p_cuadrilla: cuadrilla });
    if (error) fallos.push(mensajeError(error));
  }
  revalidatePath('/almacen', 'layout');
  revalidatePath('/almacen/estiba');
  const hechos = camiones.length - fallos.length;
  if (fallos.length) {
    return { ok: false, mensaje: `${hechos} de ${camiones.length} camiones asignados. No se pudo con ${fallos.length}: ${[...new Set(fallos)].join(' ')}` };
  }
  return { ok: true, mensaje: hechos === 1 ? 'Cuadrilla asignada al camión.' : `Cuadrilla asignada a ${hechos} camiones.` };
}

/** ADMINISTRACIÓN, GERENCIA O LOGÍSTICA: extra o descuento de la semana, con tipo (P4) y motivo. */
export async function agregarAjusteEstiba(semana: string, cuadrilla: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo = texto(f, 'tipo') || 'otro';
  if (!['extra', 'sacos_rotos', 'faltante', 'multa', 'otro'].includes(tipo)) return { ok: false, mensaje: 'Elija el tipo de ajuste.', campo: 'tipo', errorCampo: 'Elija uno.' };
  const monto = numeroBs(texto(f, 'monto'));
  const motivo = texto(f, 'motivo');
  if (!Number.isFinite(monto) || monto === 0) {
    return { ok: false, mensaje: tipo === 'otro' ? 'Escriba el monto: positivo si suma, con «-» si resta.' : 'Escriba el monto en Bs.', campo: 'monto', errorCampo: 'Un monto en Bs.' };
  }
  if (!motivo || motivo.length < 3) return { ok: false, mensaje: 'Escriba el motivo.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('agregar_ajuste_estiba', { p_semana: semana, p_cuadrilla: cuadrilla, p_monto: monto, p_motivo: motivo, p_tipo: tipo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba');
  const suma = tipo === 'extra' || (tipo === 'otro' && monto > 0);
  return { ok: true, mensaje: suma ? 'Extra agregado.' : 'Descuento agregado.' };
}

export async function quitarAjusteEstiba(id: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('quitar_ajuste_estiba', { p_id: id });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba');
  return { ok: true, mensaje: 'Ajuste quitado.' };
}

/** P2 · LOGÍSTICA (o quien ve costos): cierra la semana de una cuadrilla y congela el detalle por camión. */
export async function cerrarEstiba(semana: string, cuadrilla: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cerrar_estiba', { p_semana: semana, p_cuadrilla: cuadrilla });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba');
  return { ok: true, mensaje: 'Semana cerrada: el detalle quedó congelado y falta la aprobación.' };
}

/** P2 · GERENCIA O ADMINISTRADOR (no quien cerró): aprueba la semana cerrada para pagarla. */
export async function aprobarEstiba(semana: string, cuadrilla: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_estiba', { p_semana: semana, p_cuadrilla: cuadrilla });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba');
  return { ok: true, mensaje: 'Semana aprobada: lista para pagar.' };
}

/** P2: reabre una semana cerrada o aprobada (no pagada), con motivo. */
export async function reabrirEstiba(semana: string, cuadrilla: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo para reabrir.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('reabrir_estiba', { p_semana: semana, p_cuadrilla: cuadrilla, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba');
  return { ok: true, mensaje: 'Semana reabierta: vuelve a calcularse en vivo.' };
}

export interface DatosPagoEstiba {
  fecha: string; medio: string; referencia: string | null; recibio: string; ci: string;
  /** I1 · Opcional: el recibo con número se imprime después de registrar y la foto firmada se sube luego. */
  comprobante: string | null; nota: string | null;
  /** E2b · Cuenta o caja de la que sale el dinero (lleva el pago al libro de Tesorería). */
  cuenta?: string | null;
  /** P4 · anticipo: monto y confirmación cuando pasa el tope del 80 %. */
  monto?: number; confirmar?: boolean;
}
export type ResultadoPagoEstiba = Resultado & { numero?: string; id?: string; tope?: boolean };

/** P3 · GERENCIA O ADMINISTRADOR: registra el pago de la semana aprobada; el comprobante puede subirse después (I1). */
export async function registrarPagoEstiba(semana: string, cuadrilla: string, d: DatosPagoEstiba): Promise<ResultadoPagoEstiba> {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(d.fecha)) return { ok: false, mensaje: 'Indique la fecha del pago.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_pago_estiba_libro', {
    p_semana: semana, p_cuadrilla: cuadrilla, p_fecha: d.fecha, p_medio: d.medio, p_referencia: d.referencia,
    p_recibio: d.recibio, p_ci: d.ci, p_comprobante: d.comprobante, p_nota: d.nota, p_cuenta: d.cuenta ?? null,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba', 'layout');
  const r = data as { numero?: string; id?: string } | null;
  return { ok: true, id: r?.id, numero: r?.numero, mensaje: `Pago registrado${r?.numero ? ` con el recibo ${r.numero}` : ''}. La semana quedó pagada.${d.comprobante ? '' : ' Imprima el recibo, hágalo firmar y suba la foto.'}` };
}

/**
 * P4 · GERENCIA O ADMINISTRADOR: anticipo a una cuadrilla (el comprobante puede subirse después, I1). Si pasa el
 * tope del 80 % de lo acumulado en la semana, devuelve tope: true para que el usuario confirme y se vuelva a llamar.
 * Un anticipo grande queda «por aprobar» (C3): lo aprueba otra persona antes de entregarlo.
 */
export async function registrarAnticipoEstiba(cuadrilla: string, d: DatosPagoEstiba): Promise<ResultadoPagoEstiba> {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(d.fecha)) return { ok: false, mensaje: 'Indique la fecha del anticipo.' };
  if (!d.monto || !Number.isFinite(d.monto) || d.monto <= 0) return { ok: false, mensaje: 'Escriba el monto del anticipo.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_anticipo_estiba_libro', {
    p_cuadrilla: cuadrilla, p_fecha: d.fecha, p_monto: d.monto, p_medio: d.medio, p_referencia: d.referencia,
    p_recibio: d.recibio, p_ci: d.ci, p_comprobante: d.comprobante, p_nota: d.nota, p_confirmar: d.confirmar ?? false,
    p_cuenta: d.cuenta ?? null,
  });
  if (error) {
    if (error.message.startsWith('TOPE:')) return { ok: false, tope: true, mensaje: error.message.slice(5).trim() }; // control-errores: permitido (texto TOPE propio de la función)
    return { ok: false, mensaje: mensajeError(error) };
  }
  revalidatePath('/almacen/estiba', 'layout');
  const r = data as { id: string; numero: string; supera_tope: boolean; por_aprobar?: boolean };
  return {
    ok: true, id: r.id, numero: r.numero,
    mensaje: `Anticipo registrado con el recibo ${r.numero}.${r.supera_tope ? ' Quedó marcado como «sobre el tope».' : ''}${r.por_aprobar
      ? ' Es grande: queda por aprobar (otra persona de gerencia o el administrador) antes de entregarlo.' : ''}`,
  };
}

/** C3 · GERENCIA O ADMINISTRADOR (no quien lo registró): aprueba un anticipo grande; desde ahí se descuenta. */
export async function aprobarAnticipoEstiba(anticipo: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('aprobar_anticipo_estiba', { p_anticipo: anticipo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba', 'layout');
  return { ok: true, mensaje: 'Anticipo aprobado: ya se puede entregar y se descuenta en su semana.' };
}

/** C3 · GERENCIA O ADMINISTRADOR: rechaza un anticipo por aprobar, con motivo (queda anulado). */
export async function rechazarAnticipoEstiba(anticipo: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo del rechazo.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('rechazar_anticipo_estiba', { p_anticipo: anticipo, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba', 'layout');
  return { ok: true, mensaje: 'Anticipo rechazado: no se entrega ni se descuenta.' };
}

/** I1 · Paso 2: guarda la foto del recibo firmado (ya subida al almacenamiento) de un anticipo o un pago. */
export async function subirComprobanteEstiba(tipo: 'anticipo' | 'pago', id: string, ruta: string): Promise<Resultado> {
  if (tipo !== 'anticipo' && tipo !== 'pago') return { ok: false, mensaje: 'Recibo desconocido.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('subir_comprobante_estiba', { p_tipo: tipo, p_id: id, p_comprobante: ruta });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba', 'layout');
  return { ok: true, mensaje: 'Comprobante guardado: el recibo quedó firmado.' };
}

/** C3 · SOLO ADMINISTRADOR: monto desde el que un anticipo pasa a aprobación. */
export async function fijarAnticipoAprobarDesde(_: Resultado | null, f: FormData): Promise<Resultado> {
  const monto = numeroBs(texto(f, 'monto'));
  if (!Number.isFinite(monto) || monto < 0) return { ok: false, mensaje: 'Escriba el monto en bolivianos.', campo: 'monto', errorCampo: 'Ej. 1000' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_anticipo_aprobar_desde', { p_monto: monto });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba', 'layout');
  return { ok: true, mensaje: 'Listo: los anticipos de más de ese monto pasan a aprobación.' };
}

/** P4 · SOLO ADMINISTRADOR: anula un anticipo con motivo, mientras su semana siga abierta. */
export async function anularAnticipoEstiba(anticipo: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo de la anulación.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_anticipo_estiba', { p_anticipo: anticipo, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba', 'layout');
  return { ok: true, mensaje: 'Anticipo anulado: ya no se descuenta.' };
}

/** P3 · SOLO ADMINISTRADOR: anula un pago con motivo; la semana vuelve a «Aprobada». */
export async function anularPagoEstiba(pago: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo de la anulación.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_pago_estiba', { p_pago: pago, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen/estiba', 'layout');
  return { ok: true, mensaje: 'Pago anulado: la semana volvió a «Aprobada».' };
}

/** Registro tardío (caso 6273PFK, E3): el camión salió sin registros; se cargan los datos después, con motivo y constancia. */
export async function regularizarCamion(asignacionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = String(f.get('motivo') ?? '').trim();
  if (motivo.length < 10) return { ok: false, mensaje: 'Escriba qué pasó (al menos 10 letras): queda en el historial del camión.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('regularizar_camion', { p_asignacion: asignacionId, p_motivo: motivo });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  revalidatePath('/misiones', 'layout');
  return { ok: true, mensaje: 'Camión en regularización: registre ahora la llegada, los lotes, la balanza, la cuadrilla y el cierre.' };
}

// Trabajos de estiba sin camión: ventas locales y trabajos internos. Las reglas viven en la base (20280603120000).
async function rpcEstiba(rpc: string, args: Record<string, unknown>, ok: string): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc(rpc, args);
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/almacen', 'layout');
  revalidatePath('/erp', 'layout');
  return { ok: true, mensaje: ok };
}

/** ALMACÉN (el mismo día) O ADMINISTRACIÓN Y GERENCIA (días anteriores): quién cargó una venta local o qué trabajo se hizo después. */
export async function identificarEstibaje(nota: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const e = leerEstibaje(texto(f, 'estibaje'));
  if (!e.ok) return { ok: false, mensaje: e.error };
  return rpcEstiba('estiba_nota_registrar', { p_nota: nota, p: e.datos }, 'Estibaje registrado.');
}

/** ALMACÉN: trabajo adicional que no es de una venta ni de un camión (traslado, apilado, reclasificación…). */
export async function registrarTrabajoInterno(_: Resultado | null, f: FormData): Promise<Resultado> {
  const cantidad = leerMonto(texto(f, 'cantidad'));
  const efectiva = texto(f, 'efectiva');
  if (cantidad !== null && (!Number.isInteger(cantidad) || cantidad < 1)) return { ok: false, mensaje: 'Escriba los sacos en número entero.', campo: 'cantidad', errorCampo: 'Número entero.' };
  if (efectiva && !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(efectiva)) return { ok: false, mensaje: 'La fecha y hora no es válida.', campo: 'efectiva', errorCampo: 'Fecha y hora.' };
  return rpcEstiba('estiba_trabajo_interno', { p: {
    trabajo_id: texto(f, 'trabajo'), cuadrilla_id: texto(f, 'cuadrilla'), cantidad, referencia: texto(f, 'referencia'), observaciones: texto(f, 'observaciones'),
    efectiva: efectiva ? `${efectiva}:00-04:00` : null,
  } }, 'Trabajo registrado.');
}

/** ALMACÉN O ADMINISTRACIÓN: propone la cantidad correcta (0 si no hubo trabajo). La aprueba otra persona. */
export async function proponerCorreccionEstiba(labor: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const cantidad = leerMonto(texto(f, 'cantidad'));
  if (cantidad === null || cantidad < 0 || !Number.isInteger(cantidad)) return { ok: false, mensaje: 'Escriba la cantidad correcta: 0 si no hubo trabajo.', campo: 'cantidad', errorCampo: 'Número entero.' };
  return rpcEstiba('estiba_correccion_proponer', { p_labor: labor, p_cantidad: cantidad, p_motivo: texto(f, 'motivo') }, 'Corrección propuesta: espera la aprobación de otra persona.');
}

/** JEFE ADMINISTRATIVO FINANCIERO O GERENTE GENERAL: decide una corrección. */
export async function decidirCorreccionEstiba(id: string, aprobar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  return rpcEstiba('estiba_correccion_decidir', { p_id: id, p_aprobar: aprobar, p_motivo: texto(f, 'motivo') }, aprobar ? 'Corrección aprobada.' : 'Corrección rechazada.');
}
