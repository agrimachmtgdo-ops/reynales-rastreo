/**
 * ERP · Fase 1 · Compras y deudas: textos y tipos de las pantallas. Las reglas (quién registra, aprueba y paga,
 * el libro de deudas) viven en la base: supabase/migrations/20280303000100_erp_fase1_compras_deudas.sql.
 */
export type Moneda = 'BOB' | 'USD';

export const CARGOS: Record<string, string> = {
  gerente_general: 'Gerente General',
  jefe_adm_financiero: 'Jefe administrativo financiero',
  auxiliar_adm: 'Auxiliar administrativo',
  despacho: 'Encargado de despacho',
  comercial: 'Comercial',
  contadora: 'Contadora',
};

export const ROLES_TERCERO: Record<string, string> = {
  cliente: 'Cliente', proveedor: 'Proveedor', transportista: 'Transportista', productor: 'Productor', prestador: 'Prestador de servicios',
  cuadrilla: 'Cuadrilla', chofer: 'Chofer', otro: 'Otro acreedor o deudor',
};

export const ESTADOS: Record<string, string> = {
  abierto: 'Recibiendo camiones', en_precio: 'Precio por aprobar', aprobado: 'Precio aprobado',
  registrada: 'Por aprobar', aprobada: 'Aprobada', parcial: 'Parcial', recibida: 'Recibida', rechazada: 'Rechazada', anulada: 'Anulada',
  registrado: 'Por aprobar', pagado: 'Pagado', rechazado: 'Rechazado', anulado: 'Anulado', propuesto: 'Por aprobar',
};

/** Un pago aprobado todavía no salió: «Precio aprobado» es solo de los lotes de soya. */
export const estadoPago = (e: string) => (e === 'aprobado' ? 'Aprobado, por pagar' : ESTADOS[e] ?? e);

export const MEDIOS: Record<string, string> = {
  transferencia: 'Transferencia', cheque: 'Cheque', efectivo: 'Efectivo', qr: 'QR', deposito: 'Depósito',
};

export const FORMAS_PAGO: Record<string, string> = { contado: 'Contado', credito: 'Crédito', anticipo: 'Con anticipo' };

export const CLASES_FIRMA: Record<string, string> = {
  soya_precio: 'Precio de soya', soya_ajuste: 'Ajuste de soya', compra: 'Compra', flete: 'Fletes', estiba: 'Estiba', pago: 'Pago',
  venta: 'Venta de exportación', cobro: 'Cobro', nota_credito: 'Nota de crédito',
  saldo_inicial: 'Saldo inicial', cambio: 'Cambio de dólares', rendicion: 'Rendición de caja chica', arqueo: 'Ajuste de arqueo',
  ajuste_cierre: 'Ajuste de cierre', cxc_inicial: 'Saldo inicial por cobrar',
  compra_parcial: 'Compra incompleta', conciliacion: 'Conciliación por firmar', conciliacion_devuelta: 'Conciliación devuelta',
  nota_venta: 'Nota de venta local', devolucion_vl: 'Devolución de venta local',
};

export interface Yo {
  cargo: string | null; acceso: boolean; terceros: boolean; registra: boolean; fletes: boolean; paga: boolean; asigna_cargos: boolean;
}

export const SIN_ACCESO: Yo = { cargo: null, acceso: false, terceros: false, registra: false, fletes: false, paga: false, asigna_cargos: false };

export function leerYo(data: unknown): Yo {
  if (!data || typeof data !== 'object') return SIN_ACCESO;
  return { ...SIN_ACCESO, ...(data as Partial<Yo>) };
}

export const num = (v: unknown) => (v === null || v === undefined || v === '' ? 0 : Number(v));

/** Tipo de cambio con coma decimal: 6,97. */
export const cambio = (v: unknown) => num(v).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 4 });

export function kilos(n: number): string {
  return `${n.toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
}

/**
 * Lee un número escrito a mano en Bolivia: «20.000» (veinte mil), «1.234.567,50», «6,96», «6.96», «1,234.50», «0.100».
 * Regla del punto solo: si cada grupo después del punto tiene 3 cifras y la parte entera no es 0, es separador de miles.
 * Antes «20.000» se leía como 20 (corregido 16-dic-2026). No redondea (el tipo de cambio y los kilos llevan decimales).
 */
export function leerMonto(v: string | null | undefined): number | null {
  if (!v) return null;
  let t = v.replace(/[^\d.,-]/g, '');
  if (!t || !/\d/.test(t)) return null;
  const coma = t.lastIndexOf(',');
  const punto = t.lastIndexOf('.');
  if (coma >= 0 && punto >= 0) {
    // Los dos: el último es el decimal.
    t = coma > punto ? t.replace(/\./g, '').replace(',', '.') : t.replace(/,/g, '');
  } else if (punto >= 0 || coma >= 0) {
    const sep = punto >= 0 ? '.' : ',';
    const partes = t.split(sep);
    const entera = (partes[0] ?? '').replace('-', '');
    const miles = partes.length > 2 || (partes[1]?.length === 3 && entera !== '' && entera !== '0');
    t = miles ? partes.join('') : partes.join('.');
  }
  const n = Number(t);
  return Number.isFinite(n) ? n : null;
}

// ERP · Fase 2 · Ventas y cobros (reglas en supabase/migrations/20280304000100_erp_fase2_ventas_cobros.sql).
export const ESTADOS_VENTA: Record<string, string> = {
  registrada: 'Por aprobar', aprobada: 'Vigente', rechazada: 'Rechazada', cerrada: 'Cerrada', anulada: 'Anulada',
};
export const ESTADOS_COBRO: Record<string, string> = {
  registrado: 'Por confirmar', en_cartera: 'Cheque en cartera', confirmado: 'Confirmado', rechazado: 'Rechazado', anulado: 'Anulado',
};
export const FORMAS_PAGO_VENTA: Record<string, string> = {
  contado: 'Contado', credito: 'Crédito', anticipado: 'Anticipado (100 %)', anticipo_y_saldo: 'Anticipo y saldo', contra_documentos: 'Contra documentos',
};
export const FLETES_VENTA: Record<string, string> = { incluido: 'Incluido en el precio', recoge: 'Recoge en planta', aparte: 'Aparte (línea en la factura)' };
export const TIPOS_NC: Record<string, string> = { diferencia_destino: 'Diferencia en destino', devolucion: 'Devolución', otro: 'Otro' };
export const ACCIONES_PESO: Record<string, string> = {
  recontado: 'Se recontaron los sacos', repesado: 'Se repesaron 10 sacos', completado: 'Se completaron los sacos que faltaban', otro: 'Otro motivo',
};

export interface YoVentas {
  ve: boolean; vende: boolean; factura: boolean; gg: boolean; confirma: boolean; autoriza_peso: boolean; control_activo: boolean;
}
export const SIN_VENTAS: YoVentas = { ve: false, vende: false, factura: false, gg: false, confirma: false, autoriza_peso: false, control_activo: false };
export function leerYoVentas(data: unknown): YoVentas {
  if (!data || typeof data !== 'object') return SIN_VENTAS;
  return { ...SIN_VENTAS, ...(data as Partial<YoVentas>) };
}

// ERP · Fase 3 · Pagos, caja y bancos (reglas en supabase/migrations/20280310000100_erp_fase3_pagos_caja_bancos.sql).
export const DIAS_SEMANA: Record<string, string> = {
  1: 'Lunes', 2: 'Martes', 3: 'Miércoles', 4: 'Jueves', 5: 'Viernes', 6: 'Sábado', 7: 'Domingo',
};
export const TIPOS_MOV_BANCO: Record<string, string> = {
  comision: 'Comisión', itf: 'ITF', interes: 'Interés ganado', otro_cargo: 'Otro cargo del banco', otro_abono: 'Otro abono del banco',
};
export const COMPROBANTES: Record<string, string> = { factura: 'Factura', recibo: 'Recibo', sin_comprobante: 'Sin comprobante' };
export const ESTADOS_CAJA: Record<string, string> = {
  armando: 'Armando', presentada: 'Presentada', hecho: 'Hecho', aprobado: 'Aprobado', registrado: 'Por aprobar', rechazado: 'Rechazado',
  anulado: 'Anulado', aprobada: 'Aprobada', rechazada: 'Rechazada', cuadra: 'Cuadra', por_aprobar: 'Por aprobar', ajustado: 'Ajustado',
  abierta: 'Abierta', cerrada: 'Cerrada',
};

export interface YoCaja {
  gg: boolean; paga: boolean; registra: boolean; concilia: boolean; dia_pagos: number | null; caja_cobros: string | null; custodio: boolean;
}
export function leerYoCaja(data: unknown): YoCaja {
  const base: YoCaja = { gg: false, paga: false, registra: false, concilia: false, dia_pagos: null, caja_cobros: null, custodio: false };
  if (!data || typeof data !== 'object') return base;
  return { ...base, ...(data as Partial<YoCaja>) };
}

/** Cuenta de la empresa (banco o caja) con su saldo, según erp_cuentas_propias. */
export interface CuentaPropia {
  id: string; clase: 'banco' | 'caja'; nombre: string; ultimos4: string | null; moneda: Moneda; activa: boolean; fondo_fijo: number | null;
  custodio_id: string | null; custodio: string | null; saldo: number; sin_conciliar: number; saldo_inicial_estado: string | null;
  caja_cobros: boolean; ultimo_arqueo: string | null;
}
export const nombreCuenta = (c: { nombre: string; ultimos4: string | null }) => (c.ultimos4 ? `${c.nombre} · ${c.ultimos4}` : c.nombre);

/** Hoy en La Paz (AAAA-MM-DD). */
export const hoyLaPaz = () => new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });

/**
 * De dónde viene una factura por cobrar, según lo que informa la base (`tipo` de erp_facturas_lista). «Saldo inicial»
 * solo se escribe cuando la base lo dice: antes, toda factura sin venta del ERP (por ejemplo una nota de venta local)
 * salía como saldo inicial.
 */
export function origenFactura(f: { venta_numero: number | null; tipo?: string | null }): string {
  if (f.venta_numero) return `V-${f.venta_numero}`;
  if (f.tipo === 'venta_local') return 'Venta local';
  if (f.tipo === 'saldo_inicial') return 'Saldo inicial';
  return 'Origen por verificar';
}

/**
 * Cobertura de los saldos de caja y bancos: una cuenta sin saldo inicial aprobado, o un banco sin ninguna conciliación
 * con su extracto, puede mostrar cero sin que ese sea el dinero que hay. Devuelve el aviso o null si todo está respaldado.
 * `conBanco` = cuentas con al menos una conciliación (null = no se pudo leer).
 */
export function avisoCobertura(cuentas: Pick<CuentaPropia, 'id' | 'clase' | 'activa' | 'saldo_inicial_estado'>[], conBanco: Set<string> | null): string | null {
  const activas = cuentas.filter((c) => c.activa);
  if (activas.length === 0) return 'Cobertura incompleta: todavía no hay cuentas registradas, así que un saldo en cero no indica cuánto dinero hay.';
  const sinInicial = activas.filter((c) => c.saldo_inicial_estado !== 'aprobado').length;
  const sinExtracto = conBanco ? activas.filter((c) => c.clase === 'banco' && !conBanco.has(c.id)).length : 0;
  const partes = [
    sinInicial > 0 && `${sinInicial} de ${activas.length} ${activas.length === 1 ? 'cuenta' : 'cuentas'} sin saldo inicial aprobado`,
    sinExtracto > 0 && `${sinExtracto} ${sinExtracto === 1 ? 'banco' : 'bancos'} sin conciliar con su extracto`,
    !conBanco && 'no se pudieron leer las conciliaciones',
  ].filter(Boolean);
  return partes.length ? `Cobertura incompleta: ${partes.join('; ')}. Los saldos muestran lo registrado en el sistema, no el dinero comprobado.` : null;
}
