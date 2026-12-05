'use server';
import { createHash } from 'node:crypto';
import { FunctionsFetchError, FunctionsHttpError, FunctionsRelayError } from '@supabase/supabase-js';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { esTipoDocumento } from '@/lib/comercial';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import type { Descuento } from '@/lib/cotizaciones';
import { asegurarProformaPdf } from '@/lib/pdf/proformaServidor';

/** Flujo comercial V1a · acciones de las cotizaciones (= proformas) y de la configuración comercial. */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
/** Acepta «395», «395,50» o «1.395,50». */
const numero = (v: string | null): number | null => {
  if (!v) return null;
  const n = Number(v.includes(',') ? v.replace(/\./g, '').replace(',', '.') : v);
  return Number.isFinite(n) ? n : null;
};
function amable(m: string): string {
  if (m.includes('Could not find') || m.includes('does not exist')) return 'Falta aplicar en Supabase la migración de cotizaciones.';
  return m.replace(/^BAJO_PISO:\s*/, '');
}
/** W4a · copia fija del PDF al quedar emitida; si falla, la ficha ofrece «Generar PDF» y la emisión sigue valiendo. */
async function pdfAlEmitir(id: string): Promise<string> {
  const r = await asegurarProformaPdf(id);
  return r.ok ? ' El PDF de la proforma quedó guardado.' : ` (El PDF no se guardó: ${r.mensaje})`;
}
const refrescar = (id?: string) => {
  revalidatePath('/pedidos/cotizaciones');
  if (id) revalidatePath(`/pedidos/cotizaciones/${id}`);
};

export interface DatosCotizacion {
  cliente_id: string; contacto: string | null; incoterm: string; lugar_id: string;
  despacho_desde: string | null; despacho_hasta: string; moneda: 'USD' | 'BOB';
  terminos_pago: string; anticipo_pct: number | null; saldo_dias: number | null; medio_pago: string; seguro: string;
  recargo_pct_semana: number | null; recargo_tope_pct: number | null; validez_dias: number | null;
  proximo_seguimiento: string | null; nota_interna: string | null;
}

/** Un producto de la cotización tal como se guarda. */
export interface LineaGuardar {
  producto_id: string; presentacion: string | null; toneladas: number; tolerancia_pct: number | null; precio_base: number; descuentos: Descuento[];
}

/** Guarda el borrador y, si se pide, lo emite (recibe número, o espera a gerencia si queda bajo el piso). */
export async function guardarCotizacion(id: string | null, datos: DatosCotizacion, lineas: LineaGuardar[], emitir: boolean):
  Promise<{ ok: true; id: string; estado: string } | { ok: false; mensaje: string; id?: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_cotizacion', { p_id: id, p_datos: datos, p_descuentos: [], p_lineas: lineas });
  if (error) return { ok: false, mensaje: amable(error.message) };
  const nuevo = data as string;
  let estado = 'borrador';
  if (emitir) {
    const { data: e, error: e2 } = await supabase.rpc('emitir_cotizacion', { p_id: nuevo });
    if (e2) {
      refrescar(nuevo);
      const bajoPiso = e2.message.startsWith('BAJO_PISO:');
      return { ok: false, mensaje: `Se guardó el borrador, pero no se emitió: ${amable(e2.message)}${bajoPiso ? ' Emítalo desde la ficha de la cotización, con el motivo.' : ''}`, id: nuevo };
    }
    estado = e as string;
    if (estado === 'enviada') await pdfAlEmitir(nuevo);
  }
  refrescar(nuevo);
  return { ok: true, id: nuevo, estado };
}

export async function emitirCotizacion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('emitir_cotizacion', { p_id: id, p_motivo: motivo });
  if (error) {
    return error.message.startsWith('BAJO_PISO:')
      ? { ok: false, mensaje: amable(error.message), campo: 'motivo', errorCampo: 'Anote el motivo (al menos 5 letras).' }
      : { ok: false, mensaje: amable(error.message) };
  }
  if (data === 'pendiente_aprobacion') {
    refrescar(id);
    return { ok: true, mensaje: 'El precio queda bajo el piso: la cotización espera la autorización de gerencia.' };
  }
  const pdf = await pdfAlEmitir(id);
  refrescar(id);
  return { ok: true, mensaje: `Cotización emitida. Ya tiene número y fecha de vencimiento.${pdf}` };
}

export async function autorizarCotizacion(id: string, autorizar: boolean, _: Resultado | null, f: FormData): Promise<Resultado> {
  const nota = texto(f, 'nota');
  if (!autorizar && (!nota || nota.length < 3)) return { ok: false, mensaje: 'Escriba por qué la devuelve.', campo: 'nota', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('autorizar_cotizacion', { p_id: id, p_autorizar: autorizar, p_nota: nota });
  if (error) return { ok: false, mensaje: amable(error.message) };
  // Gerencia no sube documentos del cliente: si no puede guardar el PDF, lo genera el comercial al abrir «Descargar PDF».
  if (autorizar) await asegurarProformaPdf(id);
  refrescar(id);
  return { ok: true, mensaje: autorizar ? 'Autorizada y emitida.' : 'Devuelta al comercial como borrador.' };
}

export async function nuevaVersionCotizacion(id: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('nueva_version_cotizacion', { p_id: id });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  redirect(`/pedidos/cotizaciones/${data as string}/editar`);
}

export async function aprobarCotizacion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const tipo = texto(f, 'tipo');
  const nota = texto(f, 'nota');
  const fecha = texto(f, 'fecha');
  const hora = texto(f, 'hora') ?? '12:00';
  if (tipo !== 'documento' && tipo !== 'telefono') return { ok: false, mensaje: 'Indique cómo aprobó el cliente.', campo: 'tipo' };
  if (!fecha || !/^\d{4}-\d{2}-\d{2}$/.test(fecha)) return { ok: false, mensaje: 'Anote la fecha en que aprobó el cliente.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!/^\d{2}:\d{2}$/.test(hora)) return { ok: false, mensaje: 'La hora no es válida.', campo: 'hora' };
  if (tipo === 'telefono' && (!nota || nota.length < 5)) {
    return { ok: false, mensaje: 'Anote quién aprobó y por qué medio.', campo: 'nota', errorCampo: 'Ej. «Juana Quispe por teléfono».' };
  }
  const supabase = await crearClienteServidor();
  // Hora de La Paz (UTC−4, sin horario de verano).
  const { error } = await supabase.rpc('aprobar_cotizacion', { p_id: id, p_tipo: tipo, p_nota: nota, p_fecha: `${fecha}T${hora}:00-04:00` });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  return { ok: true, mensaje: 'Cotización aprobada. Ya puede generar el pedido.' };
}

export async function perderCotizacion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  const detalle = texto(f, 'detalle');
  if (!motivo) return { ok: false, mensaje: 'Elija el motivo.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('perder_cotizacion', { p_id: id, p_motivo: motivo, p_detalle: detalle });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  return { ok: true, mensaje: 'Cotización marcada como perdida.' };
}

export async function generarPedidoCotizacion(id: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('generar_pedido_cotizacion', { p_id: id });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  revalidatePath('/pedidos');
  // Con varios productos se generan varios pedidos: se vuelve a la cotización, que los lista.
  const { count } = await supabase.from('cotizacion_lineas').select('id', { count: 'exact', head: true }).eq('cotizacion_id', id);
  redirect((count ?? 1) > 1 ? `/pedidos/cotizaciones/${id}` : `/pedidos/${data as string}`);
}

/** Interruptor: exigir contrato firmado y comprobante de anticipo para generar el pedido (solo el administrador). */
export async function guardarExigirContratoAnticipo(_: Resultado | null, f: FormData): Promise<Resultado> {
  const activo = f.get('activo') === 'si';
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_exigir_contrato_anticipo', { p_activo: activo });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/pedidos/cotizaciones/configuracion');
  revalidatePath('/pedidos/cotizaciones', 'layout');
  return { ok: true, mensaje: activo ? 'Encendido: sin contrato firmado y anticipo no se genera el pedido.' : 'Apagado: solo se avisa.' };
}

/** Registra un documento ya subido a «comercial» (cotizaciones/<id>/…) con su huella calculada en el servidor. */
export async function registrarDocumentoCotizacion(cotizacion: string, d: { tipo: string; descripcion: string | null; ruta: string; mime: string }):
  Promise<{ ok: boolean; mensaje: string }> {
  if (!esTipoDocumento(d.tipo)) return { ok: false, mensaje: 'Elija qué documento es.' };
  if (!d.ruta.startsWith(`cotizaciones/${cotizacion}/`)) return { ok: false, mensaje: 'La ruta del archivo no corresponde a esta cotización.' };
  const supabase = await crearClienteServidor();
  const { data: archivo, error: e1 } = await supabase.storage.from('comercial').download(d.ruta);
  if (e1 || !archivo) return { ok: false, mensaje: 'No se pudo leer el archivo subido. Vuelva a intentarlo.' };
  const bytes = Buffer.from(await archivo.arrayBuffer());
  const { error } = await supabase.rpc('registrar_documento_cotizacion', {
    p_cotizacion: cotizacion, p_tipo: d.tipo, p_descripcion: d.descripcion, p_ruta: d.ruta,
    p_sha256: createHash('sha256').update(bytes).digest('hex'), p_bytes: bytes.length, p_mime: d.mime,
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(cotizacion);
  return { ok: true, mensaje: 'Documento guardado con su huella.' };
}

// ---------------------------------------------------------------------------
// Configuración comercial (solo el administrador; precios también gerencia)
// ---------------------------------------------------------------------------
const CAMPOS_EXPORTADOR = [
  'razon_social', 'titular', 'nit', 'matricula', 'direccion', 'ciudad', 'pais', 'telefono', 'correo', 'banco', 'banco_direccion', 'tipo_cuenta', 'cuenta', 'swift',
  'banco_intermediario', 'swift_intermediario', 'aba_intermediario', 'documentos_entrega', 'firmante', 'cargo', 'lugar_emision', 'calidad_nombre', 'calidad_cargo',
] as const;

export async function guardarExportador(_: Resultado | null, f: FormData): Promise<Resultado> {
  const exportador = Object.fromEntries(CAMPOS_EXPORTADOR.map((k) => [k, texto(f, k) ?? '']));
  if ((exportador.razon_social ?? '').length < 3) return { ok: false, mensaje: 'Anote la razón social.', campo: 'razon_social', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_config_comercial', { p_datos: { exportador } });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/pedidos/cotizaciones/configuracion');
  return { ok: true, mensaje: 'Datos del exportador guardados. Salen en las proformas que se emitan desde ahora.' };
}

export async function guardarParametrosComerciales(_: Resultado | null, f: FormData): Promise<Resultado> {
  const datos: Record<string, unknown> = {
    validez_dias_habiles: numero(texto(f, 'validez')),
    recargo_recojo: { pct_semana: numero(texto(f, 'recargo_semana')), tope_pct: numero(texto(f, 'recargo_tope')) },
  };
  const ultimo = numero(texto(f, 'ultimo_numero'));
  const anio = numero(texto(f, 'anio_numero'));
  if (ultimo != null && anio != null && f.get('cambiar_numero') === 'si') datos.numero_inicial = { anio, ultimo };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_config_comercial', { p_datos: datos });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/pedidos/cotizaciones/configuracion');
  return { ok: true, mensaje: 'Parámetros guardados.' };
}

export async function guardarFeriado(_: Resultado | null, f: FormData): Promise<Resultado> {
  const fecha = texto(f, 'fecha');
  const nombre = texto(f, 'nombre');
  if (!fecha) return { ok: false, mensaje: 'Elija la fecha.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre del feriado.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_feriado', { p_fecha: fecha, p_nombre: nombre, p_quitar: false });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/pedidos/cotizaciones/configuracion');
  return { ok: true, mensaje: 'Feriado guardado.' };
}

export async function quitarFeriado(fecha: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_feriado', { p_fecha: fecha, p_nombre: '', p_quitar: true });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/pedidos/cotizaciones/configuracion');
  return { ok: true, mensaje: 'Feriado quitado.' };
}

/** Carga un precio de producto, Incoterm y lugar con vigencia. Si el anterior seguía abierto, la base lo cierra el día antes. */
export async function guardarPrecioReferencia(_: Resultado | null, f: FormData): Promise<Resultado> {
  const producto = texto(f, 'producto');
  const incoterm = texto(f, 'incoterm');
  const lugar = texto(f, 'lugar');
  const lista = numero(texto(f, 'lista'));
  const piso = numero(texto(f, 'piso'));
  const desde = texto(f, 'desde');
  const hasta = texto(f, 'hasta');
  if (!producto) return { ok: false, mensaje: 'Elija el producto.', campo: 'producto', errorCampo: 'Dato obligatorio.' };
  if (!incoterm) return { ok: false, mensaje: 'Elija el Incoterm.', campo: 'incoterm', errorCampo: 'Dato obligatorio.' };
  if (!lugar) return { ok: false, mensaje: 'Elija el lugar de entrega.', campo: 'lugar', errorCampo: 'Dato obligatorio.' };
  if (lista == null && piso == null) return { ok: false, mensaje: 'Anote el precio de lista o el piso.', campo: 'lista', errorCampo: 'Anote al menos uno.' };
  if (!desde) return { ok: false, mensaje: 'Anote desde qué fecha rige.', campo: 'desde', errorCampo: 'Dato obligatorio.' };
  if (hasta && hasta < desde) return { ok: false, mensaje: 'La fecha «hasta» no puede ser anterior a «desde».', campo: 'hasta' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_precio_referencia', {
    p_producto: producto, p_incoterm: incoterm, p_lugar: lugar, p_lista: lista, p_piso: piso, p_desde: desde, p_hasta: hasta, p_nota: texto(f, 'nota'),
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/precios');
  return { ok: true, mensaje: 'Precio guardado. Las cotizaciones lo toman desde la fecha indicada.' };
}

/** Pone, cambia o quita (vacío) la fecha «hasta» de un precio. */
export async function cerrarPrecioReferencia(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cerrar_precio_referencia', { p_id: id, p_hasta: texto(f, 'hasta') });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/precios');
  return { ok: true, mensaje: 'Vigencia actualizada.' };
}

/** Quita un precio que todavía no empezó a regir. */
export async function quitarPrecioReferencia(id: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('quitar_precio_referencia', { p_id: id });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/precios');
  return { ok: true, mensaje: 'Precio quitado.' };
}

/** Ficha técnica ya subida a «comercial» (productos/<id>/…): huella calculada aquí. */
export async function registrarFichaTecnica(producto: string, d: { tipo: string; descripcion: string | null; ruta: string; mime: string }):
  Promise<{ ok: boolean; mensaje: string }> {
  if (!d.ruta.startsWith(`productos/${producto}/`)) return { ok: false, mensaje: 'La ruta del archivo no corresponde a este producto.' };
  const supabase = await crearClienteServidor();
  const { data: archivo, error: e1 } = await supabase.storage.from('comercial').download(d.ruta);
  if (e1 || !archivo) return { ok: false, mensaje: 'No se pudo leer el archivo subido. Vuelva a intentarlo.' };
  const bytes = Buffer.from(await archivo.arrayBuffer());
  const { error } = await supabase.rpc('registrar_ficha_tecnica', {
    p_producto: producto, p_version: d.descripcion ?? 'Vigente', p_ruta: d.ruta,
    p_sha256: createHash('sha256').update(bytes).digest('hex'), p_bytes: bytes.length,
  });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/pedidos/cotizaciones/configuracion');
  return { ok: true, mensaje: 'Ficha técnica guardada. Se adjunta a las proformas de este producto.' };
}

/** V1b · guarda la ficha técnica propia de un producto como versión nueva (administrador o gerencia). */
export async function guardarFichaEspecificacion(producto: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  let datos: unknown;
  try {
    datos = JSON.parse(String(f.get('datos') ?? ''));
  } catch {
    return { ok: false, mensaje: 'No se pudieron leer los datos de la ficha. Recargue la página e intente de nuevo.' };
  }
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_ficha_especificacion', { p_producto: producto, p_datos: datos });
  if (error) {
    if (error.message.includes('Could not find') || error.message.includes('does not exist')) {
      return { ok: false, mensaje: 'Falta aplicar en Supabase la migración de fichas técnicas (V1b).' };
    }
    return { ok: false, mensaje: error.message };
  }
  revalidatePath('/pedidos/cotizaciones/fichas');
  revalidatePath('/pedidos/cotizaciones/configuracion');
  return { ok: true, mensaje: `Ficha guardada como versión ${data}. Las proformas nuevas la llevan desde hoy.` };
}

/** W4b · envía el PDF fijo de la proforma por WhatsApp a un contacto del cliente, con «Acepto» y «Tengo una consulta». */
export async function enviarProformaWhatsApp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const contacto = texto(f, 'contacto');
  if (!contacto) return { ok: false, mensaje: 'Elija a quién enviarla.', campo: 'contacto', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const pdf = await asegurarProformaPdf(id);
  if (!pdf.ok) return { ok: false, mensaje: pdf.mensaje };
  const { data, error } = await supabase.functions.invoke<{ ok?: boolean; modo?: string; aviso?: string; error?: string }>('whatsapp-enviar', {
    body: { accion: 'proforma', cotizacion: id, contacto },
  });
  if (error) {
    let mensaje = 'No se pudo enviar.';
    if (error instanceof FunctionsHttpError) {
      const r = error.context as Response;
      mensaje = r.status === 404 ? 'La función «whatsapp-enviar» todavía no está actualizada en Supabase.' : `La función de envío respondió con un error (${r.status}).`;
      try {
        const cuerpo = await r.json();
        if (typeof cuerpo?.error === 'string') mensaje = cuerpo.error;
      } catch { /* sin cuerpo JSON */ }
    } else if (error instanceof FunctionsRelayError || error instanceof FunctionsFetchError) {
      mensaje = 'No se pudo conectar con la función de envío. Intente de nuevo en unos minutos.';
    }
    return { ok: false, mensaje };
  }
  if (!data?.ok) return { ok: false, mensaje: data?.error ?? 'No se pudo enviar.' };
  refrescar(id);
  revalidatePath('/comercial/whatsapp');
  return {
    ok: true,
    mensaje: data.aviso ?? (data.modo === 'plantilla' ? 'Enviada con la plantilla aprobada por Meta.' : 'Enviada con el PDF y los botones.'),
  };
}
