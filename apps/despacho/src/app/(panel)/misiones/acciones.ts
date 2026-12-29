'use server';
import { revalidatePath } from 'next/cache';
import type { Etapa } from '@reynales/shared';
import { crearClienteServidor } from '@/lib/supabase/server';
import { MENSAJE_TELEFONO, normalizarTelefono } from '@/lib/tipos';
import type { DatosDocumento } from '@/lib/documentos';
import { leerKg, leerToneladas } from '@/lib/pesos';
import { libresParaCargar } from '@/lib/inventarioServidor';
import { leerUltimo, type Declaracion } from '@/lib/ultimoSaco';
import { repartir, type LoteReparto } from '@/lib/repartoLotes';
import { hoyBolivia } from '@/lib/reportes';
import { revisarNumeros } from '@/lib/numeros';
import { mensajeError, SIN_PERMISO_CAMBIO } from '@/lib/errores';
import { mensajeEnvioCompleto } from '@/lib/controlDespacho';
import { dentroDeHoras } from '@/lib/seguimiento';
import type { DatosRecepcion } from '@/app/transbordo/acciones';

export interface Resultado {
  ok: boolean;
  mensaje: string;
  campo?: string;
  errorCampo?: string;
  /** Misión ya creada (aunque falle un paso posterior): la página sube los documentos y la abre. */
  misionId?: string;
  codigo?: string;
  /** Aviso que se resuelve marcando una casilla y volviendo a guardar. */
  aviso?: 'factura_repetida';
}

/** WhatsApp del coordinador en formato internacional; error junto al campo si no se puede. */
function telefonoCoordinador(f: FormData): { valor: string | null; error?: Resultado } {
  const v = texto(f, 'telefono_coordinador');
  if (!v) return { valor: null };
  const normal = normalizarTelefono(v);
  if (!normal) {
    return {
      valor: null,
      error: { ok: false, mensaje: `Revise el WhatsApp del coordinador: «${v}» no tiene código de país.`, campo: 'telefono_coordinador', errorCampo: MENSAJE_TELEFONO },
    };
  }
  return { valor: normal };
}

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
/** «Entrega comprometida» (fecha y hora de Bolivia) en formato con zona horaria; null si está vacía. */
const fechaHoraBolivia = (f: FormData, k: string): string | null | undefined => {
  const v = texto(f, k);
  if (!v) return null;
  return /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v) ? `${v}:00-04:00` : undefined;
};
const numero = (f: FormData, k: string) => {
  const v = texto(f, k);
  return v === null ? null : Number(v.replace(',', '.'));
};

/** Datos del camión. En el tramo 1 el peso es de balanza; después de un transbordo, declarado. */
function datosAsignacion(f: FormData, tramo = 1) {
  return {
    transportista_id: texto(f, 'transportista_id'),
    conductor_id: texto(f, 'conductor_id'),
    vehiculo_id: texto(f, 'vehiculo_id'),
    tramo,
    toneladas_cargadas: tramo === 1 ? numero(f, 'toneladas_cargadas') : null,
    toneladas_declaradas: tramo > 1 ? numero(f, 'toneladas_declaradas') : null,
    ...(tramo > 1 ? { precinto: texto(f, 'precinto') } : {}),
  };
}

/**
 * Si el chofer o el camión ya están en otro viaje activo, devuelve un aviso
 * (salvo que despacho haya marcado «Asignar igual»).
 */
async function avisoOcupado(f: FormData): Promise<Resultado | null> {
  if (f.get('asignar_igual') === 'on') return null;
  const conductor = texto(f, 'conductor_id');
  const vehiculo = texto(f, 'vehiculo_id');
  if (!conductor || !vehiculo) return null;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('viajes_activos_de', { p_conductor: conductor, p_vehiculo: vehiculo });
  // Si no se pudo revisar, no se deja pasar en silencio: se pide reintentar.
  if (error) return { ok: false, mensaje: `No se pudo revisar si el chofer o el camión ya están en otro viaje. ${mensajeError(error, 'Intente de nuevo.')}` };
  const lista = (data ?? []) as { mision_codigo: string; placa: string; chofer: string; por_chofer: boolean; por_vehiculo: boolean }[];
  if (lista.length === 0) return null;
  const detalle = lista
    .map((v) => (v.por_chofer && v.por_vehiculo ? `${v.chofer} y ${v.placa}` : v.por_chofer ? `el chofer ${v.chofer}` : `el camión ${v.placa}`) + ` (misión ${v.mision_codigo})`)
    .join('; ');
  return {
    ok: false,
    mensaje: `Atención: ya está en un viaje activo ${detalle}. Si es correcto, marque «Asignar igual» y vuelva a guardar.`,
  };
}

/**
 * Aviso si la factura ya está en otra misión no cancelada (no bloquea: una factura puede
 * repartirse en dos misiones; se confirma con «Factura repetida: crear igual»).
 */
async function avisoFacturaRepetida(f: FormData): Promise<Resultado | null> {
  const factura = texto(f, 'factura');
  if (!factura || f.get('factura_igual') === 'on') return null;
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.from('misiones').select('codigo')
    .ilike('factura', factura.replace(/[%_\\]/g, (c) => `\\${c}`)).neq('etapa', 'cancelado').limit(3);
  if (error) return { ok: false, mensaje: `No se pudo revisar si la factura ya está en otra misión. ${mensajeError(error, 'Intente de nuevo.')}` };
  const codigos = (data ?? []).map((m) => m.codigo as string);
  if (codigos.length === 0) return null;
  return {
    ok: false,
    aviso: 'factura_repetida',
    campo: 'factura',
    errorCampo: `Ya está en ${codigos.join(', ')}.`,
    mensaje: `La factura ${factura} ya está en la misión ${codigos.join(', ')}. Si es correcto (por ejemplo, una factura repartida en dos misiones), marque «Factura repetida: crear igual» y vuelva a guardar.`,
  };
}

// Obligatorios de una misión nueva, con el nombre que ve el usuario.
const OBLIGATORIOS_MISION: [string, string][] = [
  ['cliente_id', 'el cliente'], ['origen_id', 'el origen'], ['destino_id', 'el destino'],
  ['transportista_id', 'el transportista'], ['conductor_id', 'el chofer'], ['vehiculo_id', 'el vehículo'],
];

export async function crearMision(_: Resultado | null, f: FormData): Promise<Resultado> {
  const falta = OBLIGATORIOS_MISION.find(([campo]) => !texto(f, campo));
  if (falta) return { ok: false, mensaje: `Falta elegir ${falta[1]}.`, campo: falta[0], errorCampo: 'Dato obligatorio.' };
  const conTransbordo = f.get('con_transbordo') === 'on';
  if (conTransbordo && !texto(f, 'transportista_tramo2')) {
    return { ok: false, mensaje: 'Falta elegir la empresa que hará el tramo después del transbordo.', campo: 'transportista_tramo2', errorCampo: 'Dato obligatorio.' };
  }
  const coordinador = telefonoCoordinador(f);
  if (coordinador.error) return coordinador.error;
  const ocupado = await avisoOcupado(f);
  if (ocupado) return ocupado;
  const repetida = await avisoFacturaRepetida(f);
  if (repetida) return repetida;
  const comprometida = fechaHoraBolivia(f, 'entrega_comprometida');
  if (comprometida === undefined) {
    return { ok: false, mensaje: 'Revise la fecha de entrega comprometida.', campo: 'entrega_comprometida', errorCampo: 'Fecha y hora no válidas.' };
  }
  const errorNumero = revisarNumeros({ tonelaje_objetivo: numero(f, 'tonelaje_objetivo'), ...datosAsignacion(f) });
  if (errorNumero) return errorNumero;
  if (!texto(f, 'producto_id')) {
    return { ok: false, mensaje: 'Elija el producto que se transporta.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  }
  const motivo = texto(f, 'fuera_programa_motivo');
  if (!motivo || motivo.length < 5) {
    return {
      ok: false,
      mensaje: 'Escriba por qué este viaje va fuera del Programa. Si es de un pedido, cree la misión desde Programa de envíos.',
      campo: 'fuera_programa_motivo', errorCampo: 'Al menos 5 letras.',
    };
  }
  const supabase = await crearClienteServidor();
  const datosMision = {
    cliente_id: texto(f, 'cliente_id'),
    origen_id: texto(f, 'origen_id'),
    destino_id: texto(f, 'destino_id'),
    factura: texto(f, 'factura'),
    guia: texto(f, 'guia'),
    dex: texto(f, 'dex'),
    // El disparador completa tipo_carga con el nombre del producto.
    producto_id: texto(f, 'producto_id'),
    tonelaje_objetivo: numero(f, 'tonelaje_objetivo'),
    telefono_coordinador: coordinador.valor,
    notas: texto(f, 'notas'),
    entrega_comprometida: comprometida,
    fuera_programa_motivo: motivo.slice(0, 300),
    // Clave del formulario: si llega dos veces (doble clic o reintento), la base devuelve la misma misión.
    clave_alta: /^[0-9a-f-]{36}$/i.test(texto(f, 'clave_alta') ?? '') ? texto(f, 'clave_alta') : null,
  };
  const tramo2 = conTransbordo ? { transportista_id: texto(f, 'transportista_tramo2'), lugar_inicio: texto(f, 'lugar_tramo2') } : null;

  // Todo en un solo paso: misión, tramo 2 y camión se crean juntos o no se crea nada.
  const { data: unPaso, error: errorUnPaso } = await supabase.rpc('crear_mision_completa', {
    p_mision: datosMision, p_asignacion: datosAsignacion(f), p_tramo2: tramo2,
  });
  if (errorUnPaso) {
    return { ok: false, mensaje: `No se pudo crear la misión: ${mensajeError(errorUnPaso)} No se guardó nada; revise los datos e intente de nuevo.` };
  }
  const r = unPaso as { id: string; codigo: string };
  revalidatePath('/misiones');
  return { ok: true, misionId: r.id, codigo: r.codigo, mensaje: `Misión ${r.codigo} creada.` };
}

export async function editarMision(misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const tonelaje = numero(f, 'tonelaje_objetivo');
  if (tonelaje !== null && (Number.isNaN(tonelaje) || tonelaje < 0)) return { ok: false, mensaje: 'El tonelaje debe ser un número.' };
  const coordinador = telefonoCoordinador(f);
  if (coordinador.error) return coordinador.error;
  const comprometida = fechaHoraBolivia(f, 'entrega_comprometida');
  if (comprometida === undefined) {
    return { ok: false, mensaje: 'Revise la fecha de entrega comprometida.', campo: 'entrega_comprometida', errorCampo: 'Fecha y hora no válidas.' };
  }
  const { data, error } = await supabase
    .from('misiones')
    .update({
      entrega_comprometida: comprometida,
      factura: texto(f, 'factura'),
      guia: texto(f, 'guia'),
      dex: texto(f, 'dex'),
      // Solo si eligió un producto: un texto antiguo fuera del catálogo se conserva.
      ...(texto(f, 'producto_id') ? { producto_id: texto(f, 'producto_id') } : {}),
      tonelaje_objetivo: tonelaje,
      telefono_coordinador: coordinador.valor,
      notas: texto(f, 'notas'),
    })
    .eq('id', misionId)
    .select('id');
  if (error) return { ok: false, mensaje: `No se pudo guardar: ${mensajeError(error)}` };
  if (!data?.length) return { ok: false, mensaje: SIN_PERMISO_CAMBIO };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Datos de la misión actualizados.' };
}

export async function agregarCamion(misionId: string, tramo: number, _: Resultado | null, f: FormData): Promise<Resultado> {
  const declaradas = numero(f, 'toneladas_declaradas');
  if (tramo > 1 && declaradas !== null && (Number.isNaN(declaradas) || declaradas < 0)) {
    return { ok: false, mensaje: 'Las toneladas deben ser un número.', campo: 'toneladas_declaradas', errorCampo: 'Escriba un número, por ejemplo 14,5.' };
  }
  if (tramo > 1 && !texto(f, 'precinto')) {
    return { ok: false, mensaje: 'Escriba el número de precinto del camión.', campo: 'precinto', errorCampo: 'Dato obligatorio.' };
  }
  const errorNumero = revisarNumeros(datosAsignacion(f, tramo));
  if (errorNumero) return errorNumero;
  const ocupado = await avisoOcupado(f);
  if (ocupado) return ocupado;
  const supabase = await crearClienteServidor();
  const datos = datosAsignacion(f, tramo);
  const causaExtra = texto(f, 'causa_extra');
  if (tramo === 1 && f.get('envio_completo') === '1') {
    // Regla 3: envío completo → solo con causa (el envío pasa a un camión más).
    if (!causaExtra || causaExtra.length < 5) {
      return { ok: false, mensaje: 'Este envío ya tiene todos sus camiones. Agréguelo en el envío que tiene cupo, o escriba la causa para sumarlo aquí.', campo: 'causa_extra', errorCampo: 'Al menos 5 letras.' };
    }
    if (!datos.transportista_id || !datos.conductor_id || !datos.vehiculo_id) {
      return { ok: false, mensaje: 'Elija transportista, camión y chofer.' };
    }
    const { error } = await supabase.rpc('agregar_camion_extra', {
      p_mision: misionId, p_transportista: datos.transportista_id, p_conductor: datos.conductor_id,
      p_vehiculo: datos.vehiculo_id, p_causa: causaExtra, p_toneladas: datos.toneladas_cargadas,
    });
    if (error) return { ok: false, mensaje: `No se pudo agregar el camión: ${mensajeError(error)}` };
    revalidatePath(`/misiones/${misionId}`);
    revalidatePath('/programa');
    return { ok: true, mensaje: 'Camión agregado con su causa: el envío suma un camión más. Genere ahora la invitación para el chofer.' };
  }
  const { error } = await supabase.from('asignaciones').insert({ mision_id: misionId, ...datos });
  if (error) {
    const completo = mensajeEnvioCompleto(error.message ?? '');
    if (completo) return { ok: false, mensaje: `Envío completo: ${completo}` };
    return { ok: false, mensaje: `No se pudo agregar el camión: ${mensajeError(error)}` };
  }
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Camión agregado. Genere ahora la invitación para el chofer.' };
}

/** Agrega un transbordo: el tramo siguiente, con la empresa que lo hará y el lugar aproximado. */
export async function agregarTransbordo(misionId: string, numeroTramo: number, _: Resultado | null, f: FormData): Promise<Resultado> {
  const transportista = texto(f, 'transportista_tramo');
  if (!transportista) return { ok: false, mensaje: 'Falta elegir la empresa del nuevo tramo.', campo: 'transportista_tramo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.from('tramos').insert({
    mision_id: misionId, numero: numeroTramo, transportista_id: transportista, lugar_inicio: texto(f, 'lugar_tramo'),
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: `Transbordo registrado. Agregue los camiones del tramo ${numeroTramo} cuando los conozca.` };
}

/** Corrige el lugar de transbordo o la empresa de un tramo. */
export async function editarTramo(misionId: string, tramoId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.from('tramos')
    .update({ transportista_id: texto(f, 'transportista_tramo'), lugar_inicio: texto(f, 'lugar_tramo'), ubicacion_id: texto(f, 'ubicacion_tramo') })
    .eq('id', tramoId)
    .select('id');
  if (error) return { ok: false, mensaje: mensajeError(error) };
  if (!data?.length) return { ok: false, mensaje: SIN_PERMISO_CAMBIO };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Tramo actualizado.' };
}

/** Toneladas declaradas de un camión después del transbordo (no puede superar lo pesado en fábrica + 0,5 %). */
export async function fijarToneladasDeclaradas(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const valor = numero(f, 'toneladas_declaradas');
  if (valor !== null && (Number.isNaN(valor) || valor < 0)) {
    return { ok: false, mensaje: 'Escriba un número, por ejemplo 14,5.', campo: 'toneladas_declaradas', errorCampo: 'Número no válido.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.from('asignaciones').update({ toneladas_declaradas: valor }).eq('id', asignacionId).select('id');
  if (error) return { ok: false, mensaje: mensajeError(error) };
  if (!data?.length) return { ok: false, mensaje: SIN_PERMISO_CAMBIO };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Toneladas guardadas.' };
}

export async function crearInvitacion(asignacionId: string) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('crear_invitacion', { p_asignacion: asignacionId, p_horas: 72 });
  if (error) return { ok: false as const, mensaje: mensajeError(error) };
  const fila = (data as { codigo: string; vence_en: string }[])[0]!;
  return { ok: true as const, codigo: fila.codigo, venceEn: fila.vence_en };
}

export async function atenderEmergencia(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nota = texto(f, 'nota');
  if (!nota) return { ok: false, mensaje: 'Escriba qué se hizo (ej. "se llamó al chofer, está bien, se envió mecánico").' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('atender_emergencia', { p_asignacion: asignacionId, p_nota: nota });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Emergencia marcada como atendida.' };
}

export async function cambiarEtapaManual(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const etapa = texto(f, 'etapa');
  if ((etapa === 'entregado' || etapa === 'cancelado') && (texto(f, 'nota') ?? '').length < 5) {
    return { ok: false, mensaje: 'Escriba el motivo: queda en el historial del camión.', campo: 'nota', errorCampo: 'Al menos 5 letras.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cambiar_etapa_manual', {
    p_asignacion: asignacionId,
    p_etapa: texto(f, 'etapa') as Etapa,
    p_nota: texto(f, 'nota'),
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Etapa actualizada (modo manual).' };
}

/** Minutos sin moverse para avisar «Detenido» (todos los usuarios del panel). */
export async function fijarMinutosDetenido(_: Resultado | null, f: FormData): Promise<Resultado> {
  const minutos = numero(f, 'minutos');
  if (minutos === null || !Number.isInteger(minutos) || minutos < 10 || minutos > 720) {
    return { ok: false, mensaje: 'Escriba un número entero de minutos entre 10 y 720.', campo: 'minutos', errorCampo: 'Entre 10 y 720 minutos.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_minutos_detenido', { p_minutos: minutos });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/');
  revalidatePath('/ajustes-tablero');
  return { ok: true, mensaje: `Listo: se avisará «Detenido» a los ${minutos} minutos sin moverse.` };
}

/** Horas sin contacto del teléfono para el aviso amarillo y la alerta roja del tablero (solo administrador). */
export async function fijarHorasSinContacto(_: Resultado | null, f: FormData): Promise<Resultado> {
  const aviso = numero(f, 'aviso');
  const alerta = numero(f, 'alerta');
  if (aviso === null || !Number.isFinite(aviso) || aviso < 0.5 || aviso > 24) {
    return { ok: false, mensaje: 'Escriba las horas del aviso amarillo (entre 0,5 y 24).', campo: 'aviso', errorCampo: 'Entre 0,5 y 24 horas.' };
  }
  if (alerta === null || !Number.isFinite(alerta) || alerta <= aviso || alerta > 48) {
    return { ok: false, mensaje: 'La alerta roja debe ser mayor que el aviso amarillo (máximo 48 h).', campo: 'alerta', errorCampo: 'Mayor que el aviso, hasta 48 h.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_minutos_sin_contacto', { p_aviso: Math.round(aviso * 60), p_alerta: Math.round(alerta * 60) });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/');
  revalidatePath('/ajustes-tablero');
  return { ok: true, mensaje: `Listo: amarillo a las ${aviso} h y rojo a las ${alerta} h sin contacto.` };
}

/** Parámetros del seguimiento (F0-B): aplicación antes de la salida, aplicación sin vincular, sin primera posición, próxima verificación y aviso a gerencia. */
export async function fijarPlazosSeguimiento(_: Resultado | null, f: FormData): Promise<Resultado> {
  const entero = (campo: string, min: number, max: number) => {
    const v = numero(f, campo);
    return v !== null && Number.isInteger(v) && v >= min && v <= max ? v : null;
  };
  const reglas = [['sin_app_min', 15, 1440, 'minutos'], ['sin_gps_min', 15, 1440, 'minutos'], ['verificar_h', 1, 72, 'horas'], ['escalar_h', 2, 168, 'horas']] as const;
  const valores: number[] = [];
  for (const [campo, min, max, unidad] of reglas) {
    const v = entero(campo, min, max);
    if (v === null) return { ok: false, mensaje: 'Revise los plazos del seguimiento.', campo, errorCampo: `Un número entero de ${min} a ${max} ${unidad}.` };
    valores.push(v);
  }
  if (valores[3]! <= valores[2]!) return { ok: false, mensaje: 'Revise los plazos del seguimiento.', campo: 'escalar_h', errorCampo: 'Debe ser mayor que la comprobación manual.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_plazos_seguimiento', { p_app_antes: texto(f, 'app_antes') === 'si', p_sin_app_min: valores[0], p_sin_gps_min: valores[1], p_verificar_h: valores[2], p_escalar_h: valores[3] });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath('/ajustes-tablero');
  return { ok: true, mensaje: 'Listo: los plazos del seguimiento quedaron guardados.' };
}

const refrescarSeguimiento = (misionId: string) => { revalidatePath(`/misiones/${misionId}`); revalidatePath('/'); };

/** Contacto humano con el camión: confirma que se habló, no cambia la señal GPS. */
export async function registrarContacto(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const cuando = fechaHoraBolivia(f, 'contactado_en');
  if (cuando === undefined) return { ok: false, mensaje: 'Revise la hora del contacto.', campo: 'contactado_en', errorCampo: 'Fecha y hora no válidas.' };
  if (!texto(f, 'resultado')) return { ok: false, mensaje: 'Elija el resultado del contacto.', campo: 'resultado', errorCampo: 'Elija una opción.' };
  const proxima = dentroDeHoras(texto(f, 'verificar_h'));
  if (!proxima) return { ok: false, mensaje: 'Elija cuándo se vuelve a verificar.', campo: 'verificar_h', errorCampo: 'Elija una opción.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('seguimiento_registrar_contacto', {
    p_asignacion: asignacionId, p_contactado_en: cuando, p_fuente: texto(f, 'fuente'), p_con_quien: texto(f, 'con_quien'),
    p_resultado: texto(f, 'resultado'), p_lugar: texto(f, 'lugar'), p_nota: texto(f, 'nota'), p_proxima: proxima,
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescarSeguimiento(misionId);
  return { ok: true, mensaje: 'Contacto guardado.' };
}

export async function anularContacto(contactoId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('seguimiento_anular_contacto', { p_id: contactoId, p_motivo: texto(f, 'motivo') });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescarSeguimiento(misionId);
  return { ok: true, mensaje: 'Contacto anulado.' };
}

export async function asignarSeguimiento(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  if (!texto(f, 'responsable')) return { ok: false, mensaje: 'Elija el responsable.', campo: 'responsable', errorCampo: 'Elija una persona.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('seguimiento_asignar', {
    p_asignacion: asignacionId, p_responsable: texto(f, 'responsable'), p_proxima: dentroDeHoras(texto(f, 'verificar_h')),
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescarSeguimiento(misionId);
  return { ok: true, mensaje: 'Responsable guardado.' };
}

/** Pide una excepción (sin cobertura o seguimiento manual). Si la pide gerencia o el administrador, queda autorizada. */
export async function pedirExcepcion(asignacionId: string, misionId: string, tipo: 'sin_cobertura' | 'manual', _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('seguimiento_excepcion_pedir', {
    p_asignacion: asignacionId, p_tipo: tipo, p_motivo: texto(f, 'motivo'), p_horas: numero(f, 'horas'),
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescarSeguimiento(misionId);
  return { ok: true, mensaje: data === 'autorizada' ? 'Excepción autorizada.' : 'Pedido enviado a gerencia. Mientras no se autorice, los avisos siguen.' };
}

export async function resolverExcepcion(excepcionId: string, misionId: string, accion: 'autorizada' | 'rechazada' | 'retirada', _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('seguimiento_excepcion_resolver', { p_id: excepcionId, p_accion: accion, p_respuesta: texto(f, 'motivo') });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  refrescarSeguimiento(misionId);
  return { ok: true, mensaje: accion === 'autorizada' ? 'Excepción autorizada.' : accion === 'rechazada' ? 'Excepción rechazada.' : 'Excepción retirada: el camión vuelve al seguimiento por aplicación.' };
}

/** Crea (o reemplaza) el enlace de seguimiento que se envía al cliente. */
export async function crearEnlaceSeguimiento(misionId: string) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('crear_enlace_seguimiento', { p_mision: misionId });
  if (error || typeof data !== 'string') return { ok: false as const, mensaje: mensajeError(error, 'No se pudo crear el enlace.') };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true as const, token: data };
}

/** Genera (o cambia) el PIN de 6 dígitos con que el cliente ve los documentos. Se muestra una sola vez. */
export async function generarPinEnlace(misionId: string) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('generar_pin_enlace', { p_mision: misionId });
  if (error || typeof data !== 'string') return { ok: false as const, mensaje: mensajeError(error, 'No se pudo generar el PIN.') };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true as const, pin: data };
}

/** Anula el enlace del cliente: deja de funcionar de inmediato. */
export async function anularEnlaceSeguimiento(misionId: string) {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_enlace_seguimiento', { p_mision: misionId });
  if (error) return { ok: false as const, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true as const };
}

/** Despacho registra un documento ya subido al almacenamiento (y, si corresponde, reemplaza la versión anterior). */
export async function registrarDocumentoDespacho(misionId: string, d: DatosDocumento) {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.from('documentos').insert({
    mision_id: misionId, asignacion_id: d.asignacionId, tipo: d.tipo, etiqueta: d.etiqueta ?? null, numero: d.numero, ruta_archivo: d.ruta,
    nombre_original: d.nombre.slice(0, 200), tipo_mime: d.tipoMime, tamano_bytes: d.tamano,
  }).select('id').single();
  if (error || !data) return { ok: false, mensaje: `No se pudo guardar el documento: ${mensajeError(error)}` };
  if (d.reemplaza) {
    const { error: errorReemplazo } = await supabase.rpc('reemplazar_documento', { p_anterior: d.reemplaza, p_nuevo: data.id });
    if (errorReemplazo) return { ok: false, mensaje: `Se guardó el documento, pero no se marcó el reemplazo: ${mensajeError(errorReemplazo)}` };
  }
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Documento guardado.' };
}

/** Agrega (o corrige, con loteId) un lote de producción del camión que sale de fábrica. */
export async function guardarLote(asignacionId: string, misionId: string, loteId: string | null, _: Resultado | null, f: FormData): Promise<Resultado> {
  const presentacion = texto(f, 'presentacion');
  const unidades = numero(f, 'unidades');
  const kg = numero(f, 'kg');
  if (!texto(f, 'producto_id')) return { ok: false, mensaje: 'Elija el producto del lote.', campo: 'producto_id', errorCampo: 'Dato obligatorio.' };
  if (!texto(f, 'lote')) return { ok: false, mensaje: 'Escriba el número de lote.', campo: 'lote', errorCampo: 'Dato obligatorio.' };
  if (presentacion === 'granel') {
    if (kg === null || Number.isNaN(kg) || kg <= 0) return { ok: false, mensaje: 'En granel escriba el peso del lote en kg.', campo: 'kg', errorCampo: 'Por ejemplo 12500.' };
  } else if (unidades === null || !Number.isInteger(unidades) || unidades <= 0) {
    return { ok: false, mensaje: 'Escriba cuántos sacos o big bags del lote van en el camión.', campo: 'unidades', errorCampo: 'Un número entero, por ejemplo 400.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_lote', {
    p_asignacion: asignacionId,
    p_lote_id: loteId,
    p_datos: {
      producto_id: texto(f, 'producto_id'), lote: texto(f, 'lote'), fecha_produccion: texto(f, 'fecha_produccion'),
      presentacion, unidades: presentacion === 'granel' ? null : unidades, kg: presentacion === 'granel' ? kg : null,
    },
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: loteId ? 'Lote corregido.' : 'Lote agregado.' };
}

type Subida = { ok: true; hechos: string[]; repetida: boolean } | { ok: false; resultado: Resultado };
/**
 * Sube los lotes al camión de una sola vez: entran todos o ninguno, y el reintento de la misma carga no descuenta otra vez.
 * En una base sin 20280821000100 se cargan uno por uno, como antes.
 */
async function subirLotes(supabase: Awaited<ReturnType<typeof crearClienteServidor>>, asignacionId: string, lineas: { id: string; codigo: string; cantidad: number }[], f: FormData): Promise<Subida> {
  const no = (mensaje: string, campo?: string): Subida => ({ ok: false, resultado: { ok: false, mensaje, campo, errorCampo: campo ? mensaje : undefined } });
  const declarados = new Map<string, Declaracion>();
  for (const l of lineas) {
    const u = leerUltimo((k) => f.get(k), `_${l.id}`);
    if (!u.ok) return no(u.error, u.campo);
    if (u.datos) declarados.set(l.id, u.datos);
  }
  // El inventario pudo cambiar mientras se escribía: lo declarado de un lote que ya no entra no se pierde en silencio.
  const escritos = [...f.keys()].filter((k) => k.startsWith('kg_ultimo_') && String(f.get(k)).trim() !== '').length;
  if (escritos !== declarados.size) return no('El reparto entre lotes cambió mientras escribía. Revise los lotes y el peso del último bulto, y cargue de nuevo.');
  const uid = texto(f, 'uid');
  if (uid) {
    const { data, error } = await supabase.rpc('cargar_lotes_camion', { p_asignacion: asignacionId, p_uid: uid, p_lineas: lineas.map((l) => ({ lote_id: l.id, cantidad: l.cantidad, ...declarados.get(l.id) })) });
    if (!error) {
      const r = data as { lotes: { lote: string; cantidad: number }[]; repetida?: boolean };
      return { ok: true, repetida: r.repetida === true, hechos: r.lotes.map((x) => `${x.lote} (${Number(x.cantidad).toLocaleString('es-BO')})`) };
    }
    if (error.code !== 'PGRST202' && error.code !== '42883') return no(mensajeError(error), /quedan|enteros/.test(error.message) ? 'cantidad' : undefined);
  }
  if (declarados.size) return no('El peso del último bulto todavía no está habilitado. Avise al administrador del sistema.');
  const hechos: string[] = [];
  for (const l of lineas) {
    const { error } = await supabase.rpc('cargar_lote_producido', { p_asignacion: asignacionId, p_lote: l.id, p_cantidad: l.cantidad });
    if (error) return no(`${l.codigo ? `No se pudo cargar el lote ${l.codigo}: ` : ''}${mensajeError(error)}${hechos.length ? ` Ya se cargaron: ${hechos.join(', ')}.` : ''}`, lineas.length === 1 && /quedan|enteros/.test(error.message) ? 'cantidad' : undefined);
    hechos.push(`${l.codigo} (${l.cantidad.toLocaleString('es-BO')})`);
  }
  return { ok: true, hechos, repetida: false };
}

/** B3: carga un lote del inventario en el camión; el saldo del lote baja solo. */
export async function cargarLoteInventario(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const lote = texto(f, 'lote_producido_id');
  if (!lote) return { ok: false, mensaje: 'Elija el lote.', campo: 'lote_producido_id', errorCampo: 'Dato obligatorio.' };
  // «580» sacos o «12.500» kg (punto de miles), como se escribe en Bolivia.
  const cantidad = leerKg(texto(f, 'cantidad') ?? '');
  if (cantidad === null || Number.isNaN(cantidad) || cantidad <= 0) {
    return { ok: false, mensaje: 'Escriba cuánto sube al camión.', campo: 'cantidad', errorCampo: 'Un número mayor que cero.' };
  }
  const supabase = await crearClienteServidor();
  const r = await subirLotes(supabase, asignacionId, [{ id: lote, codigo: '', cantidad }], f);
  if (!r.ok) return r.resultado;
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/almacen', 'layout');
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: r.repetida ? 'Esta carga ya estaba registrada: no se descontó otra vez.' : 'Lote cargado. El saldo del inventario ya bajó.' };
}

/**
 * Carga del inventario con reparto automático: se escribe cuánto sube del producto y se descuenta
 * de los lotes liberados en orden FEFO (primero el que vence antes). Con «modo=manual» carga un solo lote.
 */
export async function cargarInventario(asignacionId: string, misionId: string, previo: Resultado | null, f: FormData): Promise<Resultado> {
  if (texto(f, 'modo') !== 'auto') return cargarLoteInventario(asignacionId, misionId, previo, f);
  const producto = texto(f, 'producto_inventario');
  if (!producto) return { ok: false, mensaje: 'Elija el producto.' };
  const cantidad = leerKg(texto(f, 'cantidad') ?? '');
  if (cantidad === null || Number.isNaN(cantidad) || cantidad <= 0) {
    return { ok: false, mensaje: 'Escriba cuánto sube al camión.', campo: 'cantidad', errorCampo: 'Un número mayor que cero.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error: errLotes } = await supabase.from('lotes_producidos')
    .select('id, codigo, vence, fecha_produccion, presentacion, estado, saldo_unidades, saldo_kg')
    .eq('producto_id', producto).eq('clase', 'terminado').gt('saldo_kg', 0).limit(500);
  if (errLotes) return { ok: false, mensaje: mensajeError(errLotes) };
  const libres = await libresParaCargar(supabase, asignacionId);
  const reparto = repartir(((data ?? []) as LoteReparto[]).map((l) => ({ ...l, ...libres(l.id) })), cantidad, hoyBolivia());
  if (reparto.lineas.length === 0) {
    return { ok: false, mensaje: 'No queda nada libre de este producto para este camión: lo demás está sin liberar, vencido o reservado para otra venta. Revise Existencias o elija el lote a mano.' };
  }
  if (reparto.falta > 0) {
    const msg = `Solo hay ${reparto.disponible.toLocaleString('es-BO')} ${reparto.presentacion === 'granel' ? 'kg' : 'sacos'} libres de este producto para este camión. Baje la cantidad o elija el lote a mano.`;
    return { ok: false, mensaje: msg, campo: 'cantidad', errorCampo: msg };
  }
  const r = await subirLotes(supabase, asignacionId, reparto.lineas, f);
  if (!r.ok) {
    revalidatePath(`/misiones/${misionId}`);
    return r.resultado;
  }
  const hechos = r.hechos;
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/almacen', 'layout');
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: `${r.repetida ? 'Esta carga ya estaba registrada. ' : ''}Cargado de ${hechos.length === 1 ? 'el lote' : `${hechos.length} lotes`}: ${hechos.join(', ')}. El saldo del inventario ya bajó.` };
}

/** Quita un lote cargado por error (queda en el historial del camión). */
export async function quitarLote(loteId: string, misionId: string, _: Resultado | null, _f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('quitar_lote', { p_lote_id: loteId });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/almacen', 'layout');
  revalidatePath('/lotes', 'layout');
  return { ok: true, mensaje: 'Lote quitado. Si venía del inventario, volvió al saldo.' };
}

/** Ticket de balanza: con peso bruto y tara (kg), o solo el neto (t). */
export async function registrarBalanza(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  // Pesos como se escriben en Bolivia: «45.650» kg (punto de miles) y «29,6» t (coma decimal).
  const bruto = leerKg(texto(f, 'peso_bruto_kg') ?? '');
  const tara = leerKg(texto(f, 'tara_kg') ?? '');
  const neto = leerToneladas(texto(f, 'neto_t') ?? '');
  for (const [campo, v] of [['peso_bruto_kg', bruto], ['tara_kg', tara], ['neto_t', neto]] as const) {
    if (v !== null && (Number.isNaN(v) || v <= 0)) return { ok: false, mensaje: 'Revise los pesos: deben ser números positivos.', campo, errorCampo: 'Número no válido.' };
  }
  if ((bruto === null) !== (tara === null)) {
    return { ok: false, mensaje: 'Escriba el peso bruto y la tara, o solo el neto.', campo: bruto === null ? 'peso_bruto_kg' : 'tara_kg', errorCampo: 'Falta este dato.' };
  }
  if (!texto(f, 'ticket_balanza')) {
    return { ok: false, mensaje: 'Escriba el número del ticket de balanza.', campo: 'ticket_balanza', errorCampo: 'Dato obligatorio.' };
  }
  if (bruto === null && neto === null) {
    return { ok: false, mensaje: 'Escriba el peso bruto y la tara del ticket (o el neto en toneladas).', campo: 'peso_bruto_kg', errorCampo: 'Dato obligatorio.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_balanza', {
    p_asignacion: asignacionId, p_ticket: texto(f, 'ticket_balanza'), p_bruto_kg: bruto, p_tara_kg: tara, p_neto_t: bruto === null ? neto : null,
  });
  if (error?.message.includes('bruto debe ser mayor')) return { ok: false, mensaje: mensajeError(error), campo: 'peso_bruto_kg', errorCampo: 'Debe ser mayor que la tara.' };
  if (error?.message.includes('entre 0 y 60')) return { ok: false, mensaje: mensajeError(error), campo: bruto === null ? 'neto_t' : 'peso_bruto_kg', errorCampo: 'Revise el peso.' };
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/almacen', 'layout');
  return { ok: true, mensaje: `Balanza guardada: neto ${Number(data).toLocaleString('es-BO', { maximumFractionDigits: 2 })} t.` };
}

/**
 * LOGÍSTICA: prueba de entrega de un camión ya entregado (el chofer usó la app anterior o no pudo).
 * La guía firmada se sube aparte, en Documentos.
 */
export async function registrarEntrega(asignacionId: string, misionId: string, porUnidades: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const recibido = texto(f, 'recibido_por');
  if (!recibido || recibido.length < 2) return { ok: false, mensaje: 'Escriba quién recibió la carga.', campo: 'recibido_por', errorCampo: 'Dato obligatorio.' };
  const completo = f.get('completo') === 'si';
  const datos: Record<string, unknown> = {
    recibido_por: recibido, completo, novedad: texto(f, 'novedad') ?? 'sin_novedad', nota: texto(f, 'nota'),
  };
  if (!completo) {
    // «29.400» kg son 29.400 kg (punto de miles), no 29,4.
    const n = porUnidades ? Number((texto(f, 'cantidad') ?? '').replace(/[.\s]/g, '')) : leerKg(texto(f, 'cantidad') ?? '') ?? NaN;
    if (!texto(f, 'cantidad') || !Number.isFinite(n) || n < 0 || (porUnidades && !Number.isInteger(n))) {
      return { ok: false, mensaje: porUnidades ? 'Escriba cuántas unidades recibieron (número entero).' : 'Escriba cuántos kg recibieron.', campo: 'cantidad', errorCampo: 'Número no válido.' };
    }
    datos[porUnidades ? 'unidades' : 'kg'] = n;
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_entrega_despacho', { p_asignacion: asignacionId, p_datos: datos });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/cumplimiento');
  return { ok: true, mensaje: 'Prueba de entrega registrada.' };
}

/** Llegada a destino anotada por logística (si el camión llegó sin señal o la automática no se registró). */
export async function registrarLlegadaDestino(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const v = f.get('momento');
  if (typeof v !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v)) {
    return { ok: false, mensaje: 'Escriba la fecha y hora de llegada.', campo: 'momento', errorCampo: 'Dato obligatorio.' };
  }
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_llegada_destino', { p_asignacion: asignacionId, p_momento: `${v}:00-04:00` });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Llegada a destino guardada.' };
}

/** Aduana en un paso de frontera (ola 2, entrega 5): lo informa el agente de aduana. */
export async function registrarPasoFrontera(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const frontera = f.get('frontera');
  if (typeof frontera !== 'string' || !frontera) {
    return { ok: false, mensaje: 'Elija el paso de frontera.', campo: 'frontera', errorCampo: 'Dato obligatorio.' };
  }
  const texto = (k: string) => {
    const v = f.get(k);
    return typeof v === 'string' && v.trim() ? v.trim() : null;
  };
  const hora = (k: string) => {
    const v = texto(k);
    return v && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v) ? `${v}:00-04:00` : null;
  };
  const canal = texto('canal');
  if (canal && !['verde', 'amarillo', 'rojo'].includes(canal)) return { ok: false, mensaje: 'El canal debe ser verde, amarillo o rojo.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('registrar_paso_frontera', {
    p_asignacion: asignacionId, p_frontera: frontera, p_canal: canal, p_numero: texto('numero'), p_agente: texto('agente'),
    p_llegada: hora('llegada'), p_canal_en: hora('canal_en'), p_levante: hora('levante'), p_salida: hora('salida'), p_notas: texto('notas'),
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Aduana guardada.' };
}

/** Reportes R6: ajuste al costo del flete de un camión (monto vacío = quitar el ajuste). */
export async function fijarAjusteCosto(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const textoMonto = texto(f, 'monto');
  // Acepta «1.250,50» y «1250.50».
  const monto = textoMonto === null ? null : Number(/,\d{1,2}$/.test(textoMonto) ? textoMonto.replace(/\./g, '').replace(',', '.') : textoMonto.replace(/,/g, ''));
  if (monto !== null && (!Number.isFinite(monto) || Math.abs(monto) > 1_000_000)) {
    return { ok: false, mensaje: 'Escriba un monto, por ejemplo 350 o -200 para un descuento.', campo: 'monto', errorCampo: 'Monto no válido.' };
  }
  const moneda = texto(f, 'moneda') === 'USD' ? 'USD' : 'BOB';
  const motivo = texto(f, 'motivo');
  if (monto !== null && !motivo) return { ok: false, mensaje: 'Escriba el motivo del ajuste.', campo: 'motivo', errorCampo: 'Obligatorio con un monto.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_ajuste_costo', { p_asignacion: asignacionId, p_monto: monto, p_moneda: moneda, p_motivo: motivo });
  if (error) {
    const falta = error.message.includes('Could not find the function');
    return { ok: false, mensaje: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/reportes/costos');
  return { ok: true, mensaje: monto === null ? 'Ajuste quitado.' : 'Ajuste guardado.' };
}

/** Reportes R7a: costo directo del viaje de un camión (tarifa vacía = quitarlo). */
export async function fijarCostoViaje(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const textoTarifa = texto(f, 'tarifa');
  const tarifa = textoTarifa === null ? null : Number(/,\d{1,2}$/.test(textoTarifa) ? textoTarifa.replace(/\./g, '').replace(',', '.') : textoTarifa.replace(/,/g, ''));
  if (tarifa !== null && (!Number.isFinite(tarifa) || tarifa <= 0 || tarifa > 1_000_000)) {
    return { ok: false, mensaje: 'Escriba la tarifa, por ejemplo 3500 o 20.', campo: 'tarifa', errorCampo: 'Tarifa no válida.' };
  }
  const tipo = texto(f, 'tarifa_tipo') ?? 'viaje';
  const moneda = texto(f, 'moneda') === 'USD' ? 'USD' : 'BOB';
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_costo_viaje', { p_asignacion: asignacionId, p_tarifa: tarifa, p_tipo: tipo, p_moneda: moneda });
  if (error) {
    const falta = error.message.includes('Could not find the function');
    return { ok: false, mensaje: falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  revalidatePath(`/misiones/${misionId}`);
  revalidatePath('/reportes', 'layout');
  return { ok: true, mensaje: tarifa === null ? 'Costo del viaje quitado.' : 'Costo del viaje guardado.' };
}

/** Aviso de despacho a la app del chofer (entrega A4): texto libre de hasta 200 caracteres o uno rápido. */
export async function enviarAvisoChofer(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const aviso = (texto(f, 'aviso') ?? texto(f, 'aviso_rapido') ?? '').trim();
  if (!aviso) return { ok: false, mensaje: 'Escriba el aviso o elija uno rápido.', campo: 'aviso', errorCampo: 'Falta el aviso.' };
  if (aviso.length > 200) return { ok: false, mensaje: 'El aviso puede tener hasta 200 caracteres.', campo: 'aviso', errorCampo: 'Máximo 200 caracteres.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('enviar_aviso_chofer', { p_asignacion: asignacionId, p_texto: aviso });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  return { ok: true, mensaje: 'Aviso enviado. Llega al teléfono con el siguiente envío de ubicaciones (unos 4 minutos en Bolivia).' };
}

/**
 * M3a (LOG-1): despacho registra la recepción en el transbordo cuando la empresa del tramo siguiente
 * no tiene cuenta de operador. Mismas reglas que el operador: precinto con foto, ticket en granel y
 * aviso (sin bloqueo) si falta carga. Cierra el viaje del camión que entregó.
 */
export async function registrarRecepcionDespacho(asignacionId: string, misionId: string, d: DatosRecepcion): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('registrar_recepcion_despacho', { p_asignacion: asignacionId, p_datos: d });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  const r = data as { fuera_tolerancia?: boolean } | null;
  return {
    ok: true,
    mensaje: r?.fuera_tolerancia
      ? 'Recepción guardada con diferencia: quedó la incidencia en el historial del camión.'
      : 'Recepción guardada: el camión quedó «Entregado en transbordo».',
  };
}

/**
 * M3b (LOG-3): «Cambiar chofer» (relevo, mismo camión) o «Pasar la carga a otro camión» (avería). El viaje,
 * la carga, los lotes y la balanza siguen iguales; el código del chofer anterior se revoca.
 */
export async function cambiarCamion(asignacionId: string, misionId: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo = texto(f, 'tipo');
  const motivo = texto(f, 'motivo') ?? '';
  if (motivo.length < 5) return { ok: false, mensaje: 'Escriba el motivo del cambio: queda en el historial.', campo: 'motivo', errorCampo: 'Al menos 5 letras.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cambiar_camion', {
    p_asignacion: asignacionId,
    p_datos: {
      tipo,
      conductor_id: texto(f, 'conductor_id'),
      vehiculo_id: tipo === 'camion' ? texto(f, 'vehiculo_id') : null,
      precinto_nuevo: tipo === 'camion' ? texto(f, 'precinto_nuevo') : null,
      motivo,
    },
  });
  if (error) return { ok: false, mensaje: mensajeError(error) };
  revalidatePath(`/misiones/${misionId}`);
  return {
    ok: true,
    mensaje: tipo === 'chofer'
      ? 'Chofer cambiado. Genere el código nuevo en «Acceso del chofer» y envíeselo.'
      : 'Carga pasada al otro camión. Genere el código nuevo en «Acceso del chofer» y envíeselo al chofer.',
  };
}
