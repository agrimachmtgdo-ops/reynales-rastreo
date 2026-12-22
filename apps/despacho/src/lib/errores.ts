/** Error tal como lo devuelven Supabase/PostgREST (o un texto suelto). */
export type ErrorBase = { code?: string | null; message?: string | null; details?: string | null; hint?: string | null };

/**
 * Nombre en español de cada columna, para armar mensajes cuando la base rechaza un dato
 * (restricción sin mensaje propio o dato obligatorio vacío).
 */
export const NOMBRES_CAMPO: Record<string, string> = {
  conductor: 'nombre del conductor',
  chofer: 'chofer',
  placa: 'placa',
  destino: 'destino',
  nit: 'NIT',
  ci: 'carnet de identidad',
  documento: 'número de documento',
  numero: 'número',
  factura_numero: 'número de factura',
  comprobante_numero: 'número de comprobante',
  cheque_numero: 'número de cheque',
  cheque_banco: 'banco del cheque',
  cheque_fecha: 'fecha del cheque',
  referencia: 'referencia',
  nota: 'nota',
  nota_jefe: 'nota del jefe administrativo financiero',
  nota_gg: 'nota de gerencia',
  motivo: 'motivo',
  concepto: 'concepto',
  descripcion: 'descripción',
  unidad: 'unidad',
  area: 'área',
  solicitante: 'solicitante',
  banco: 'banco',
  titular: 'titular',
  soporte: 'respaldo',
  incoterm: 'incoterm',
  dex: 'DEX',
  certificados: 'certificados',
  prefijo: 'prefijo',
  nombre: 'nombre',
  razon_social: 'razón social',
  telefono: 'teléfono',
  correo: 'correo',
  email: 'correo',
  direccion: 'dirección',
  monto: 'monto',
  total: 'total',
  precio: 'precio',
  precio_t: 'precio por tonelada',
  precio_saco: 'precio por saco',
  cantidad: 'cantidad',
  sacos: 'sacos',
  kg: 'kilos',
  toneladas: 'toneladas',
  tc: 'tipo de cambio',
  plazo_dias: 'plazo en días',
  fecha: 'fecha',
  vence: 'fecha de vencimiento',
  moneda: 'moneda',
  medio: 'medio de pago',
  forma_pago: 'forma de pago',
  modalidad: 'modalidad',
  estado: 'estado',
  tipo: 'tipo',
  tercero_id: 'tercero (cliente o proveedor)',
  cliente_id: 'cliente',
  proveedor_id: 'proveedor',
  producto_id: 'producto',
  cuenta_id: 'cuenta',
  unidad_id: 'planta',
  lote_id: 'lote',
  venta_id: 'venta',
};

/** Mensaje en español para cada restricción (check) de la base que el operador puede romper al escribir. */
export const MENSAJES_RESTRICCION: Record<string, string> = {
  // Venta local
  vl_notas_conductor_check: 'El nombre del conductor debe tener al menos 3 letras (o déjelo vacío).',
  vl_notas_placa_check: 'La placa debe tener entre 3 y 20 caracteres (o déjela vacía).',
  vl_notas_destino_check: 'El destino debe tener entre 3 y 200 caracteres.',
  vl_notas_destino: 'Para una entrega escriba el destino.',
  vl_notas_plazo: 'El plazo no corresponde a la forma de pago: al contado va sin plazo y a crédito con 15 o 30 días.',
  vl_notas_plazo_dias_check: 'El plazo de crédito es de 15 o 30 días.',
  vl_notas_ocasional: 'A un cliente ocasional solo se le vende al contado.',
  vl_notas_factura_numero_check: 'El número de factura debe tener entre 1 y 40 caracteres.',
  vl_notas_nota_check: 'La nota no puede pasar de 500 caracteres.',
  vl_notas_total_check: 'El total de la nota debe ser mayor que cero.',
  vl_notas_flete_bs_check: 'El flete no puede ser negativo.',
  vl_lineas_sacos_check: 'Los sacos deben ser más de 0 y hasta 100.000.',
  vl_lineas_precio_check: 'El precio debe ser mayor que cero.',
  vl_precios_precio_saco_check: 'El precio por saco debe ser mayor que cero.',
  vl_precios_fechas: 'La fecha «vigente hasta» no puede ser anterior a «vigente desde».',
  vl_devoluciones_motivo_check: 'El motivo de la devolución debe tener entre 3 y 300 caracteres.',
  vl_cierres_caja_contado_check: 'El efectivo contado no puede ser negativo.',
  vl_plantas_prefijo_check: 'El prefijo lleva de 2 a 5 letras mayúsculas, sin acentos.',
  // Saldos de apertura y cuentas
  saldos_apertura_soporte_check: 'El respaldo del saldo inicial debe tener entre 5 y 300 caracteres.',
  erp_cuentas_bancarias_banco_check: 'El nombre del banco debe tener entre 2 y 80 caracteres.',
  erp_cuentas_bancarias_numero_check: 'El número de cuenta debe tener entre 4 y 40 caracteres.',
  erp_cuentas_bancarias_titular_check: 'El titular de la cuenta debe tener entre 2 y 120 caracteres.',
  // Pagos, compras, soya, fletes y estiba
  erp_pagos_monto_check: 'El monto del pago debe ser mayor que cero.',
  erp_pagos_nota_check: 'La nota no puede pasar de 300 caracteres.',
  erp_pagos_referencia_check: 'La referencia del pago debe tener entre 1 y 80 caracteres (o déjela vacía).',
  erp_compras_area_check: 'El área debe tener entre 2 y 80 caracteres (o déjela vacía).',
  erp_compras_solicitante_check: 'El solicitante debe tener entre 2 y 80 caracteres (o déjelo vacío).',
  erp_compras_factura_numero_check: 'El número de factura debe tener entre 1 y 40 caracteres.',
  erp_compras_nota_check: 'La nota no puede pasar de 500 caracteres.',
  erp_compras_motivo_check: 'El motivo debe tener entre 3 y 300 caracteres.',
  erp_compras_plazo_dias_check: 'El plazo debe estar entre 0 y 365 días.',
  erp_compras_total_check: 'El total de la compra debe ser mayor que cero.',
  erp_compra_lineas_descripcion_check: 'La descripción de cada línea debe tener entre 2 y 200 caracteres.',
  erp_compra_lineas_unidad_check: 'La unidad debe tener entre 1 y 20 caracteres (o déjela vacía).',
  erp_compra_lineas_cantidad_check: 'La cantidad de cada línea debe ser mayor que cero.',
  erp_compra_lineas_precio_check: 'El precio de una línea no puede ser negativo.',
  erp_compra_recepciones_factura_numero_check: 'El número de factura debe tener entre 1 y 40 caracteres.',
  erp_compra_recepciones_nota_check: 'La nota no puede pasar de 300 caracteres.',
  erp_compra_recepcion_lineas_cantidad_check: 'La cantidad recibida debe ser mayor que cero.',
  erp_lotes_soya_nota_check: 'La nota no puede pasar de 500 caracteres.',
  erp_lotes_soya_precio_t_check: 'El precio por tonelada debe ser mayor que cero.',
  erp_lote_ajustes_motivo_check: 'El motivo del ajuste debe tener entre 3 y 300 caracteres.',
  erp_fletes_nota_check: 'La nota no puede pasar de 500 caracteres.',
  erp_fletes_total_check: 'El total del flete debe ser mayor que cero.',
  erp_estiba_nota_check: 'La nota no puede pasar de 500 caracteres.',
  erp_estiba_total_check: 'El total de la estiba debe ser mayor que cero.',
  // Ventas, facturas, cobros y notas de crédito
  erp_ventas_referencia_check: 'La referencia debe tener entre 1 y 60 caracteres (o déjela vacía).',
  erp_ventas_incoterm_check: 'El incoterm debe tener entre 3 y 30 caracteres.',
  erp_ventas_incoterm: 'Una venta de exportación lleva incoterm.',
  erp_ventas_anticipo: 'Con anticipo y saldo indique el porcentaje de anticipo.',
  erp_ventas_anticipo_pct_check: 'El anticipo debe ser mayor que 0 % y hasta 100 %.',
  erp_ventas_plazo_dias_check: 'El plazo debe estar entre 0 y 365 días.',
  erp_ventas_precio_t_check: 'El precio por tonelada debe ser mayor que cero.',
  erp_ventas_toneladas_check: 'Las toneladas deben ser mayores que cero.',
  erp_ventas_nota_check: 'La nota no puede pasar de 500 caracteres.',
  erp_credito_limite_check: 'El límite de crédito no puede ser negativo.',
  erp_credito_plazo_dias_check: 'El plazo debe estar entre 0 y 365 días.',
  erp_facturas_numero_check: 'El número de factura debe tener entre 1 y 40 caracteres.',
  erp_facturas_dex_check: 'El DEX debe tener entre 1 y 60 caracteres (o déjelo vacío).',
  erp_facturas_certificados_check: 'Los certificados no pueden pasar de 300 caracteres.',
  erp_facturas_kg_check: 'Los kilos facturados deben ser mayores que cero.',
  erp_facturas_importe_check: 'El importe de la factura debe ser mayor que cero.',
  erp_facturas_tc_check: 'El tipo de cambio debe ser mayor que cero.',
  erp_cobros_referencia_check: 'La referencia del cobro debe tener entre 1 y 80 caracteres (o déjela vacía).',
  erp_cobros_cheque_numero_check: 'El número de cheque debe tener entre 1 y 30 caracteres.',
  erp_cobros_cheque_banco_check: 'El banco del cheque debe tener entre 2 y 60 caracteres.',
  erp_cobros_cheque: 'Para un cheque indique su número y su fecha.',
  erp_cobros_cuenta: 'Elija la cuenta donde entra el cobro (solo el efectivo va sin cuenta).',
  erp_cobros_anticipo: 'Un anticipo debe ir ligado a una venta.',
  erp_cobros_recibido_check: 'El monto recibido debe ser mayor que cero.',
  erp_cobros_comision_check: 'La comisión no puede ser negativa.',
  erp_cobros_tc_check: 'El tipo de cambio debe ser mayor que cero.',
  erp_notas_credito_motivo_check: 'El motivo de la nota de crédito debe tener entre 3 y 500 caracteres.',
  erp_notas_credito_monto_check: 'El monto de la nota de crédito debe ser mayor que cero.',
  erp_despacho_autorizaciones_motivo_check: 'El motivo debe tener entre 3 y 300 caracteres.',
  erp_cxc_iniciales_documento_check: 'El número de documento debe tener entre 1 y 40 caracteres.',
  erp_cxc_iniciales_nota_check: 'La nota no puede pasar de 300 caracteres.',
  erp_cxc_iniciales_monto_check: 'El monto por cobrar debe ser mayor que cero.',
  erp_cxc_iniciales_vence: 'El vencimiento no puede ser anterior a la fecha del documento.',
  erp_saldos_iniciales_monto_check: 'El saldo inicial no puede ser negativo.',
  // Caja, bancos y cierre
  erp_traspasos_referencia_check: 'La referencia debe tener entre 1 y 80 caracteres (o déjela vacía).',
  erp_traspasos_nota_check: 'La nota no puede pasar de 300 caracteres.',
  erp_traspasos_monto_origen_check: 'El monto que sale debe ser mayor que cero.',
  erp_traspasos_monto_destino_check: 'El monto que entra debe ser mayor que cero.',
  erp_traspasos_tc_real_check: 'El tipo de cambio debe ser mayor que cero.',
  erp_movimientos_banco_concepto_check: 'El concepto debe tener entre 3 y 200 caracteres.',
  erp_movimientos_banco_monto_check: 'El monto debe ser mayor que cero.',
  erp_propuestas_pago_nota_check: 'La nota no puede pasar de 300 caracteres.',
  erp_cc_gastos_concepto_check: 'El concepto del gasto debe tener entre 3 y 200 caracteres.',
  erp_cc_gastos_comprobante_numero_check: 'El número de comprobante debe tener entre 1 y 40 caracteres.',
  erp_cc_gastos_monto_check: 'Cada gasto de caja chica debe ser mayor que cero y hasta Bs 1.000.',
  erp_arqueos_nota_check: 'La nota no puede pasar de 300 caracteres.',
  erp_arqueos_contado_check: 'El efectivo contado no puede ser negativo.',
  erp_conciliacion_pendientes_concepto_check: 'El concepto debe tener entre 3 y 200 caracteres.',
  erp_conciliacion_pendientes_monto_check: 'El monto no puede ser cero.',
  erp_conciliacion_devoluciones_motivo_check: 'El motivo debe tener entre 3 y 300 caracteres.',
  erp_meses_nota_jefe_check: 'La nota no puede pasar de 500 caracteres.',
  erp_meses_nota_gg_check: 'La nota no puede pasar de 500 caracteres.',
  erp_ajustes_cierre_documento_check: 'El documento del ajuste debe tener entre 2 y 80 caracteres.',
  erp_ajustes_cierre_motivo_check: 'El motivo del ajuste debe tener entre 3 y 500 caracteres.',
  erp_ajustes_cierre_monto_check: 'El monto del ajuste no puede ser cero.',
};

/** Marcas de texto técnico en inglés (Postgres, PostgREST, red). Si aparece una, el texto no es un mensaje propio. */
const TECNICO_INGLES = /\b(violates|constraint|relation|column|duplicate key|invalid input|syntax|null value|value too long|permission denied|row-level security|does not exist|could not|failed|function|schema cache|jwt|operator|out of range|not found|unexpected|cannot|timeout|fetch|network|rows?|returned|requested|the|of|for|is|to|and|or|with|was|has)\b/i;
/** Señales de un mensaje escrito en español por nuestras funciones SQL o por la aplicación. */
const ESPANOL = /[áéíóúñÁÉÍÓÚÑ¿¡«»]|\b(el|la|los|las|de|del|que|no|ya|se|es|un|una|debe|para|con|sin|hay|falta|faltan|solo|revise|elija|escriba|y|en|al|por|son|cada|hasta|entre|este|esta|su|lo|demasiad[oa]s|desconocid[oa])\b/i;

/**
 * ¿Es un mensaje propio, ya en español? Regla simple: no lleva palabras técnicas en inglés
 * y, o bien viene de un `raise exception` sin código (P0001), o bien tiene tildes/ñ/« » o palabras comunes del español.
 */
export function esMensajePropio(texto: string, codigo?: string | null): boolean {
  if (!texto) return false;
  if (codigo === 'P0001' && ESPANOL.test(texto)) return true;
  return !TECNICO_INGLES.test(texto) && (codigo === 'P0001' || ESPANOL.test(texto));
}

/** Nombre legible de una columna (usa NOMBRES_CAMPO; si no está, cambia «_» por espacios). */
export function nombreCampo(columna: string): string {
  return NOMBRES_CAMPO[columna] ?? columna.replace(/_id$/, '').replace(/_/g, ' ');
}

/** Columna que vigila una restricción con nombre `<tabla>_<campo>_check` (o la más larga conocida al final del nombre). */
function campoDeRestriccion(restriccion: string, tabla?: string): string {
  const sinSufijo = restriccion.replace(/_check\d*$/, '');
  if (tabla && sinSufijo.startsWith(`${tabla}_`)) return sinSufijo.slice(tabla.length + 1);
  const conocido = Object.keys(NOMBRES_CAMPO)
    .filter((c) => sinSufijo === c || sinSufijo.endsWith(`_${c}`))
    .sort((a, b) => b.length - a.length)[0];
  return conocido ?? sinSufijo.split('_').pop() ?? sinSufijo;
}

function conPunto(texto: string): string {
  return /[.!?:]$/.test(texto.trim()) ? texto.trim() : `${texto.trim()}.`;
}

/** Aviso único cuando la base todavía no tiene una función o tabla. El nombre técnico queda en el registro interno. */
export const NO_HABILITADA = 'Esta función todavía no está habilitada. Avise al administrador del sistema.';

/** Código corto y estable de un error («E-4K7Q2»): el operador lo dicta y con él se ubica el detalle en el registro. */
export function codigoAviso(e: ErrorBase): string {
  let h = 2166136261;
  for (const c of `${e.code ?? ''}|${e.message ?? ''}`) h = Math.imul(h ^ c.charCodeAt(0), 16777619) >>> 0;
  return `E-${h.toString(36).toUpperCase().padStart(7, '0').slice(-5)}`;
}

/**
 * Guarda el detalle técnico en el registro interno (registros del servidor; en el navegador, su consola) y devuelve el
 * código que ve el operador. No se guarda `details`: puede traer datos de clientes o choferes.
 */
export function registrarTecnico(contexto: string, e: ErrorBase): string {
  const codigo = codigoAviso(e);
  console.error(JSON.stringify({ aviso: codigo, contexto, codigo: e.code ?? null, mensaje: e.message ?? null, pista: e.hint ?? null }));
  return codigo;
}

/**
 * Final de una frase «No se pudo leer X: …» cuando una lectura falla. Nunca muestra el texto técnico: solo un mensaje
 * nuestro en español, o qué hacer y el código para encontrar el detalle en el registro.
 */
export function detalleError(error: ErrorBase | string | null | undefined): string {
  const e: ErrorBase = typeof error === 'string' ? { message: error } : error ?? {};
  const texto = (e.message ?? '').replace(/^.*?ERROR:\s*/, '').trim();
  if (esMensajePropio(texto, e.code)) return texto;
  if (e.code === '42501' || /row-level security|permission denied/i.test(texto)) return 'su usuario no tiene permiso para ver estos datos';
  const codigo = registrarTecnico('lectura', e);
  if (esFuncionFaltante(e)) return `esta función todavía no está habilitada; avise al administrador del sistema (código ${codigo})`;
  return `intente de nuevo en un momento (código ${codigo})`;
}

/** Mensaje de una excepción atrapada en un formulario: el nuestro si está en español; si no, el de por defecto. */
export function mensajeExcepcion(err: unknown, porDefecto: string): string {
  if (!(err instanceof Error)) return porDefecto;
  if (esMensajePropio(err.message)) return err.message;
  return `${conPunto(porDefecto)} Revise la señal e intente de nuevo (código ${registrarTecnico('formulario', { message: err.message })}).`;
}

export const esFuncionFaltante = (e: ErrorBase) =>
  ['PGRST202', 'PGRST204', 'PGRST205', '42883', '42P01', '42703'].includes(e.code ?? '')
  || /Could not find the (function|table)|(relation|function|column) .* does not exist/i.test(e.message ?? '');

/**
 * Traduce un rechazo de la base a un mensaje claro en español para el operador. Es el único traductor:
 * todas las acciones de servidor lo usan en vez de mostrar `error.message`.
 *
 * Orden: (1) misión repetida de un envío; (2) mensajes propios en español (los `raise exception` de nuestras
 * funciones, con cualquier código) se devuelven tal cual; (3) permisos, duplicados y función faltante;
 * (4) restricciones 23514 (diccionario MENSAJES_RESTRICCION o regla genérica por nombre), 23502, 23503, 22P02, 22001;
 * (5) cualquier otro texto técnico queda en el registro interno y el operador ve «<porDefecto>» con un código para reportarlo.
 */
export function mensajeError(error: ErrorBase | string | null | undefined, porDefecto = 'No se pudo guardar.'): string {
  if (!error) return porDefecto;
  const e: ErrorBase = typeof error === 'string' ? { message: error } : error;
  const codigo = e.code ?? undefined;
  const texto = (e.message ?? '').replace(/^.*?ERROR:\s*/, '').trim();
  const todo = `${texto} ${e.details ?? ''}`;

  if (/misiones_envio_vivo/.test(todo)) return 'Este envío ya tiene otra misión activa.';
  if (esMensajePropio(texto, codigo)) return texto;
  if (codigo === '42501' || /row-level security|permission denied/i.test(texto)) {
    return 'No tiene permiso para esta acción. La hacen logística o el administrador.';
  }
  if (codigo === '23505' || /duplicate key/i.test(texto)) return 'Ese dato ya está registrado: revise si se guardó antes.';
  if (esFuncionFaltante(e)) {
    registrarTecnico('guardar', e);
    return NO_HABILITADA;
  }
  if (codigo === '23514' || /violates check constraint/i.test(texto)) {
    const restriccion = todo.match(/check constraint "([^"]+)"/i)?.[1];
    if (!restriccion) return 'Un dato no cumple la regla de la base (largo o valor permitido). Revise los datos.';
    if (MENSAJES_RESTRICCION[restriccion]) return MENSAJES_RESTRICCION[restriccion];
    const tabla = todo.match(/relation "([^"]+)"/i)?.[1];
    return `El dato "${nombreCampo(campoDeRestriccion(restriccion, tabla))}" no cumple la regla de la base (largo o valor permitido). Revíselo.`;
  }
  if (codigo === '23502' || /null value in column/i.test(texto)) {
    const columna = todo.match(/column "([^"]+)"/i)?.[1];
    return columna ? `Falta el dato "${nombreCampo(columna)}".` : 'Falta un dato obligatorio. Revise el formulario.';
  }
  if (codigo === '23503' || /violates foreign key constraint/i.test(texto)) {
    return 'El dato elegido ya no existe o está en uso por otro registro. Actualice la pantalla e intente de nuevo.';
  }
  if (codigo === '22P02' || /invalid input syntax/i.test(texto)) return 'Un número o una fecha tiene un formato inválido. Revise los datos.';
  if (codigo === '22001' || /value too long/i.test(texto)) return 'Un texto es más largo de lo permitido. Acórtelo e intente de nuevo.';
  if (!texto) return porDefecto;
  return `${conPunto(porDefecto)} Intente de nuevo; si se repite, avise al administrador con el código ${registrarTecnico('guardar', e)}.`;
}

/** La función, tabla o columna todavía no existe en la base (falta una actualización). Lo demás es una consulta que falló. */
export const faltaMigracion = (e: { code?: string } | null | undefined) => !!e && esFuncionFaltante({ code: e.code });

/**
 * Texto para una lectura que falló. Solo dice «falta una actualización» cuando la base lo informa con su código:
 * un corte o un permiso no se confunden con una migración sin aplicar.
 */
export function mensajeLectura(que: string, e: { code?: string; message?: string } | null | undefined): string {
  if (e?.code === '42501') return `No tiene permiso para ver ${que}.`;
  if (e?.code === 'P0001' && esMensajePropio(e.message ?? '', e.code)) return `No se pudo leer ${que}: ${conPunto(e.message ?? '')}`;
  const codigo = registrarTecnico(`lectura de ${que}`, e ?? {});
  if (faltaMigracion(e)) return `La consulta de ${que} todavía no está habilitada. Avise al administrador del sistema (código ${codigo}).`;
  return `No se pudo leer ${que}. Los datos no se perdieron: actualice la página en un momento. Si se repite, avise al administrador con el código ${codigo}.`;
}

/** Mensaje cuando un cambio no tocó ninguna fila (las reglas de acceso lo ignoraron sin error). */
export const SIN_PERMISO_CAMBIO = 'No se guardó: no tiene permiso para cambiar estos datos.';

/**
 * Error de lectura de la base. Se lanza para que la página muestre la pantalla de error (error.tsx)
 * en vez de un «no existe» o una lista vacía engañosa cuando en realidad la consulta falló.
 */
export class ErrorConsulta extends Error {
  readonly codigo?: string;
  constructor(que: string, error: { code?: string; message?: string }) {
    super(`No se pudo leer ${que}: ${error.message ?? 'error desconocido'}`);
    this.name = 'ErrorConsulta';
    this.codigo = error.code;
  }
}

/** Devuelve los datos de una consulta o lanza ErrorConsulta si la consulta falló. */
export function datosOError<T>(resultado: { data: T; error: { code?: string; message?: string } | null }, que: string): T {
  if (resultado.error) throw new ErrorConsulta(que, resultado.error);
  return resultado.data;
}
