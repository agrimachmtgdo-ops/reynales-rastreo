/** Flujo comercial V1a: estados, nombres y cálculos de las cotizaciones (= proformas). */
import { saldoVence, type AnticipoDesde, type AnticipoVence, type CanalSeguimiento, type DocumentosModo, type LcPlazo, type SaldoDesde, type SaldoVence, type TerminosPago } from './comercial.ts';
import { textoRiesgo, type DatosRiesgo } from './incoterms.ts';
import { diaLaPaz } from './tareas.ts';

export const ESTADOS_COTIZACION = {
  borrador: 'Borrador',
  pendiente_aprobacion: 'Espera a gerencia',
  enviada: 'Enviada',
  vencida: 'Vencida',
  aprobada: 'Aprobada',
  perdida: 'Perdida',
  reemplazada: 'Reemplazada',
} as const;
export type EstadoCotizacion = keyof typeof ESTADOS_COTIZACION;

export const MOTIVOS_PERDIDA = [
  { id: 'precio', nombre: 'Precio' },
  { id: 'plazo', nombre: 'Plazo de entrega' },
  { id: 'calidad', nombre: 'Calidad o especificación' },
  { id: 'competidor', nombre: 'Eligió a un competidor' },
  { id: 'no_compro', nombre: 'El cliente no compró' },
  { id: 'flete', nombre: 'Flete' },
  { id: 'pago', nombre: 'Condiciones de pago' },
  { id: 'vencida', nombre: 'Venció sin respuesta' },
  { id: 'otro', nombre: 'Otro' },
] as const;

/** Corrección 2 · motivos para anular una cotización aprobada (solo administración y gerencia). */
export const MOTIVOS_ANULACION = [
  { id: 'prueba', nombre: 'Prueba' },
  { id: 'error_carga', nombre: 'Error al cargar' },
  { id: 'retracto', nombre: 'El cliente se retractó' },
  { id: 'otro', nombre: 'Otro' },
] as const;

/** Nombre del motivo de pérdida o de anulación. */
export const nombreMotivoPerdida = (id: string | null | undefined) =>
  [...MOTIVOS_PERDIDA, ...MOTIVOS_ANULACION].find((m) => m.id === id)?.nombre ?? null;

export interface Descuento { concepto: string; tipo: 'monto_t' | 'pct'; valor: number }

/** Un producto de la cotización (tabla cotizacion_lineas); cada línea genera su propio pedido. */
export interface LineaCotizacion {
  id: string;
  orden: number;
  producto_id: string;
  presentacion: string | null;
  toneladas: number;
  tolerancia_pct: number | null;
  precio_base: number;
  precio_piso: number | null;
  ficha_id: string | null;
  pedido_id: string | null;
  descuentos: Descuento[];
}

/** Normaliza las filas de cotizacion_lineas (con sus descuentos) que devuelve Supabase. */
export function normalizarLineas(filas: unknown[] | null | undefined): LineaCotizacion[] {
  type Fila = Omit<LineaCotizacion, 'descuentos'> & { descuentos?: (Descuento & { orden?: number })[] | null };
  return ((filas ?? []) as Fila[])
    .map((l) => ({
      ...l,
      toneladas: Number(l.toneladas), precio_base: Number(l.precio_base),
      tolerancia_pct: l.tolerancia_pct != null ? Number(l.tolerancia_pct) : null,
      precio_piso: l.precio_piso != null ? Number(l.precio_piso) : null,
      descuentos: [...(l.descuentos ?? [])].sort((a, b) => (a.orden ?? 0) - (b.orden ?? 0))
        .map((x) => ({ concepto: x.concepto, tipo: x.tipo, valor: Number(x.valor) })),
    }))
    .sort((a, b) => a.orden - b.orden);
}
export const COLUMNAS_LINEAS = 'id, orden, producto_id, presentacion, toneladas, tolerancia_pct, precio_base, precio_piso, ficha_id, pedido_id, descuentos:cotizacion_descuentos(concepto, tipo, valor, orden)';

export interface Cotizacion {
  id: string;
  anio: number | null;
  numero: number | null;
  version: number;
  anterior_id: string | null;
  estado: Exclude<EstadoCotizacion, 'vencida'>;
  cliente_id: string;
  contacto: string | null;
  comercial_id: string | null;
  producto_id: string;
  presentacion: string | null;
  toneladas: number;
  tolerancia_pct: number | null;
  incoterm: string;
  lugar_id: string;
  /** I1 · puerto de embarque (FAS, FOB, CFR y CIF). */
  puerto_embarque_id?: string | null;
  /** I6 · lugar de carga (planta u otro origen en Bolivia). */
  lugar_carga_id?: string | null;
  /** I7 · embarques parciales (vacío en cotizaciones anteriores a I7). */
  embarques_parciales?: boolean | null;
  embarques_parciales_detalle?: string | null;
  /** I4 · «INCOTERM|lugar_carga_id» para el que se decidió mantener una regla marítima con carga en el interior. */
  /** O4 · Frontera de salida de Bolivia (opcional). */
  frontera_salida_id?: string | null;
  regla_mantenida_para?: string | null;
  regla_mantenida_por?: string | null;
  regla_mantenida_en?: string | null;
  despacho_desde: string | null;
  despacho_hasta: string;
  precio_base: number;
  moneda: 'USD' | 'BOB';
  tipo_cambio: number | null;
  terminos_pago: TerminosPago;
  anticipo_pct: number | null;
  saldo_dias: number | null;
  /** O2 · Desde cuándo corren los días del saldo (vacío = sin indicar). */
  saldo_desde?: SaldoDesde | null;
  /** F3 · Plazo, punto de partida y medio de cada parte (vacío = dato anterior). */
  anticipo_vence?: AnticipoVence | null;
  anticipo_plazo_dias?: number | null;
  anticipo_desde?: AnticipoDesde | null;
  anticipo_fecha?: string | null;
  anticipo_medio?: string | null;
  saldo_medio?: string | null;
  /** F1 · Cuándo se paga el saldo (vacío = dato anterior: se lee por saldo_dias). */
  saldo_vence?: SaldoVence | null;
  saldo_fecha?: string | null;
  /** F2 · Cómo recibe el cliente los documentos (vacío = sin indicar). */
  documentos_modo?: DocumentosModo | null;
  /** F4 · Carta de crédito (con terminos_pago = carta_credito). */
  lc_plazo?: LcPlazo | null;
  lc_dias?: number | null;
  lc_banco_emisor?: string | null;
  lc_banco_confirmador?: string | null;
  lc_apertura_hasta?: string | null;
  /** F7 · Quién y por dónde hace el próximo seguimiento (vacío = el comercial, como antes). */
  seguimiento_responsable?: string | null;
  seguimiento_canal?: CanalSeguimiento | null;
  /** Contacto del cliente elegido de la lista (F8) o reconocido por el nombre. */
  contacto_id?: string | null;
  medio_pago: string;
  seguro: string;
  recargo_pct_semana: number | null;
  recargo_tope_pct: number | null;
  validez_dias: number;
  proximo_seguimiento: string | null;
  nota_interna: string | null;
  emitida_en: string | null;
  vence_el: string | null;
  exportador: Record<string, string> | null;
  precio_piso: number | null;
  autorizada_en: string | null;
  autorizada_por: string | null;
  nota_autorizacion: string | null;
  /** null = la revisó gerencia; emision = la emitió el administrador o gerencia con motivo; registro_posterior = anotada después. */
  autorizacion_origen?: 'emision' | 'registro_posterior' | null;
  /** Fecha real en que aprobó el cliente. */
  aprobada_en: string | null;
  /** Cuándo se registró la aprobación en el sistema. */
  aprobada_registrada_en?: string | null;
  aprobacion_tipo: 'documento' | 'telefono' | 'whatsapp' | null;
  aprobacion_nota: string | null;
  perdida_motivo: string | null;
  perdida_detalle: string | null;
  /** Cuándo se marcó perdida (vacío en las anteriores a esta columna). */
  perdida_en?: string | null;
  /** Corrección 2: anulada después de aprobada (admin o gerencia). */
  anulada_en?: string | null;
  anulada_por?: string | null;
  /** Corrección 3: lugar que pidió el cliente y la decisión «Mantener» (INCOTERM|lugar_id, quién, cuándo). */
  lugar_pedido?: string | null;
  lugar_mantenido_para?: string | null;
  lugar_mantenido_por?: string | null;
  lugar_mantenido_en?: string | null;
  pedido_id: string | null;
  creado_en: string;
  actualizado_en: string;
}

/** «138/26» (y «138/26 v2» con versión). */
export function codigoCotizacion(c: Pick<Cotizacion, 'anio' | 'numero' | 'version'>, conVersion = true): string | null {
  if (c.numero == null || c.anio == null) return null;
  const base = `${String(c.numero).padStart(3, '0')}/${String(c.anio % 100).padStart(2, '0')}`;
  return conVersion && c.version > 1 ? `${base} v${c.version}` : base;
}

/** Precio neto por tonelada: base menos montos por tonelada y menos porcentajes sobre la base (igual que la base de datos). */
export function precioNeto(base: number, descuentos: Pick<Descuento, 'tipo' | 'valor'>[]): number {
  const montos = descuentos.filter((d) => d.tipo === 'monto_t').reduce((t, d) => t + Number(d.valor), 0);
  const pct = descuentos.filter((d) => d.tipo === 'pct').reduce((t, d) => t + Number(d.valor), 0);
  return Math.round((base - montos - (base * pct) / 100) * 100) / 100;
}

/** C1 · Comparación con el piso. El piso (precios_referencia) está en USD por tonelada; en una cotización en Bs
 * el neto se pasa a USD con el tipo de cambio de la cotización, redondeado a 2 decimales (igual que emitir_cotizacion). */
export interface RevisionPiso {
  /** El neto queda bajo el piso. */
  bajo: boolean;
  /** Cotización en Bs sin tipo de cambio: no se puede comparar con el piso ni emitir (la base exige el tipo de cambio en Bs). */
  faltaTc: boolean;
  /** Neto en USD (null si no se puede convertir). */
  netoUsd: number | null;
  /** «Bs 3.400,00 (USD 488,51), piso Bs 3.480,00 (USD 500,00)» o «USD 480,00 (piso USD 500,00)». */
  texto: string | null;
}
const cifra = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const redondear2 = (n: number) => Math.round(n * 100) / 100;
export function revisarPiso(neto: number, pisoUsd: number | null, moneda: 'USD' | 'BOB', tipoCambio: number | null): RevisionPiso {
  const tc = tipoCambio != null && tipoCambio > 0 ? tipoCambio : null;
  if (moneda === 'USD') {
    const bajo = pisoUsd != null && neto < pisoUsd;
    return { bajo, faltaTc: false, netoUsd: neto, texto: pisoUsd != null ? `USD ${cifra(neto)} (piso USD ${cifra(pisoUsd)})` : null };
  }
  if (tc == null) return { bajo: false, faltaTc: true, netoUsd: null, texto: null };
  const netoUsd = redondear2(neto / tc);
  if (pisoUsd == null) return { bajo: false, faltaTc: false, netoUsd, texto: null };
  return {
    bajo: netoUsd < pisoUsd, faltaTc: false, netoUsd,
    texto: `Bs ${cifra(neto)} (USD ${cifra(netoUsd)}), piso Bs ${cifra(redondear2(pisoUsd * tc))} (USD ${cifra(pisoUsd)})`,
  };
}
/** Piso en la lista de cotizaciones: «Bs 3.500 (USD 500)» en Bs con tipo de cambio, o «USD 500». */
export function textoPisoLista(pisoUsd: number, moneda: 'USD' | 'BOB', tipoCambio: number | null): string {
  const n = (x: number) => x.toLocaleString('es-BO', { maximumFractionDigits: 0 });
  return moneda === 'BOB' && tipoCambio != null && tipoCambio > 0 ? `Bs ${n(pisoUsd * tipoCambio)} (USD ${n(pisoUsd)})` : `USD ${n(pisoUsd)}`;
}
/** Mensaje cuando una cotización en Bs no tiene tipo de cambio (el mismo que da la base de datos al emitir). */
export const MENSAJE_SIN_TC = 'La cotización está en bolivianos y no hay tipo de cambio cargado: sin él no se puede comparar con el piso (en USD). Pida al administrador que cargue el tipo de cambio del día en «Tipo de cambio» y vuelva a intentar.';

/** Estado visible: «enviada» pasada su fecha de vencimiento se muestra como «vencida». */
export function estadoVisible(c: Pick<Cotizacion, 'estado' | 'vence_el'>, hoy: string): EstadoCotizacion {
  return c.estado === 'enviada' && c.vence_el && c.vence_el < hoy ? 'vencida' : c.estado;
}

/**
 * Día (hora de La Paz) con que una cotización cerrada cuenta en un mes; null si sigue abierta.
 *  - Aprobada: el día en que aprobó el cliente.
 *  - Vencida: el de su validez (vale hasta terminar ese día). También la perdida con motivo «Venció sin respuesta».
 *  - Perdida: el día en que se marcó. Las anteriores a perdida_en solo tienen la última modificación.
 * En una vencida la modificación no interviene: anotar algo después no la cambia de mes.
 */
export function diaDeCierre(c: Pick<Cotizacion, 'estado' | 'vence_el' | 'aprobada_en' | 'perdida_motivo' | 'perdida_en' | 'actualizado_en'>, hoy: string): string | null {
  if (c.aprobada_en) return diaLaPaz(c.aprobada_en);
  const estado = estadoVisible(c, hoy);
  if (estado === 'vencida') return c.vence_el;
  if (estado !== 'perdida') return null;
  const marcada = diaLaPaz(c.perdida_en ?? c.actualizado_en);
  return c.perdida_motivo === 'vencida' && c.vence_el && c.vence_el < marcada ? c.vence_el : marcada;
}

export const hoyLaPaz = () => new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

/** Días hábiles (lunes a viernes sin feriados) — para mostrar en pantalla; la base de datos fija el vencimiento real. */
export function sumarDiasHabiles(desde: string, dias: number, feriados: Set<string>): string {
  const d = new Date(`${desde}T12:00:00Z`);
  let n = 0;
  while (n < dias) {
    d.setUTCDate(d.getUTCDate() + 1);
    const iso = d.toISOString().slice(0, 10);
    if (d.getUTCDay() !== 0 && d.getUTCDay() !== 6 && !feriados.has(iso)) n++;
  }
  return d.toISOString().slice(0, 10);
}

/**
 * Ayuda del formulario según el Incoterm (Incoterms® 2020): la misma frase de la proforma, dicha con
 * el nombre corto de la empresa y «el cliente», para que el comercial vea qué cotiza. Null si la regla no existe.
 */
export function ayudaIncoterm(incoterm: string, datos: DatosRiesgo, empresa: string): string | null {
  const t = textoRiesgo(incoterm, datos);
  if (!t) return null;
  const dicho = t
    .replace(/\bEl vendedor\b/g, empresa).replace(/\bdel vendedor\b/g, `de ${empresa}`).replace(/\bel vendedor\b/g, empresa)
    .replace(/\bEl comprador\b/g, 'El cliente').replace(/\bal comprador\b/g, 'al cliente').replace(/\bdel comprador\b/g, 'del cliente')
    .replace(/\bel comprador\b/g, 'el cliente');
  return `En ${incoterm.toUpperCase()}: ${dicho}`;
}

/** Requisitos para generar el pedido (función cotizacion_requisitos_pedido). */
export interface RequisitosPedido {
  hay_contrato: boolean;
  anticipo_exigido: boolean;
  anticipo_pct: number | null;
  hay_anticipo: boolean;
  /** Desde 20280503 siempre «aviso»: el pedido no se bloquea; se exige antes de cargar. */
  modo: 'aviso' | 'bloqueo';
  pendientes: ('contrato' | 'anticipo')[];
  /** E6 · sin la migración no vienen. */
  anticipo_requerido?: number | null;
  anticipo_recibido?: number;
  anticipo_sin_monto?: number;
  moneda?: 'USD' | 'BOB';
  exportacion?: boolean;
}

/** O3 · ¿La validez quedó cortada por el fin del plazo de despacho? (la base corta vence_el en despacho_hasta). */
export function validezCortada(c: { vence_el: string | null; despacho_hasta: string | null }): boolean {
  return !!c.vence_el && !!c.despacho_hasta && c.vence_el.slice(0, 10) === c.despacho_hasta.slice(0, 10);
}

/**
 * Ficha con ciudad (2026-12-12): dirección del comprador con su ciudad, como sale en la proforma y el contrato.
 * Si la ciudad ya está escrita en la dirección (clientes anteriores), no se repite.
 */
export function direccionConCiudad(direccion: string | null | undefined, ciudad: string | null | undefined): string | null {
  const d = (direccion ?? '').trim();
  const c = (ciudad ?? '').trim();
  if (!c) return d || null;
  if (d.toLowerCase().includes(c.toLowerCase())) return d;
  return d ? `${d}, ${c}` : c;
}

/**
 * D1 · ¿La dirección del cliente no trae la ciudad? La dirección es texto libre: se considera completa cuando
 * tiene al menos dos partes separadas por coma («Calle 1 # 2-3, Cali»). Vacía o de una sola parte: falta la ciudad.
 */
export function direccionSinCiudad(direccion: string | null | undefined): boolean {
  const partes = (direccion ?? '').split(',').map((x) => x.trim()).filter(Boolean);
  return partes.length < 2;
}

/** Datos por revisar antes de enviar la proforma (solo avisos, no impiden emitir). */
export function avisosCotizacion(
  c: Pick<Cotizacion, 'comercial_id'> & Partial<Pick<Cotizacion, 'terminos_pago' | 'saldo_dias' | 'saldo_desde' | 'saldo_vence'>> & { direccionCliente?: string | null },
  lineas: { producto_id: string; nombre: string; tolerancia_pct: number | null; tieneFicha: boolean }[],
): { id: string; texto: string; producto_id?: string }[] {
  const a: { id: string; texto: string; producto_id?: string }[] = [];
  const varios = lineas.length > 1;
  for (const l of lineas) {
    const tol = l.tolerancia_pct != null ? Number(l.tolerancia_pct) : null;
    if (tol == null || tol === 0) a.push({ id: `tolerancia-${l.producto_id}`, texto: `${varios ? `${l.nombre}: tolerancia` : 'Tolerancia'} 0 %: no se admite ni 1 kg de más o de menos` });
  }
  if (!c.comercial_id) a.push({ id: 'comercial', texto: 'Sin comercial asignado' });
  // O2 · «Saldo a 30 días» sin decir desde cuándo: avisa, no bloquea.
  // F1 · Solo cuando el saldo va a días (contra documentos o fecha fija no cuentan días).
  if (c.terminos_pago && saldoVence({ ...c, terminos_pago: c.terminos_pago }) === 'dias_desde' && !c.saldo_desde) {
    a.push({ id: 'saldo-desde', texto: 'Saldo sin fecha de referencia: no dice desde cuándo corren los días (factura, B/L o llegada)' });
  }
  // D1 · La proforma lleva la dirección del importador: sin ciudad queda incompleta (avisa, no bloquea).
  if (c.direccionCliente !== undefined && direccionSinCiudad(c.direccionCliente)) {
    a.push({ id: 'cliente-ciudad', texto: 'La dirección del cliente no trae la ciudad: complétela en Catálogos → Clientes' });
  }
  for (const l of lineas) {
    if (!l.tieneFicha) a.push({ id: `ficha-${l.producto_id}`, producto_id: l.producto_id, texto: `${l.nombre || 'El producto'} sin ficha técnica: la proforma sale sin ese anexo` });
  }
  return a;
}
