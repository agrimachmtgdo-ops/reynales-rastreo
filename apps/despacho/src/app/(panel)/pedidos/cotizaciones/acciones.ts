'use server';
import { createHash } from 'node:crypto';
import { FunctionsFetchError, FunctionsHttpError, FunctionsRelayError } from '@supabase/supabase-js';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { esTipoDocumento } from '@/lib/comercial';
import { leerNumero } from '@/lib/numeros';
import type { ResultadoFormulario as Resultado } from '@/componentes/errorCampo';
import type { Descuento, RequisitosPedido } from '@/lib/cotizaciones';
import { mensajePedidoAlAprobar } from '@/lib/documentosCarga';
import { asegurarProformaPdf } from '@/lib/pdf/proformaServidor';
import { cargarCotizacionImpresa } from '@/lib/cotizacionesImpresion';
import { contenidoProforma, detalleMensajeProforma } from '@/lib/proformaContenido';
import { asegurarContrato, contratoVigente, guardarPdfContrato } from '@/lib/pdf/contratoServidor';
import { empresaPublica } from '@/lib/empresa';
import { mensajeError, NO_HABILITADA } from '@/lib/errores';

/** Flujo comercial V1a · acciones de las cotizaciones (= proformas) y de la configuración comercial. */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
/** Acepta «395», «395,50» o «1.395,50». */
const numero = (v: string | null): number | null => {
  const n = leerNumero(v);
  return n != null && Number.isFinite(n) ? n : null;
};
function amable(m: string): string {
  if (m.includes('Could not find') || m.includes('does not exist')) return 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
  return mensajeError(m.replace(/^(BAJO_PISO|SIN_TC|PUERTO_EMBARQUE|LUGAR_CARGA):\s*/, ''));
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
  /** O2 · Desde cuándo corren los días. F1: guardar_cotizacion lo guarda junto con saldo_vence. */
  saldo_desde?: string | null;
  /** F3 · Plazo del anticipo (antes_despacho, dias_desde en días hábiles, fecha) y medio de cada parte. */
  anticipo_vence?: string | null; anticipo_plazo_dias?: number | null; anticipo_desde?: string | null; anticipo_fecha?: string | null;
  anticipo_medio?: string | null; saldo_medio?: string | null;
  /** F1 · Cuándo se paga el saldo (antes_embarque, dias_desde, contra_documentos, fecha) y la fecha fija. */
  saldo_vence?: string | null;
  saldo_fecha?: string | null;
  /** F2 · Cómo recibe el cliente los documentos (copias_electronicas, originales_banco, originales_courier). */
  documentos_modo?: string | null;
  /** F4 · Carta de crédito: a_la_vista | dias, días, bancos y fecha límite para abrirla (la clave lc_plazo activa la revisión). */
  lc_plazo?: string | null; lc_dias?: number | null; lc_banco_emisor?: string | null; lc_banco_confirmador?: string | null; lc_apertura_hasta?: string | null;
  /** F7 · Responsable y canal del seguimiento (la clave seguimiento_canal activa la revisión). F8 · contacto elegido de la lista. */
  seguimiento_responsable?: string | null; seguimiento_canal?: string | null; contacto_id?: string | null;
  recargo_pct_semana: number | null; recargo_tope_pct: number | null; validez_dias: number | null;
  proximo_seguimiento: string | null; nota_interna: string | null;
}

/** Un producto de la cotización tal como se guarda. */
export interface LineaGuardar {
  producto_id: string; presentacion: string | null; toneladas: number; tolerancia_pct: number | null; precio_base: number; descuentos: Descuento[];
}

/** Guarda el borrador y, si se pide, lo emite (recibe número, o espera a gerencia si queda bajo el piso). */
export async function guardarCotizacion(id: string | null, datos: DatosCotizacion, lineas: LineaGuardar[], emitir: boolean, conversacion?: string | null,
  lugar?: { pedido: string | null; mantener: boolean },
  regla?: { mantener: boolean },
  entrega?: { puerto_embarque_id: string | null; lugar_carga_id?: string | null; embarques_parciales?: boolean; embarques_parciales_detalle?: string | null },
  pago?: { saldo_desde: string | null },
  ruta?: { frontera_salida_id: string | null }):
  Promise<{ ok: true; id: string; estado: string } | { ok: false; mensaje: string; id?: string }> {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('guardar_cotizacion', { p_id: id, p_datos: datos, p_descuentos: [], p_lineas: lineas });
  if (error) return { ok: false, mensaje: amable(error.message) };
  const nuevo = data as string;
  // Corrección 1: nacida de un chat, recuerda la conversación y quién la pidió (queda como contacto del cliente).
  if (conversacion && /^[0-9a-f-]{36}$/i.test(conversacion)) {
    const { error: e1 } = await supabase.rpc('cotizacion_desde_chat', { p_cotizacion: nuevo, p_conversacion: conversacion });
    if (e1) return { ok: false, mensaje: `Se guardó el borrador, pero no quedó ligado a la conversación de WhatsApp: ${amable(e1.message)}`, id: nuevo };
  }
  // Corrección 3: lo que pidió el cliente y la decisión «Mantener» (antes de emitir, cuando aún se puede cambiar).
  if (lugar && (lugar.pedido || lugar.mantener || id)) {
    const { error: e3 } = await supabase.rpc('cotizacion_lugar', { p_id: nuevo, p_lugar_pedido: lugar.pedido, p_mantener: lugar.mantener });
    if (e3 && !e3.message.includes('Could not find')) return { ok: false, mensaje: amable(e3.message), id: nuevo };
  }
  // I1 e I6 · Puerto de embarque (FAS, FOB, CFR y CIF) y lugar de carga: se guardan antes de emitir, que los exige.
  if (entrega) {
    const { error: e4 } = await supabase.rpc('cotizacion_entrega', { p_id: nuevo, p_datos: entrega });
    if (e4) return { ok: false, mensaje: `Se guardó el borrador, pero no el lugar de carga ni el puerto de embarque: ${amable(e4.message)}`, id: nuevo };
  }
  // I4 · Decisión «Mantener» una regla marítima con carga en el interior (o quitarla si ya no vale).
  if (regla && (regla.mantener || id)) {
    const { error: e5 } = await supabase.rpc('cotizacion_regla_mantener', { p_id: nuevo, p_mantener: regla.mantener });
    if (e5 && !e5.message.includes('Could not find')) return { ok: false, mensaje: amable(e5.message), id: nuevo };
  }
  // O2 · Desde cuándo corren los días del saldo (después de guardar: la base mira los términos ya guardados).
  if (pago) {
    const { error: e6 } = await supabase.rpc('cotizacion_saldo_desde', { p_id: nuevo, p_valor: pago.saldo_desde ?? '' });
    if (e6 && !e6.message.includes('Could not find')) return { ok: false, mensaje: `Se guardó el borrador, pero no la fecha de referencia del saldo: ${amable(e6.message)}`, id: nuevo };
  }
  // O4 · Frontera de salida (opcional). Sin la migración, se sigue como antes.
  if (ruta && (ruta.frontera_salida_id || id)) {
    const { error: e7 } = await supabase.rpc('cotizacion_frontera_salida', { p_id: nuevo, p_frontera: ruta.frontera_salida_id });
    if (e7 && !e7.message.includes('Could not find')) return { ok: false, mensaje: `Se guardó el borrador, pero no la frontera de salida: ${amable(e7.message)}`, id: nuevo };
  }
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
    return { ok: true, mensaje: 'La cotización espera la autorización de gerencia (precio bajo el piso, producto sin piso o exportación).' };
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
  const k = await asegurarContrato(id);
  if (k.ok) await guardarPdfContrato(k.contrato);
  // El pedido nace con la aceptación. Si no se puede (por ejemplo, el plazo de entrega ya pasó), la aprobación queda y se genera a mano.
  const { data: req } = await supabase.rpc('cotizacion_requisitos_pedido', { p_id: id });
  const requisitos = req as RequisitosPedido | null;
  const { count } = await supabase.from('cotizacion_lineas').select('id', { count: 'exact', head: true }).eq('cotizacion_id', id);
  const { error: ePedido } = await supabase.rpc('generar_pedido_cotizacion', { p_id: id });
  const pedido = mensajePedidoAlAprobar({
    error: ePedido ? amable(ePedido.message) : null, varios: (count ?? 1) > 1,
    exportacion: requisitos?.exportacion === true, pendientes: requisitos?.pendientes ?? [],
  });
  refrescar(id);
  revalidatePath('/pedidos');
  return { ok: true, mensaje: `Cotización aprobada.${pedido}${k.ok ? await textoContrato(k.firmaAutomatica) : ` (El contrato no se generó: ${k.mensaje})`}` };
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

/** Corrección 2 · anula una cotización aprobada (solo administración y gerencia; sin pedido activo). */
export async function anularCotizacion(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  const detalle = texto(f, 'detalle');
  if (!motivo) return { ok: false, mensaje: 'Elija el motivo.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  if (motivo === 'otro' && !detalle) return { ok: false, mensaje: 'Con «Otro», escriba el detalle.', campo: 'detalle', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('cotizacion_anular', { p_id: id, p_motivo: motivo, p_detalle: detalle });
  if (error) return { ok: false, mensaje: amable(error.message) };
  refrescar(id);
  revalidatePath('/comercial/prospectos');
  revalidatePath('/comercial/tareas');
  return { ok: true, mensaje: 'Cotización anulada.' };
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

/** Interruptor: exigir contrato firmado y anticipo antes de cargar un pedido de exportación (solo el administrador). */
export async function guardarExigirContratoAnticipo(_: Resultado | null, f: FormData): Promise<Resultado> {
  const activo = f.get('activo') === 'si';
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_exigir_contrato_anticipo', { p_activo: activo });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/pedidos/cotizaciones/configuracion');
  revalidatePath('/pedidos/cotizaciones', 'layout');
  return { ok: true, mensaje: activo ? 'Encendido: un camión de exportación no se carga sin contrato firmado y anticipo.' : 'Apagado: los camiones cargan sin revisar contrato ni anticipo.' };
}

/** E6 · Monto y fecha de pago de un comprobante de anticipo (se comparan con el % de anticipo del total). */
export async function registrarAnticipo(cotizacion: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const documento = texto(f, 'documento');
  if (!documento) return { ok: false, mensaje: 'Elija el comprobante.', campo: 'documento' };
  const monto = leerNumero(texto(f, 'monto'));
  if (monto == null || monto <= 0) return { ok: false, mensaje: 'Anote el monto del anticipo.', campo: 'monto', errorCampo: 'Dato obligatorio.' };
  const fecha = texto(f, 'fecha');
  if (!fecha || !/^\d{4}-\d{2}-\d{2}$/.test(fecha)) return { ok: false, mensaje: 'Anote la fecha de pago.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anticipo_registrar', { p_documento: documento, p_monto: monto, p_fecha: fecha });
  if (error) {
    return { ok: false, mensaje: error.message.includes('Could not find') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(error) };
  }
  refrescar(cotizacion);
  return { ok: true, mensaje: 'Anticipo registrado.' };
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
  const pais = texto(f, 'pais') ?? 'BO';
  if (!fecha) return { ok: false, mensaje: 'Elija la fecha.', campo: 'fecha', errorCampo: 'Dato obligatorio.' };
  if (!nombre) return { ok: false, mensaje: 'Escriba el nombre del feriado.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_feriado', { p_fecha: fecha, p_nombre: nombre, p_quitar: false, p_pais: pais });
  if (error) return { ok: false, mensaje: amable(error.message) };
  revalidatePath('/pedidos/cotizaciones/configuracion');
  return { ok: true, mensaje: 'Feriado guardado.' };
}

export async function quitarFeriado(fecha: string, pais: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_feriado', { p_fecha: fecha, p_nombre: '', p_quitar: true, p_pais: pais });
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
      return { ok: false, mensaje: 'Esta función todavía no está habilitada. Avise al administrador del sistema.' };
    }
    return { ok: false, mensaje: mensajeError(error) };
  }
  revalidatePath('/pedidos/cotizaciones/fichas');
  revalidatePath('/pedidos/cotizaciones/configuracion');
  return { ok: true, mensaje: `Ficha guardada como versión ${data}. Las proformas nuevas la llevan desde hoy.` };
}

/** Mensaje legible de un error de la función «whatsapp-enviar». */
async function errorFuncion(error: unknown): Promise<string> {
  let mensaje = 'No se pudo enviar.';
  if (error instanceof FunctionsHttpError) {
    const r = error.context as Response;
    mensaje = r.status === 404 ? NO_HABILITADA : `El servicio de envío no respondió bien (código ${r.status}). Intente de nuevo.`;
    try {
      const cuerpo = await r.json();
      if (typeof cuerpo?.error === 'string') mensaje = cuerpo.error;
    } catch { /* sin cuerpo JSON */ }
  } else if (error instanceof FunctionsRelayError || error instanceof FunctionsFetchError) {
    mensaje = 'No se pudo conectar con la función de envío. Intente de nuevo en unos minutos.';
  }
  return mensaje;
}

/** W4b · envía el PDF fijo de la proforma por WhatsApp a un contacto del cliente, con «Acepto» y «Tengo una consulta». */
export async function enviarProformaWhatsApp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const contacto = texto(f, 'contacto');
  if (!contacto) return { ok: false, mensaje: 'Elija a quién enviarla.', campo: 'contacto', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const pdf = await asegurarProformaPdf(id);
  if (!pdf.ok) return { ok: false, mensaje: pdf.mensaje };
  // D3 + E9 · El mensaje lleva productos y toneladas, Incoterm y lugar, puerto de embarque y plazo, como la proforma.
  const impresa = await cargarCotizacionImpresa(id);
  const entrega = impresa ? detalleMensajeProforma(contenidoProforma(impresa)).join('\n') : '';
  const { data, error } = await supabase.functions.invoke<{ ok?: boolean; modo?: string; aviso?: string; error?: string }>('whatsapp-enviar', {
    body: { accion: 'proforma', cotizacion: id, contacto, entrega },
  });
  if (error) {
    let mensaje = 'No se pudo enviar.';
    if (error instanceof FunctionsHttpError) {
      const r = error.context as Response;
      mensaje = r.status === 404 ? NO_HABILITADA : `El servicio de envío no respondió bien (código ${r.status}). Intente de nuevo.`;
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

// ---------------------------------------------------------------------------
// W5a · Contrato: generar, firmar por Reynales (PIN), anular; firmantes y reglas
// ---------------------------------------------------------------------------
const textoContrato = async (auto: boolean) => {
  const empresa = (await empresaPublica()).nombre_corto;
  return auto ? ` El contrato quedó generado y firmado por ${empresa} (precio de lista o mayor).` : ` El contrato quedó generado: falta la firma de ${empresa} con PIN.`;
};
const errorContrato = (m: string) => (m.includes('Could not find') || m.includes('does not exist') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(m));

export async function generarContrato(id: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const r = await asegurarContrato(id);
  if (!r.ok) return { ok: false, mensaje: r.mensaje };
  await guardarPdfContrato(r.contrato);
  refrescar(id);
  return { ok: true, mensaje: r.nuevo ? `Listo.${await textoContrato(r.firmaAutomatica)}` : 'El contrato ya estaba generado.' };
}

export async function firmarContrato(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const pin = texto(f, 'pin') ?? '';
  if (!/^\d{6}$/.test(pin)) return { ok: false, mensaje: 'Escriba su PIN de 6 números.', campo: 'pin', errorCampo: '6 números.' };
  const k = await contratoVigente(id);
  if (!k) return { ok: false, mensaje: 'Todavía no hay contrato para firmar.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('firmar_contrato_reynales', { p_contrato: k.id, p_pin: pin });
  if (error) return { ok: false, mensaje: errorContrato(error.message) };
  const r = data as { estado: string; quedan?: number; hasta?: string; espera?: string };
  if (r.estado === 'pin_incorrecto') {
    return { ok: false, mensaje: `PIN incorrecto. ${r.quedan === 1 ? 'Le queda 1 intento' : `Le quedan ${r.quedan} intentos`} antes del bloqueo de ${r.espera ?? '15 minutos'}.`, campo: 'pin' };
  }
  if (r.estado === 'bloqueado') {
    const hora = r.hasta ? new Date(r.hasta).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false }) : '';
    return { ok: false, mensaje: `Firma bloqueada por intentos fallidos${hora ? ` hasta las ${hora}` : ''}.` };
  }
  if (r.estado === 'sin_firma') return { ok: false, mensaje: 'Primero cargue la imagen de su firma en Cotizaciones → Firmantes.' };
  if (r.estado === 'sin_pin') return { ok: false, mensaje: 'Primero defina su PIN en Cotizaciones → Firmantes.' };
  if (r.estado === 'cambiar_pin') return { ok: false, mensaje: 'Su PIN es de 4 números: cámbielo por uno de 6 en Cotizaciones → Firmantes (use el de 4 como PIN actual).' };
  const firmado = await contratoVigente(id);
  if (firmado) await guardarPdfContrato(firmado);
  refrescar(id);
  return { ok: true, mensaje: `Contrato firmado por ${(await empresaPublica()).nombre_corto}.` };
}

export async function anularContrato(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const motivo = texto(f, 'motivo');
  if (!motivo || motivo.length < 5) return { ok: false, mensaje: 'Anote el motivo.', campo: 'motivo', errorCampo: 'Dato obligatorio.' };
  const k = await contratoVigente(id);
  if (!k) return { ok: false, mensaje: 'No hay contrato vigente.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('anular_contrato', { p_contrato: k.id, p_motivo: motivo });
  if (error) return { ok: false, mensaje: errorContrato(error.message) };
  refrescar(id);
  return { ok: true, mensaje: 'Contrato anulado. Puede generar uno nuevo con los datos actuales.' };
}

const refrescarFirmantes = () => revalidatePath('/pedidos/cotizaciones/firmantes');

export async function guardarFirmante(rol: 'titular' | 'suplente', _: Resultado | null, f: FormData): Promise<Resultado> {
  const usuario = texto(f, 'usuario');
  const nombre = texto(f, 'nombre');
  const cargo = texto(f, 'cargo');
  if (!usuario) return { ok: false, mensaje: 'Elija el usuario del panel.', campo: 'usuario', errorCampo: 'Dato obligatorio.' };
  if (!nombre || nombre.length < 3) return { ok: false, mensaje: 'Anote el nombre completo.', campo: 'nombre', errorCampo: 'Dato obligatorio.' };
  if (!cargo || cargo.length < 3) return { ok: false, mensaje: 'Anote el cargo.', campo: 'cargo', errorCampo: 'Dato obligatorio.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('guardar_firmante', { p_rol: rol, p_usuario: usuario, p_nombre: nombre, p_cargo: cargo, p_activo: f.get('activo') !== 'no' });
  if (error) return { ok: false, mensaje: errorContrato(error.message) };
  refrescarFirmantes();
  return { ok: true, mensaje: rol === 'titular' ? 'Titular guardado.' : 'Suplente guardado.' };
}

/** Imagen de la firma (PNG en base64, dibujada en pantalla o subida). */
export async function guardarImagenFirma(firmante: string, pngBase64: string): Promise<{ ok: boolean; mensaje: string }> {
  const limpio = pngBase64.replace(/^data:image\/png;base64,/, '');
  if (limpio.length > 420000) return { ok: false, mensaje: 'La imagen pesa más de 300 KB.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_firma_firmante', { p_firmante: firmante, p_png_base64: limpio });
  if (error) return { ok: false, mensaje: errorContrato(error.message) };
  refrescarFirmantes();
  return { ok: true, mensaje: 'Firma guardada. Solo se usa dentro de los contratos.' };
}

export async function guardarPinFirmante(_: Resultado | null, f: FormData): Promise<Resultado> {
  const actual = texto(f, 'actual');
  const nuevo = texto(f, 'nuevo') ?? '';
  const repetir = texto(f, 'repetir') ?? '';
  if (!/^\d{6}$/.test(nuevo)) return { ok: false, mensaje: 'El PIN tiene 6 números.', campo: 'nuevo', errorCampo: '6 números.' };
  if (nuevo !== repetir) return { ok: false, mensaje: 'Los dos PIN no coinciden.', campo: 'repetir', errorCampo: 'No coincide.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('fijar_pin_firmante', { p_pin_actual: actual, p_pin_nuevo: nuevo });
  if (error) return { ok: false, mensaje: errorContrato(error.message) };
  if (data === false) return { ok: false, mensaje: 'El PIN actual no es correcto. Tras 3 errores se bloquea 15 minutos; si se repite, 1 hora y después 24 horas.', campo: 'actual' };
  refrescarFirmantes();
  return { ok: true, mensaje: 'PIN guardado. Nadie más lo conoce: si lo olvida, el administrador lo borra y usted pone uno nuevo.' };
}

export async function quitarPinFirmante(firmante: string, _: Resultado | null, __: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('quitar_pin_firmante', { p_firmante: firmante });
  if (error) return { ok: false, mensaje: errorContrato(error.message) };
  refrescarFirmantes();
  return { ok: true, mensaje: 'PIN borrado. El firmante debe definir uno nuevo.' };
}

export async function guardarReglasContrato(_: Resultado | null, f: FormData): Promise<Resultado> {
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('fijar_reglas_contrato', {
    p_firma_automatica: f.get('firma_automatica') === 'si', p_recordatorio_horas: null, p_original_papel: f.get('original_papel') === 'si',
  });
  if (error) return { ok: false, mensaje: errorContrato(error.message) };
  refrescarFirmantes();
  return { ok: true, mensaje: 'Reglas de firma guardadas.' };
}

// ---------------------------------------------------------------------------
// W5b · Firma del cliente: enlace por WhatsApp, foto en papel, copia guardada
// ---------------------------------------------------------------------------
const errorW5b = (m: string) => (m.includes('Could not find') || m.includes('does not exist') ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : mensajeError(m));

/** Guarda la copia en PDF del contrato si su estado cambió (la llama la ficha al mostrarse, fuera del dibujo de la página). */
export async function guardarCopiaContrato(id: string): Promise<void> {
  const k = await contratoVigente(id);
  if (k && !(k.pdf_ruta && k.pdf_estado === k.estado)) await guardarPdfContrato(k);
}

/** Envía al contacto del cliente el enlace de firma de un solo uso (con el PDF del contrato). */
export async function enviarContratoWhatsApp(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const contacto = texto(f, 'contacto');
  if (!contacto) return { ok: false, mensaje: 'Elija a quién enviarlo.', campo: 'contacto', errorCampo: 'Dato obligatorio.' };
  const k = await contratoVigente(id);
  if (!k) return { ok: false, mensaje: 'Todavía no hay contrato.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.functions.invoke<{ ok?: boolean; modo?: string; aviso?: string; error?: string }>('whatsapp-enviar', {
    body: { accion: 'contrato', contrato: k.id, contacto },
  });
  if (error) return { ok: false, mensaje: errorW5b(await errorFuncion(error)) };
  if (!data?.ok) return { ok: false, mensaje: data?.error ?? 'No se pudo enviar.' };
  refrescar(id);
  revalidatePath('/comercial/whatsapp');
  return {
    ok: true,
    mensaje: data.aviso ?? (data.modo === 'plantilla'
      ? 'Enviado con la plantilla aprobada por Meta. El cliente recibe el enlace para firmar.'
      : 'Enviado con el PDF y el botón «Revisar y firmar».'),
  };
}

/** Respaldo: el cliente firmó en papel y mandó la foto por WhatsApp. */
export async function confirmarFotoContrato(id: string, _: Resultado | null, f: FormData): Promise<Resultado> {
  const mensaje = texto(f, 'mensaje');
  if (!mensaje || !/^[0-9a-f-]{36}$/i.test(mensaje)) return { ok: false, mensaje: 'Elija la foto del contrato firmado.' };
  const qrLeido = f.get('qr') === '1';
  const k = await contratoVigente(id);
  if (!k) return { ok: false, mensaje: 'Todavía no hay contrato.' };
  const supabase = await crearClienteServidor();
  const { error } = await supabase.rpc('confirmar_foto_contrato', { p_contrato: k.id, p_mensaje: mensaje, p_qr_leido: qrLeido });
  if (error) return { ok: false, mensaje: errorW5b(error.message) };
  const firmado = await contratoVigente(id);
  if (firmado) await guardarPdfContrato(firmado);
  refrescar(id);
  return { ok: true, mensaje: 'Firma en papel confirmada. La copia final se envía sola al cliente por WhatsApp.' };
}
