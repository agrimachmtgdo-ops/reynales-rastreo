'use server';
import { revalidatePath } from 'next/cache';
import { redirect } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { volverSeguro } from '@/lib/carteras';
import { leerMonto } from '@/lib/erp';
import { leerMonto as leerMontoBolivia } from '@/lib/tesoreria';
import { esFuncionFaltante, mensajeError } from '@/lib/errores';
import type { FilaLeida, ResultadoCarga } from '@/lib/apertura';
import { partesReparto } from '@/lib/recorridoCompras';
import { leerCuotas } from '@/lib/prevision';
import { leerPendiente } from '@/lib/estibaLocal';

/**
 * ERP · Fase 1 · acciones. Las reglas (quién registra, aprueba y paga; el libro de deudas) viven en la base:
 * 20280303000100_erp_fase1_compras_deudas.sql. Aquí solo se arman los datos y se vuelve a la pantalla con el resultado.
 */

const texto = (f: FormData, k: string) => {
  const v = f.get(k);
  return typeof v === 'string' && v.trim() !== '' ? v.trim() : null;
};
const uuid = (v: string | null) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);

function mensaje(error: { code?: string; message: string }, fase: 1 | 2 | 3 | 4 | 5 | 6 = 1) {
  if (error.code === 'PGRST202' || error.code === '42883' || error.code === '42P01') {
    if (fase === 6) return 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
    if (fase === 5) return 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
    if (fase === 4) return 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
    if (fase === 3) return 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
    return fase === 2
      ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.'
      : 'Esta función todavía no está habilitada. Avise al administrador del sistema.';
  }
  return mensajeError(error);
}

function destino(f: FormData) {
  const v = texto(f, 'volver');
  if (!v || !v.startsWith('/erp') || v.startsWith('//')) return '/erp';
  // Se conserva solo «?id=», «?caja=» o «?cuenta=» con un uuid, para volver al detalle que se estaba viendo.
  if (/^\/erp\/[a-z-]+\?(id|caja|cuenta)=[0-9a-f-]{36}$/i.test(v)) return v;
  if (/^\/erp\/cierre\?mes=\d{4}-\d{2}-01$/.test(v)) return v;
  if (/^\/erp\/conciliacion\?vista=(por_firmar|firmadas|devueltas)$/.test(v)) return v;
  if (/^\/erp\/compras\/[0-9a-f-]{36}$/i.test(v)) return v;
  // F4: el lote de soya o la obligación que se estaba viendo; decisión 7: la ficha del cobro.
  if (/^\/erp\/(soya\?lote=|documento\?tipo=(compra|soya|flete|estiba|cobro)&id=|compras\/documentos\?doc=)[0-9a-f-]{36}$/i.test(v)) return v;
  // F2: el consolidado y la ficha conservan el corte, el control y la pestaña que se estaban viendo.
  if (/^\/erp\/(consolidado|terceros\/[0-9a-f-]{36})\?[a-z]+=[\w-]*(&[a-z]+=[\w-]*)*$/i.test(v)) return v;
  // F7: la previsión, el préstamo y el cuadre conservan lo que se estaba viendo.
  if (/^\/erp\/(prevision|prestamos|cuadre)\?[a-z]+=[\w-]*(&[a-z]+=[\w-]*)*$/i.test(v)) return v;
  // F1: las carteras y Tesorería conservan el cliente y los filtros que se estaban viendo.
  return volverSeguro(v, v.split('?')[0] ?? '/erp');
}

/**
 * Ruta del formulario que se envió (la pone Borrador.tsx): con un error se vuelve a él y no a la lista, y el
 * formulario recupera lo escrito. Solo rutas del ERP con parámetros simples.
 */
function destinoError(f: FormData) {
  const v = texto(f, 'volver_error');
  return v && /^\/erp(\/[\w-]+)*(\?[\w-]+=[\w.%+-]*(&[\w-]+=[\w.%+-]*)*)?$/.test(v) ? v : null;
}

function volver(f: FormData, r: { ok: boolean; texto: string }, ruta?: string): never {
  const d = (!r.ok && destinoError(f)) || ruta || destino(f);
  revalidatePath('/erp', 'layout');
  redirect(`${d}${d.includes('?') ? '&' : '?'}${r.ok ? 'ok' : 'error'}=${encodeURIComponent(r.texto)}`);
}

/** Funciones de la fase 2: si faltan, el mensaje nombra su migración. */
const FASE2 = /^erp_(venta|factura|cobro|nc|credito|despacho|control)_/;
/** Funciones de la fase 3 (pagos, caja y bancos). */
const FASE3 = /^erp_(cuenta_propia|saldo_inicial|traspaso|cambio|mov_banco|propuesta|pago_urgente|pago_hacer|cc_|arqueo|conciliacion_(abrir|guardar|pendiente)|dia_pagos)/;
/** Recepción parcial de compras y firma de conciliaciones (20280329000100). */
const FASE6 = /^erp_(compra_recibir|compra_cerrar_saldo|conciliacion_(cerrar|devolver|firmar))/;
/** Funciones de la fase 4 (posición diaria y cierre mensual). */
const FASE4 = /^erp_(cierre|ajuste_cierre)/;
/** Saldo inicial por cobrar (deudas de clientes anteriores al ERP). */
const FASE5 = /^erp_cxc_inicial/;

async function llamar(f: FormData, nombre: string, args: Record<string, unknown>, ok: string, ruta?: (data: unknown) => string,
  duplicado?: 'compra' | 'factura' | 'cobro') {
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc(nombre, args);
  if (error) volver(f, { ok: false, texto: mensaje(error, FASE6.test(nombre) ? 6 : FASE5.test(nombre) ? 5 : FASE4.test(nombre) ? 4 : FASE3.test(nombre) ? 3 : FASE2.test(nombre) ? 2 : 1) });
  // Fase 4: aviso de posible duplicado (mismo tercero, monto y número). Avisa; no bloquea. Sin la fase 4 no dice nada.
  let aviso = '';
  if (duplicado && typeof data === 'string') {
    const { data: parecido, error: errParecido } = await supabase.rpc('erp_duplicado', { p_clase: duplicado, p_id: data });
    if (errParecido && !esFuncionFaltante(errParecido)) aviso = ' No se pudo comprobar si está repetido: revíselo en la lista.';
    if (typeof parecido === 'string' && parecido) aviso = ` Atención: se parece a ${parecido}. Revise que no esté registrado dos veces.`;
  }
  volver(f, { ok: true, texto: ok + aviso }, ruta?.(data));
}

// Cargos y avisos ----------------------------------------------------------------------------------------------
export async function asignarCargo(f: FormData) {
  await llamar(f, 'erp_cargo_asignar', { p_usuario: uuid(texto(f, 'usuario')), p_cargo: texto(f, 'cargo') }, 'Cargo guardado.');
}

export async function avisoVisto(f: FormData) {
  await llamar(f, 'erp_aviso_visto', { p_id: uuid(texto(f, 'id')) }, 'Aviso marcado como visto.');
}

// Terceros -----------------------------------------------------------------------------------------------------
export async function guardarTercero(f: FormData) {
  const id = uuid(texto(f, 'id'));
  const datos = {
    nombre: texto(f, 'nombre'), tipo_persona: texto(f, 'tipo_persona'), pais: texto(f, 'pais'),
    tipo_documento: texto(f, 'tipo_documento'), documento: texto(f, 'documento'),
    condicion_tributaria: texto(f, 'condicion_tributaria'), pago_medio: texto(f, 'pago_medio'), pago_moneda: texto(f, 'pago_moneda'),
    telefono: texto(f, 'telefono'), correo: texto(f, 'correo'), direccion: texto(f, 'direccion'), ciudad: texto(f, 'ciudad'),
    roles: f.getAll('roles').filter((r): r is string => typeof r === 'string'),
    confirmar: texto(f, 'confirmar') === 'si',
  };
  await llamar(f, 'erp_tercero_guardar', { p_id: id, p: datos }, id ? 'Datos del tercero guardados.' : 'Tercero registrado.',
    (data) => `/erp/terceros/${String(data)}`);
}

export async function registrarCuenta(f: FormData) {
  await llamar(f, 'erp_cuenta_registrar', {
    p_tercero: uuid(texto(f, 'tercero')), p_banco: texto(f, 'banco'), p_numero: texto(f, 'numero'),
    p_titular: texto(f, 'titular'), p_moneda: texto(f, 'moneda'),
  }, 'Cuenta bancaria registrada. El Gerente General recibe el aviso.');
}

// Firmas (aprobar o rechazar) ------------------------------------------------------------------------------------
const DECIDIR: Record<string, { fn: string; arg: string }> = {
  soya_precio: { fn: 'erp_soya_decidir_precio', arg: 'p_lote' },
  soya_ajuste: { fn: 'erp_soya_ajuste_decidir', arg: 'p_ajuste' },
  compra: { fn: 'erp_compra_decidir', arg: 'p_id' },
  flete: { fn: 'erp_flete_decidir', arg: 'p_id' },
  estiba: { fn: 'erp_estiba_decidir', arg: 'p_id' },
  pago: { fn: 'erp_pago_decidir', arg: 'p_id' },
  venta: { fn: 'erp_venta_decidir', arg: 'p_id' },
  nota_credito: { fn: 'erp_nc_decidir', arg: 'p_id' },
  saldo_inicial: { fn: 'erp_saldo_inicial_decidir', arg: 'p_id' },
  cambio: { fn: 'erp_cambio_decidir', arg: 'p_id' },
  arqueo: { fn: 'erp_arqueo_decidir', arg: 'p_id' },
  ajuste_cierre: { fn: 'erp_ajuste_cierre_decidir', arg: 'p_id' },
  cxc_inicial: { fn: 'erp_cxc_inicial_decidir', arg: 'p_id' },
  // Venta local (VL1): descuento mayor al permitido, crédito fuera del límite y devoluciones; las aprueba gerencia.
  nota_venta: { fn: 'vl_nota_decidir', arg: 'p_id' },
  devolucion_vl: { fn: 'vl_devolucion_decidir', arg: 'p_id' },
};

export async function decidir(f: FormData) {
  const clase = texto(f, 'clase') ?? '';
  const id = uuid(texto(f, 'id'));
  const aprobar = texto(f, 'decision') === 'aprobar';
  // Un cobro no se «aprueba»: se confirma que el dinero llegó, o se rechaza con motivo.
  if (clase === 'cobro' && id) {
    if (aprobar) await llamar(f, 'erp_cobro_confirmar', { p_id: id }, 'Cobro confirmado: ya descontó las facturas del cliente.');
    await llamar(f, 'erp_cobro_rechazar', { p_id: id, p_motivo: texto(f, 'motivo') }, 'Cobro rechazado.');
  }
  // Una rendición de caja chica se aprueba eligiendo la cuenta de la que sale la reposición.
  if (clase === 'rendicion' && id) {
    await llamar(f, 'erp_cc_rendicion_decidir', { p_id: id, p_aprobar: aprobar, p_origen: uuid(texto(f, 'origen')), p_motivo: texto(f, 'motivo') },
      aprobar ? 'Reposición aprobada: el fondo de caja chica quedó completo.' : 'Rendición rechazada: los gastos vuelven a quedar por rendir.');
  }
  const d = DECIDIR[clase];
  if (!d || !id) volver(f, { ok: false, texto: 'No se reconoce lo que quiere aprobar.' });
  await llamar(f, d.fn, { [d.arg]: id, p_aprobar: aprobar, p_motivo: texto(f, 'motivo') }, aprobar ? 'Aprobado.' : 'Rechazado.');
}

/** Decisión 7: rechazar un cobro confirmado con la fecha en que el banco lo devolvió; un mes cerrado no cambia. */
export async function rechazarCobro(f: FormData) {
  await llamar(f, 'erp_cobro_revertir', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo'), p_fecha: texto(f, 'fecha'), p_referencia: texto(f, 'referencia') },
    'Cobro rechazado: la deuda del cliente volvió.');
}

// Soya -------------------------------------------------------------------------------------------------------------
export async function proponerPrecio(f: FormData) {
  await llamar(f, 'erp_soya_proponer_precio', {
    p_lote: uuid(texto(f, 'lote')), p_moneda: texto(f, 'moneda'), p_precio_t: leerMonto(texto(f, 'precio')),
    p_rau: texto(f, 'rau') === 'si', p_compra: uuid(texto(f, 'compra')), p_nota: texto(f, 'nota'),
  }, 'Precio registrado. El lote ya no recibe camiones; espera la aprobación del Gerente General.');
}

export async function registrarAjuste(f: FormData) {
  await llamar(f, 'erp_soya_ajuste_registrar', {
    p_lote: uuid(texto(f, 'lote')), p_tipo: texto(f, 'tipo'), p_valor: leerMonto(texto(f, 'valor')), p_motivo: texto(f, 'motivo'),
  }, 'Ajuste registrado. Espera la aprobación del Gerente General.');
}

// F4: parte de un lote con precio, estimación aparte y documentos que el proveedor entrega después.
export async function proponerParte(f: FormData) {
  await llamar(f, 'erp_soya_parte_proponer', {
    p_lote: uuid(texto(f, 'lote')), p_kilos: leerMonto(texto(f, 'kilos')), p_moneda: texto(f, 'moneda'), p_precio_t: leerMonto(texto(f, 'precio')), p_rau: texto(f, 'rau') === 'si', p_nota: texto(f, 'nota'),
  }, 'Precio de la parte registrado. Espera la aprobación del Gerente General; el resto del lote sigue sin precio.');
}

export async function fijarReferencia(f: FormData) {
  const precio = leerMonto(texto(f, 'precio'));
  await llamar(f, 'erp_soya_referencia', {
    p_lote: uuid(texto(f, 'lote')), p_revisar: texto(f, 'revisar'), p_precio_t: precio, p_moneda: precio === null ? null : texto(f, 'moneda'), p_fuente: texto(f, 'fuente'),
  }, 'Referencia guardada. Es una estimación: no crea deuda.');
}

export async function registrarDocProveedor(f: FormData) {
  const total = leerMonto(texto(f, 'monto'));
  const parte = leerMonto(texto(f, 'parte')) ?? total;
  const falta = total !== null && parte !== null && parte < total;
  await llamar(f, 'erp_doc_proveedor_registrar', { p: datosDoc(f), p_partes: [{ tipo: texto(f, 'origen_tipo'), id: uuid(texto(f, 'origen')), monto: parte }] },
    falta ? 'Documento registrado. Distribuya aquí el importe que falta.' : 'Documento registrado. La deuda no cambia.', falta ? (id) => `/erp/compras/documentos?doc=${String(id)}` : undefined);
}

const datosDoc = (f: FormData) => ({
  tipo: texto(f, 'tipo'), numero: texto(f, 'numero'), cuf: texto(f, 'cuf'), autorizacion: texto(f, 'autorizacion'), sin_codigo: texto(f, 'sin_codigo'), fecha: texto(f, 'fecha'), moneda: texto(f, 'moneda'),
  monto: leerMonto(texto(f, 'monto')), nota: texto(f, 'nota'),
});

export async function distribuirDocProveedor(f: FormData) {
  const filas = Array.from({ length: Math.min(Number(texto(f, 'filas')) || 0, 500) }, (_, i) => ({ obligacion: texto(f, `oblig_${i}`), monto: leerMonto(texto(f, `asig_${i}`)) }));
  await llamar(f, 'erp_doc_proveedor_distribuir', { p_id: uuid(texto(f, 'id')), p_partes: partesReparto(filas), p_motivo: texto(f, 'motivo') }, 'Distribución guardada. La deuda no cambia.');
}

export async function corregirDocProveedor(f: FormData) {
  await llamar(f, 'erp_doc_proveedor_corregir', { p_id: uuid(texto(f, 'id')), p: datosDoc(f), p_motivo: texto(f, 'motivo') }, 'Documento corregido. El anterior queda anulado y a la vista.', (id) => `/erp/compras/documentos?doc=${String(id)}`);
}

export async function anularDocProveedor(f: FormData) {
  await llamar(f, 'erp_doc_proveedor_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Documento anulado. Se conserva a la vista.');
}

// Compras ----------------------------------------------------------------------------------------------------------
// Control documental: la categoría de la compra y lo que pide cada una. No cambia proveedor, moneda ni importe.
const clasificacion = (f: FormData) => ({
  categoria: texto(f, 'categoria'), equipo_id: uuid(texto(f, 'equipo')), centro_costo_id: uuid(texto(f, 'centro_costo')), orden_mantenimiento: texto(f, 'orden_mantenimiento'),
  urgente: texto(f, 'urgente') === 'si', urgente_motivo: texto(f, 'urgente_motivo'), regulariza_id: uuid(texto(f, 'regulariza')),
});
export async function clasificarCompra(f: FormData) {
  await llamar(f, 'erp_compra_clasificar', { p_id: uuid(texto(f, 'id')), p: clasificacion(f) }, 'Clasificación guardada.');
}

export async function registrarCompra(f: FormData) {
  const lineas = [];
  for (let i = 0; i < 8; i++) {
    const descripcion = texto(f, `desc_${i}`);
    if (!descripcion) continue;
    if (leerMonto(texto(f, `cant_${i}`)) === null || leerMonto(texto(f, `precio_${i}`)) === null) {
      volver(f, { ok: false, texto: `Complete la cantidad y el precio de «${descripcion}».` });
    }
    lineas.push({ descripcion, cantidad: leerMonto(texto(f, `cant_${i}`)), unidad: texto(f, `unid_${i}`), precio: leerMonto(texto(f, `precio_${i}`)) });
  }
  const datos = {
    tercero_id: uuid(texto(f, 'tercero')), fecha: texto(f, 'fecha'), area: texto(f, 'area'), solicitante: texto(f, 'solicitante'),
    tipo: texto(f, 'tipo') === 'servicio' ? 'servicio' : 'bien',
    con_oc: texto(f, 'con_oc') === 'si', moneda: texto(f, 'moneda'), forma_pago: texto(f, 'forma_pago'),
    plazo_dias: texto(f, 'plazo_dias'), con_factura: texto(f, 'con_factura') === 'si', factura_numero: texto(f, 'factura_numero'),
    nota: texto(f, 'nota'), lineas, ...clasificacion(f),
  };
  await llamar(f, 'erp_compra_registrar', { p: datos }, 'Compra registrada. Espera su aprobación.', undefined, 'compra');
}

/** Administración confirma de una vez todo lo que falta (un servicio o una compra sin pasar por producción). */
export async function recibirCompra(f: FormData) {
  await llamar(f, 'erp_compra_recibir', {
    p_id: uuid(texto(f, 'id')), p_lineas: null, p_factura_numero: texto(f, 'factura_numero'), p_foto_ruta: null, p_nota: null,
  }, 'Recepción confirmada: la compra ya es deuda con el proveedor.');
}

/** Lo que no llegó de una compra parcial no se espera más: la compra queda recibida por lo que llegó. */
export async function cerrarSaldoCompra(f: FormData) {
  const id = uuid(texto(f, 'id'));
  await llamar(f, 'erp_compra_cerrar_saldo', { p_id: id, p_motivo: texto(f, 'motivo') },
    'Saldo cerrado: la compra queda recibida por lo que llegó.', () => `/erp/compras/${id}`);
}

export async function anularCompra(f: FormData) {
  await llamar(f, 'erp_compra_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Compra anulada.');
}

// Fletes y estiba ------------------------------------------------------------------------------------------------
export async function liquidarFletes(f: FormData) {
  const viajes = f.getAll('viaje').map((v) => uuid(String(v))).filter(Boolean);
  await llamar(f, 'erp_flete_liquidar', { p_modalidad: texto(f, 'modalidad'), p_asignaciones: viajes, p_nota: texto(f, 'nota') },
    'Liquidación registrada. Espera su aprobación.');
}

export async function liquidarEstiba(f: FormData) {
  const cargas = f.getAll('carga').map((v) => leerPendiente(String(v))).filter((x) => x !== null);
  await llamar(f, 'erp_estiba_liquidar', { p_modalidad: texto(f, 'modalidad'), p_cargas: cargas, p_nota: texto(f, 'nota') },
    'Liquidación de estiba registrada. Espera su aprobación.');
}

// Anticipos y pagos ----------------------------------------------------------------------------------------------
export async function registrarPago(f: FormData) {
  const [origenTipo, origenId] = (texto(f, 'origen') ?? '').split('|');
  const datos = {
    tipo: texto(f, 'tipo'), tercero_id: uuid(texto(f, 'tercero')), beneficiario_id: uuid(texto(f, 'beneficiario')),
    moneda: texto(f, 'moneda'), monto: leerMontoBolivia(texto(f, 'monto')), medio: texto(f, 'medio'), fecha: texto(f, 'fecha'),
    origen_tipo: origenId ? origenTipo : null, origen_id: uuid(origenId ?? null), nota: texto(f, 'nota'),
  };
  await llamar(f, 'erp_pago_registrar', { p: datos }, 'Registrado. Espera su aprobación.');
}

export async function marcarPagado(f: FormData) {
  await llamar(f, 'erp_pago_hacer', { p_id: uuid(texto(f, 'id')), p_cuenta: uuid(texto(f, 'cuenta')), p_referencia: texto(f, 'referencia') },
    'Pago hecho: ya se descontó de la deuda y de la cuenta de salida.');
}

export async function marcarUrgente(f: FormData) {
  await llamar(f, 'erp_pago_urgente', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') },
    'Marcado como urgente: ya se puede firmar fuera de la propuesta.');
}

// Control documental de los pagos: solo advierte hasta que Gerencia y Contabilidad lo pongan en vigencia.
export async function asignarRegularizacion(f: FormData) {
  const autoriza = texto(f, 'autoriza') === 'si';
  await llamar(f, 'erp_regularizacion_guardar', { p_pago: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo'), p_responsable: uuid(texto(f, 'responsable')), p_autoriza: autoriza },
    autoriza ? 'Excepción autorizada. Queda en Regularización de pagos.' : 'Responsable asignado.');
}
export async function cumplirDocumento(f: FormData) {
  await llamar(f, 'erp_doc_cumplir', { p_pago: uuid(texto(f, 'id')), p_codigo: texto(f, 'codigo'), p_referencia: texto(f, 'referencia') }, 'Documento registrado.');
}
export async function descumplirDocumento(f: FormData) {
  await llamar(f, 'erp_doc_descumplir', { p_pago: uuid(texto(f, 'id')), p_codigo: texto(f, 'codigo'), p_motivo: texto(f, 'motivo') }, 'Documento quitado: vuelve a quedar pendiente.');
}
const entero = (v: string | null) => (v && /^\d{1,4}$/.test(v) ? Number(v) : null);
export async function guardarPolitica(f: FormData) {
  await llamar(f, 'erp_doc_politica_guardar', { p_menor: leerMontoBolivia(texto(f, 'menor')), p_dias: entero(texto(f, 'dias')), p_horas: entero(texto(f, 'horas')), p_fraccion: entero(texto(f, 'fraccion')), p_compras: entero(texto(f, 'compras')) }, 'Valores guardados. Si cambió alguno, la política vuelve a esperar las firmas.');
}
export async function guardarRequisito(f: FormData) {
  const nivel = texto(f, 'nivel');
  await llamar(f, 'erp_doc_requisito_guardar', { p_id: uuid(texto(f, 'id')), p_si_falta: nivel === 'no' ? texto(f, 'antes') : nivel, p_activo: nivel !== 'no' }, 'Requisito guardado. Si cambió, la política vuelve a esperar las firmas.');
}
export async function firmarPolitica(f: FormData) {
  await llamar(f, 'erp_doc_politica_firmar', {}, 'Firma registrada.');
}
export async function vigenciaPolitica(f: FormData) {
  const activar = texto(f, 'activar') === 'si';
  await llamar(f, 'erp_doc_politica_vigencia', { p_activar: activar }, activar ? 'La política rige desde ahora para los pagos nuevos.' : 'La política vuelve a solo advertir.');
}

export async function anularPago(f: FormData) {
  await llamar(f, 'erp_pago_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Anulado.');
}

// ---------------------------------------------------------------------------------------------------------------
// Fase 2 · Ventas y cobros (reglas en 20280304000100_erp_fase2_ventas_cobros.sql).
export async function registrarVenta(f: FormData) {
  const datos = {
    tipo: texto(f, 'tipo'), documento: texto(f, 'documento'), referencia: texto(f, 'referencia'), tercero_id: uuid(texto(f, 'tercero')),
    producto_id: uuid(texto(f, 'producto')), toneladas: leerMonto(texto(f, 'toneladas')), moneda: texto(f, 'moneda'),
    precio_t: leerMonto(texto(f, 'precio_t')), incoterm: texto(f, 'incoterm'), forma_pago: texto(f, 'forma_pago'),
    anticipo_aplicacion: texto(f, 'anticipo_aplicacion'), anticipo_pct: leerMonto(texto(f, 'anticipo_pct')),
    plazo_dias: texto(f, 'plazo_dias'), plazo_desde: texto(f, 'plazo_desde'), facturacion: texto(f, 'facturacion'),
    flete: texto(f, 'flete'), nota: texto(f, 'nota'), pedido_id: uuid(texto(f, 'pedido')),
  };
  await llamar(f, 'erp_venta_registrar', { p: datos },
    datos.tipo === 'exportacion' || !['contado', 'anticipado'].includes(datos.forma_pago ?? 'contado')
      ? 'Venta registrada. Espera la aprobación del Gerente General.' : 'Venta nacional registrada.');
}

/** F3 · Une la venta con su pedido: desde ahí se sigue hasta el cobro. */
export async function vincularVenta(f: FormData) {
  await llamar(f, 'erp_venta_vincular', { p_venta: uuid(texto(f, 'id')), p_pedido: uuid(texto(f, 'pedido')), p_motivo: texto(f, 'motivo') }, 'Venta vinculada a su pedido.');
}

export async function cerrarVenta(f: FormData) {
  await llamar(f, 'erp_venta_cerrar', { p_id: uuid(texto(f, 'id')) }, 'Venta cerrada. El anticipo que sobró queda a favor del cliente.');
}

export async function anularVenta(f: FormData) {
  await llamar(f, 'erp_venta_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Venta anulada.');
}

export async function emitirFactura(f: FormData) {
  const camiones = f.getAll('camion').map((v) => uuid(String(v))).filter(Boolean);
  const datos = {
    venta_id: uuid(texto(f, 'venta')), numero: texto(f, 'numero'), fecha: texto(f, 'fecha'), camiones,
    sacos: texto(f, 'sacos'), peso_saco_kg: leerMonto(texto(f, 'peso_saco')), kg: leerMonto(texto(f, 'kg')),
    precio_t: leerMonto(texto(f, 'precio_t')), flete: leerMonto(texto(f, 'flete')), dex: texto(f, 'dex'), certificados: texto(f, 'certificados'),
    sucursal: texto(f, 'sucursal'), punto_venta: texto(f, 'punto_venta'), autorizacion: texto(f, 'autorizacion'),
  };
  await llamar(f, 'erp_factura_emitir', { p: datos }, 'Factura registrada como cuenta por cobrar. Se descontó el anticipo que corresponde.',
    undefined, 'factura');
}

/** F3 · Guarda el período tal como se informa. No bloquea operaciones ni cambia documentos. */
export async function reportarFacturacion(f: FormData) {
  const p = new URLSearchParams(texto(f, 'periodo') ?? '');
  await llamar(f, 'erp_facturacion_reportar', { p_desde: p.get('desde'), p_hasta: p.get('hasta'), p_motivo: texto(f, 'motivo') }, 'Período guardado como reportado.');
}

/** F3 · Sucursal, punto de venta y autorización de una factura ya registrada. No cambia número, fecha ni importe. */
export async function identificarFactura(f: FormData) {
  await llamar(f, 'erp_factura_identificar', { p_factura: uuid(texto(f, 'id')), p: { sucursal: texto(f, 'sucursal'), punto_venta: texto(f, 'punto_venta'), autorizacion: texto(f, 'autorizacion') }, p_motivo: texto(f, 'motivo') },
    'Identificación de la factura guardada.');
}

export async function documentosFactura(f: FormData) {
  await llamar(f, 'erp_factura_documentos', { p_id: uuid(texto(f, 'id')), p_dex: texto(f, 'dex'), p_certificados: texto(f, 'certificados') },
    'DEX y certificados guardados.');
}

export async function anularFactura(f: FormData) {
  await llamar(f, 'erp_factura_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') },
    'Factura anulada. Sus camiones vuelven a «por facturar».');
}

export async function registrarCobro(f: FormData) {
  const datos = {
    tipo: texto(f, 'tipo'), tercero_id: uuid(texto(f, 'tercero')), venta_id: uuid(texto(f, 'venta')), fecha: texto(f, 'fecha'),
    moneda: texto(f, 'moneda'), recibido: leerMonto(texto(f, 'recibido')), comision: leerMonto(texto(f, 'comision')),
    medio: texto(f, 'medio'), cuenta_id: uuid(texto(f, 'cuenta')), referencia: texto(f, 'referencia'),
    cheque_numero: texto(f, 'cheque_numero'), cheque_banco: texto(f, 'cheque_banco'), cheque_fecha: texto(f, 'cheque_fecha'),
  };
  await llamar(f, 'erp_cobro_registrar', { p: datos },
    datos.medio === 'cheque' ? 'Cheque registrado en cartera. Cuente como cobrado cuando se acredite.' : 'Cobro registrado. Espera la confirmación.',
    undefined, 'cobro');
}

/** Deuda de un cliente anterior al ERP: la registra la contadora y la aprueba el Gerente General antes de entrar a la cartera. */
export async function registrarCxcInicial(f: FormData) {
  const datos = {
    tercero_id: uuid(texto(f, 'tercero')), documento: texto(f, 'documento'), fecha: texto(f, 'fecha'), vence: texto(f, 'vence'),
    moneda: texto(f, 'moneda'), monto: leerMonto(texto(f, 'monto')), nota: texto(f, 'nota'),
  };
  await llamar(f, 'erp_cxc_inicial_registrar', { p: datos }, 'Saldo inicial registrado. Entra a la cartera cuando se aprueba.');
}

export async function anularCobro(f: FormData) {
  await llamar(f, 'erp_cobro_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Cobro anulado.');
}

export async function proponerNotaCredito(f: FormData) {
  const sacos = texto(f, 'sacos');
  await llamar(f, 'erp_nc_registrar', {
    p_factura: uuid(texto(f, 'factura')), p_tipo: texto(f, 'tipo'), p_monto: leerMonto(texto(f, 'monto')),
    p_motivo: texto(f, 'motivo'), p_sacos: sacos ? Number(sacos) : null,
  }, 'Nota de crédito registrada. La aprueba el Gerente General.');
}

export async function fijarCredito(f: FormData) {
  const limite = texto(f, 'limite');
  await llamar(f, 'erp_credito_fijar', {
    p_tercero: uuid(texto(f, 'tercero')), p_moneda: texto(f, 'moneda'), p_limite: limite === null ? null : leerMonto(limite),
    p_plazo_dias: Number(texto(f, 'plazo_dias') ?? 0),
  }, limite === null ? 'Límite de crédito quitado.' : 'Límite de crédito guardado.');
}

export async function autorizarDespacho(f: FormData) {
  await llamar(f, 'erp_despacho_autorizar', {
    p_asignacion: uuid(texto(f, 'asignacion')), p_tipo: texto(f, 'tipo'), p_accion: texto(f, 'accion'), p_motivo: texto(f, 'motivo'),
  }, 'Salida autorizada.');
}

export async function fijarControlDespacho(f: FormData) {
  const activo = texto(f, 'activo') === 'si';
  await llamar(f, 'erp_control_despacho_fijar', { p_activo: activo },
    activo ? 'Control encendido: los camiones esperan la autorización.' : 'Control apagado: solo quedan las alertas.');
}

// ---------------------------------------------------------------------------------------------------------------
// Fase 3 · Pagos, caja y bancos (reglas en 20280310000100_erp_fase3_pagos_caja_bancos.sql).
const fechaO = (f: FormData, k: string) => {
  const v = texto(f, k);
  return v && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null;
};

export async function crearPropuesta(f: FormData) {
  await llamar(f, 'erp_propuesta_crear', { p_fecha: fechaO(f, 'fecha'), p_nota: texto(f, 'nota') }, 'Propuesta creada. Agregue los pagos.',
    (data) => `/erp/propuestas?id=${String(data)}`);
}

export async function guardarPropuesta(f: FormData) {
  const id = uuid(texto(f, 'id'));
  const pagos = f.getAll('pagos').filter((v): v is string => typeof v === 'string').map(uuid).filter(Boolean);
  await llamar(f, 'erp_propuesta_pagos', { p_id: id, p_pagos: pagos }, 'Pagos de la propuesta guardados.', () => `/erp/propuestas?id=${id}`);
}

export async function presentarPropuesta(f: FormData) {
  const id = uuid(texto(f, 'id'));
  await llamar(f, 'erp_propuesta_presentar', { p_id: id }, 'Propuesta presentada. Espera las firmas.', () => `/erp/propuestas?id=${id}`);
}

export async function firmarPropuesta(f: FormData) {
  const id = uuid(texto(f, 'id'));
  await llamar(f, 'erp_propuesta_firmar', { p_id: id }, 'Firmó los pagos de la propuesta que le corresponden.', () => `/erp/propuestas?id=${id}`);
}

export async function fijarDiaPagos(f: FormData) {
  const d = Number(texto(f, 'dia'));
  await llamar(f, 'erp_dia_pagos_fijar', { p_dia: d >= 1 && d <= 7 ? d : null }, 'Día de pagos guardado.');
}

export async function guardarCuentaPropia(f: FormData) {
  const datos = {
    id: uuid(texto(f, 'id')), clase: texto(f, 'clase'), nombre: texto(f, 'nombre'), moneda: texto(f, 'moneda'), tipo: texto(f, 'tipo'),
    ultimos4: texto(f, 'ultimos4'), titular: texto(f, 'titular'), fondo_fijo: texto(f, 'caja_chica') === 'si' ? leerMonto(texto(f, 'fondo_fijo')) : null,
    custodio_id: texto(f, 'caja_chica') === 'si' ? uuid(texto(f, 'custodio')) : null, caja_cobros: texto(f, 'caja_cobros') === 'si',
    activa: texto(f, 'activa') ? texto(f, 'activa') === 'si' : null,
  };
  await llamar(f, 'erp_cuenta_propia_guardar', { p: datos }, datos.id ? 'Cuenta guardada.' : 'Cuenta registrada. Anote su saldo inicial.');
}

export async function registrarSaldoInicial(f: FormData) {
  await llamar(f, 'erp_saldo_inicial_registrar', { p_cuenta: uuid(texto(f, 'cuenta')), p_fecha: fechaO(f, 'fecha'), p_monto: leerMonto(texto(f, 'monto')) },
    'Saldo inicial registrado. Espera la aprobación del Gerente General.');
}

export async function registrarTraspaso(f: FormData) {
  const datos = {
    origen_id: uuid(texto(f, 'origen')), destino_id: uuid(texto(f, 'destino')), fecha: fechaO(f, 'fecha'), monto: leerMonto(texto(f, 'monto')),
    lugar: texto(f, 'lugar'), referencia: texto(f, 'referencia'), nota: texto(f, 'nota'), comision: leerMonto(texto(f, 'comision')),
  };
  await llamar(f, 'erp_traspaso_registrar', { p: datos }, 'Registrado. Si es un cambio de dólares, espera la decisión del Gerente General.');
}

export async function cambioHecho(f: FormData) {
  await llamar(f, 'erp_cambio_hecho', { p_id: uuid(texto(f, 'id')), p_tc: leerMonto(texto(f, 'tc')), p_referencia: texto(f, 'referencia') },
    'Cambio hecho: quedó anotada la diferencia de cambio.');
}

export async function anularTraspaso(f: FormData) {
  await llamar(f, 'erp_traspaso_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Traspaso anulado.');
}

export async function registrarMovBanco(f: FormData) {
  await llamar(f, 'erp_mov_banco_registrar', {
    p_cuenta: uuid(texto(f, 'cuenta')), p_fecha: fechaO(f, 'fecha'), p_tipo: texto(f, 'tipo'), p_monto: leerMonto(texto(f, 'monto')),
    p_concepto: texto(f, 'concepto'), p_pendiente: uuid(texto(f, 'pendiente')),
  }, 'Movimiento del banco registrado.');
}

export async function anularMovBanco(f: FormData) {
  await llamar(f, 'erp_mov_banco_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Movimiento anulado.');
}

export async function registrarGastoCC(f: FormData) {
  const datos = {
    caja_id: uuid(texto(f, 'caja')), fecha: fechaO(f, 'fecha'), concepto: texto(f, 'concepto'), monto: leerMonto(texto(f, 'monto')),
    comprobante: texto(f, 'comprobante'), comprobante_numero: texto(f, 'comprobante_numero'),
  };
  await llamar(f, 'erp_cc_gasto_registrar', { p: datos }, 'Gasto registrado.');
}

export async function anularGastoCC(f: FormData) {
  await llamar(f, 'erp_cc_gasto_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Gasto anulado.');
}

export async function rendirCC(f: FormData) {
  await llamar(f, 'erp_cc_rendir', { p_caja: uuid(texto(f, 'caja')) }, 'Rendición presentada. Espera la aprobación del Jefe administrativo financiero.');
}

export async function registrarArqueo(f: FormData) {
  await llamar(f, 'erp_arqueo_registrar', { p_caja: uuid(texto(f, 'caja')), p_contado: leerMonto(texto(f, 'contado')), p_nota: texto(f, 'nota') },
    'Arqueo registrado.');
}

export async function abrirConciliacion(f: FormData) {
  const mes = texto(f, 'mes');
  await llamar(f, 'erp_conciliacion_abrir', { p_cuenta: uuid(texto(f, 'cuenta')), p_mes: mes && /^\d{4}-\d{2}$/.test(mes) ? `${mes}-01` : null },
    'Conciliación abierta. Marque los movimientos que aparecen en el extracto.', (data) => `/erp/conciliacion?id=${String(data)}`);
}

export async function guardarConciliacion(f: FormData) {
  const id = uuid(texto(f, 'id'));
  const marcas = f.getAll('marca').filter((v): v is string => typeof v === 'string' && /^[a-z_]+\|[0-9a-f-]{36}$/i.test(v));
  await llamar(f, 'erp_conciliacion_guardar', { p_id: id, p_saldo_extracto: leerMonto(texto(f, 'saldo_extracto')), p_marcas: marcas },
    'Conciliación guardada.', () => `/erp/conciliacion?id=${id}`);
}

export async function anotarPendienteConciliacion(f: FormData) {
  const id = uuid(texto(f, 'id'));
  const m = leerMonto(texto(f, 'monto'));
  await llamar(f, 'erp_conciliacion_pendiente', {
    p_id: id, p_fecha: fechaO(f, 'fecha'), p_concepto: texto(f, 'concepto'), p_monto: m === null ? null : (texto(f, 'signo') === 'cargo' ? -Math.abs(m) : Math.abs(m)),
  }, 'Anotado. El Jefe administrativo financiero lo registrará.', () => `/erp/conciliacion?id=${id}`);
}

export async function cerrarConciliacion(f: FormData) {
  const id = uuid(texto(f, 'id'));
  const ruta = texto(f, 'extracto_ruta');
  await llamar(f, 'erp_conciliacion_cerrar', {
    p_id: id, p_nota: texto(f, 'motivo'), p_extracto_ruta: ruta && /^extractos\/[\w.-]+$/.test(ruta) ? ruta : null,
  }, 'Mes cerrado. Pasa a la firma del Gerente General.', () => `/erp/conciliacion?id=${id}`);
}

// Firma de conciliaciones (Gerente General) ----------------------------------------------------------------------
export async function firmarConciliacion(f: FormData) {
  await llamar(f, 'erp_conciliacion_firmar', { p_id: uuid(texto(f, 'id')) }, 'Conciliación firmada.', () => '/erp/conciliacion?vista=por_firmar');
}

export async function firmarConciliacionesQueCuadran(f: FormData) {
  const ids = f.getAll('ids').map((v) => uuid(String(v))).filter(Boolean);
  if (ids.length === 0) volver(f, { ok: false, texto: 'No hay conciliaciones que cuadren para firmar.' }, '/erp/conciliacion?vista=por_firmar');
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('erp_conciliacion_firmar_varias', { p_ids: ids });
  if (error) volver(f, { ok: false, texto: mensaje(error, 6) }, '/erp/conciliacion?vista=por_firmar');
  const n = Number(data ?? 0);
  volver(f, { ok: true, texto: n === 1 ? '1 conciliación firmada.' : `${n} conciliaciones firmadas.` }, '/erp/conciliacion?vista=por_firmar');
}

export async function devolverConciliacion(f: FormData) {
  await llamar(f, 'erp_conciliacion_devolver', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') },
    'Conciliación devuelta a la contadora con su motivo.', () => '/erp/conciliacion?vista=por_firmar');
}

// Fase 4 · Cierre mensual ------------------------------------------------------------------------------------------
const mesO = (f: FormData) => {
  const v = texto(f, 'mes');
  return v && /^\d{4}-\d{2}-01$/.test(v) ? v : null;
};
const rutaMes = (f: FormData) => () => `/erp/cierre?mes=${mesO(f) ?? ''}`;

export async function firmarCierreJefe(f: FormData) {
  await llamar(f, 'erp_cierre_firmar_jefe', { p_mes: mesO(f), p_nota: texto(f, 'nota') },
    'Mes firmado. Ahora lo firma el Gerente General.', rutaMes(f));
}

export async function firmarCierreGG(f: FormData) {
  await llamar(f, 'erp_cierre_firmar_gg', { p_mes: mesO(f), p_nota: texto(f, 'nota') },
    'Mes cerrado. Ya no se registra ni cambia nada con fecha de ese mes.', rutaMes(f));
}

export async function devolverCierre(f: FormData) {
  await llamar(f, 'erp_cierre_devolver', { p_mes: mesO(f), p_motivo: texto(f, 'motivo') },
    'Firma devuelta al Jefe administrativo financiero con su motivo.', rutaMes(f));
}

export async function registrarAjusteCierre(f: FormData) {
  const clase = texto(f, 'clase');
  const m = leerMonto(texto(f, 'monto'));
  const datos = {
    mes_original: mesO(f), documento: texto(f, 'documento'), clase,
    cuenta_id: clase === 'cuenta' ? uuid(texto(f, 'cuenta')) : null, tercero_id: clase === 'deuda' ? uuid(texto(f, 'tercero')) : null,
    moneda: texto(f, 'moneda'), monto: m === null ? null : (texto(f, 'signo') === 'menos' ? -Math.abs(m) : Math.abs(m)), motivo: texto(f, 'motivo'),
  };
  await llamar(f, 'erp_ajuste_cierre_registrar', { p: datos }, 'Ajuste de cierre registrado con fecha de hoy. Lo aprueba el Gerente General.', rutaMes(f));
}

// F2 · Apertura y consolidado por planta -------------------------------------------------------------------------
export async function asignarPlanta(f: FormData) {
  const lista = f.getAll('operacion').flatMap((v) => {
    const [tipo, id] = String(v).split('|');
    return tipo && uuid(id ?? null) ? [{ tipo, id }] : [];
  });
  await llamar(f, 'fin_unidad_asignar_varias', { p_lista: lista, p_unidad: uuid(texto(f, 'unidad')), p_motivo: texto(f, 'motivo') }, 'Planta asignada.');
}

export async function fijarPlantaAcopio(f: FormData) {
  await llamar(f, 'fin_unidad_acopio_fijar', { p_unidad: uuid(texto(f, 'unidad')) }, 'Planta guardada.');
}

export async function fijarPlantasUsuario(f: FormData) {
  await llamar(f, 'fin_usuario_unidades_fijar', { p_usuario: uuid(texto(f, 'usuario')), p_unidades: f.getAll('unidad').map((v) => uuid(String(v))).filter(Boolean) }, 'Plantas guardadas.');
}

export async function crearApertura(f: FormData) {
  await llamar(f, 'fin_apertura_crear', { p_unidad: uuid(texto(f, 'unidad')), p_corte: texto(f, 'corte') }, 'Apertura creada. Descargue la plantilla para completarla.',
    (id) => (typeof id === 'string' ? `/erp/apertura?id=${id}` : '/erp/apertura'));
}

export async function cambiarCorte(f: FormData) {
  await llamar(f, 'fin_apertura_corte', { p_id: uuid(texto(f, 'id')), p_corte: texto(f, 'corte') }, 'Fecha de corte cambiada.');
}

/** Revisa (o guarda) las filas ya leídas de la plantilla. No redirige: la pantalla muestra el resultado fila por fila. */
export async function cargarApertura(id: string, filas: FilaLeida[], guardar: boolean): Promise<{ error?: string; resultado?: ResultadoCarga }> {
  if (!uuid(id)) return { error: 'Esa apertura no existe.' };
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('fin_apertura_cargar', { p_id: id, p_filas: filas, p_guardar: guardar });
  if (error) return { error: mensaje(error) };
  if (guardar) revalidatePath('/erp', 'layout');
  return { resultado: data as ResultadoCarga };
}

export async function quitarDocApertura(f: FormData) {
  await llamar(f, 'fin_apertura_doc_quitar', { p_doc: uuid(texto(f, 'doc')), p_motivo: texto(f, 'motivo') }, 'Documento quitado.');
}

export async function docDistinto(f: FormData) {
  await llamar(f, 'fin_apertura_doc_distinto', { p_doc: uuid(texto(f, 'doc')), p_motivo: texto(f, 'motivo') }, 'Confirmado: es otro documento.');
}

export async function explicarDiferencia(f: FormData) {
  await llamar(f, 'fin_apertura_diferencia', {
    p_id: uuid(texto(f, 'id')), p_rubro: texto(f, 'rubro'), p_moneda: texto(f, 'moneda'), p_explicacion: texto(f, 'explicacion'), p_responsable: texto(f, 'responsable'),
  }, 'Diferencia registrada.');
}

export async function presentarApertura(f: FormData) {
  await llamar(f, 'fin_apertura_presentar', { p_id: uuid(texto(f, 'id')) }, 'Apertura presentada al Gerente General.');
}

export async function decidirApertura(f: FormData) {
  const validar = texto(f, 'decision') === 'validar';
  await llamar(f, 'fin_apertura_decidir', { p_id: uuid(texto(f, 'id')), p_validar: validar, p_motivo: texto(f, 'motivo') }, validar ? 'Apertura aprobada. Los saldos iniciales quedaron registrados.' : 'Apertura devuelta.');
}

export async function anularApertura(f: FormData) {
  await llamar(f, 'fin_apertura_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Apertura anulada.');
}

export async function revertirApertura(f: FormData) {
  await llamar(f, 'fin_apertura_revertir', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Apertura revertida. Los saldos volvieron a los de antes.');
}

// F2 · Anticipos a proveedores -----------------------------------------------------------------------------------
export async function aplicarAnticipo(f: FormData) {
  await llamar(f, 'fin_anticipo_aplicar', { p_anticipo: uuid(texto(f, 'anticipo')), p_doc: uuid(texto(f, 'doc')), p_monto: leerMonto(texto(f, 'monto')) }, 'Anticipo aplicado.');
}

export async function quitarAnticipo(f: FormData) {
  await llamar(f, 'fin_anticipo_quitar', { p_id: uuid(texto(f, 'aplicacion')), p_motivo: texto(f, 'motivo') }, 'Aplicación quitada.');
}

// ===== F7 · Previsión de efectivo, préstamos y compromisos (20280512000100_f7_prevision_prestamos.sql) =====
export async function registrarPrestamo(f: FormData) {
  const plan = leerCuotas(texto(f, 'cuotas') ?? '');
  if (plan.error) volver(f, { ok: false, texto: plan.error });
  const datos = {
    tercero_id: uuid(texto(f, 'tercero')), unidad_id: uuid(texto(f, 'unidad')), moneda: texto(f, 'moneda'), capital: leerMonto(texto(f, 'capital')), tasa_anual: leerMonto(texto(f, 'tasa')),
    fecha: fechaO(f, 'fecha'), contrato: texto(f, 'contrato'), inicial: texto(f, 'inicial') === 'si', capital_original: leerMonto(texto(f, 'capital_original')), desembolsado_en: fechaO(f, 'desembolsado_en'), corte: fechaO(f, 'corte'), nota: texto(f, 'nota'), cuotas: plan.cuotas,
  };
  await llamar(f, 'tes_prestamo_registrar', { p: datos }, 'Préstamo registrado. Espera la decisión del Gerente General.', (id) => `/erp/prestamos?id=${id}`);
}

export async function decidirPrestamo(f: FormData) {
  const si = texto(f, 'decision') === 'aprobar';
  await llamar(f, 'tes_prestamo_decidir', { p_id: uuid(texto(f, 'id')), p_aprobar: si, p_motivo: texto(f, 'motivo') }, si ? 'Préstamo aprobado.' : 'Préstamo rechazado.');
}

export async function anularPrestamo(f: FormData) {
  await llamar(f, 'tes_prestamo_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Préstamo anulado.');
}

export async function desembolsarPrestamo(f: FormData) {
  await llamar(f, 'tes_prestamo_desembolsar', {
    p_id: uuid(texto(f, 'id')), p_cuenta: uuid(texto(f, 'cuenta')), p_fecha: fechaO(f, 'fecha'), p_monto: leerMonto(texto(f, 'monto')), p_referencia: texto(f, 'referencia'),
  }, 'Ingreso del préstamo registrado.');
}

export async function pagarCuota(f: FormData) {
  await llamar(f, 'tes_prestamo_pagar', {
    p_cuota: uuid(texto(f, 'cuota')), p_cuenta: uuid(texto(f, 'cuenta')), p_fecha: fechaO(f, 'fecha'), p_referencia: texto(f, 'referencia'),
    p_montos: Object.fromEntries(['capital', 'interes', 'seguro', 'comision', 'otros'].map((k) => [k, leerMonto(texto(f, k)) ?? 0])),
  }, 'Pago de la cuota registrado.');
}

export async function proponerPlan(f: FormData) {
  const lineas = texto(f, 'cuotas') ?? '';
  const plan = lineas.trim() ? leerCuotas(lineas) : { cuotas: [], error: null };
  if (plan.error) volver(f, { ok: false, texto: plan.error });
  const datos = {
    prestamo_id: uuid(texto(f, 'id')), motivo: texto(f, 'motivo'), anticipo_capital: leerMonto(texto(f, 'anticipo_capital')), anticipo_interes: leerMonto(texto(f, 'anticipo_interes')),
    anticipo_cargos: leerMonto(texto(f, 'anticipo_cargos')), anticipo_fecha: fechaO(f, 'anticipo_fecha'), cuotas: plan.cuotas,
  };
  await llamar(f, 'tes_plan_proponer', { p: datos }, 'Cambio de plan registrado. Espera la decisión del Gerente General.');
}

export async function decidirPlan(f: FormData) {
  const si = texto(f, 'decision') === 'aprobar';
  await llamar(f, 'tes_plan_decidir', { p_plan: uuid(texto(f, 'id')), p_aprobar: si, p_motivo: texto(f, 'motivo') }, si ? 'Cambio de plan aprobado.' : 'Cambio de plan rechazado.');
}

export async function retirarPlan(f: FormData) {
  await llamar(f, 'tes_plan_retirar', { p_plan: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Cambio de plan retirado.');
}

export async function pagarAnticipo(f: FormData) {
  await llamar(f, 'tes_plan_pagar', { p_plan: uuid(texto(f, 'id')), p_cuenta: uuid(texto(f, 'cuenta')), p_fecha: fechaO(f, 'fecha'), p_referencia: texto(f, 'referencia') }, 'Pago anticipado registrado. Rige el plan nuevo.');
}

export async function fijarEscenario(f: FormData) {
  await llamar(f, 'tes_escenario_fijar', {
    p_clave: texto(f, 'clave'), p: {
      cobros_pct: leerMonto(texto(f, 'cobros_pct')), cobros_atraso: texto(f, 'cobros_atraso'), estimaciones: texto(f, 'estimaciones'), vencido_pagar: texto(f, 'vencido_pagar') === 'si',
      vencido_cobrar_pct: leerMonto(texto(f, 'vencido_cobrar_pct')), vencido_cobrar_dias: texto(f, 'vencido_cobrar_dias'),
    },
  }, 'Supuestos guardados.');
}

export async function anularMovPrestamo(f: FormData) {
  await llamar(f, 'tes_prestamo_mov_anular', { p_id: uuid(texto(f, 'id')), p_motivo: texto(f, 'motivo') }, 'Movimiento anulado.');
}

export async function fijarFechaProbable(f: FormData) {
  const fecha = texto(f, 'quitar') === 'si' ? null : fechaO(f, 'fecha');
  await llamar(f, 'tes_fecha_fijar', { p_tipo: texto(f, 'tipo'), p_id: uuid(texto(f, 'id')), p_fecha: fecha, p_motivo: texto(f, 'motivo') }, fecha ? 'Fecha probable anotada.' : 'Fecha probable quitada.');
}

export async function fijarMinimo(f: FormData) {
  await llamar(f, 'tes_minimo_fijar', { p_moneda: texto(f, 'moneda'), p_monto: leerMonto(texto(f, 'monto')) }, 'Saldo mínimo guardado.');
}

export async function registrarCompromiso(f: FormData) {
  const datos = {
    sentido: texto(f, 'sentido'), clase: texto(f, 'clase'), rubro: texto(f, 'rubro'), concepto: texto(f, 'concepto'), unidad_id: uuid(texto(f, 'unidad')), moneda: texto(f, 'moneda'),
    monto: leerMonto(texto(f, 'monto')), fecha: fechaO(f, 'fecha'), veces: texto(f, 'veces'), cada: texto(f, 'cada'),
  };
  await llamar(f, 'tes_compromiso_registrar', { p: datos }, 'Anotado en la previsión.');
}

export async function cerrarCompromiso(f: FormData) {
  const cumplido = texto(f, 'como') === 'cumplido';
  await llamar(f, 'tes_compromiso_cerrar', { p_id: uuid(texto(f, 'id')), p_cumplido: cumplido, p_serie: texto(f, 'serie') === 'si', p_motivo: texto(f, 'motivo') }, cumplido ? 'Marcado como cumplido.' : 'Anulado.');
}

export async function guardarVersion(f: FormData) {
  await llamar(f, 'tes_version_guardar', { p_unidad: uuid(texto(f, 'unidad')), p_nota: texto(f, 'nota') }, 'Versión guardada.');
}
