/** Gestión documental · GD-02 · Tipos y textos de las pantallas (sin red ni base: se prueba solo). La base decide permisos y estados. */
export type Tono = 'neutral' | 'espera' | 'error' | 'ok';
type Texto = { texto: string; tono: Tono };

export interface Yo {
  id: string;
  activo: boolean; ve: boolean; ve_todo: boolean; audita: boolean; valida: boolean; aprueba: boolean; comercial: boolean; comex: boolean; almacen: boolean;
  /** Ya hubo un ensayo satisfactorio de restauración: el depósito acepta originales. */
  recibe_archivos: boolean; plantas: { id: string; nombre: string }[];
}
export const SIN_ACCESO: Yo = { id: '', activo: false, ve: false, ve_todo: false, audita: false, valida: false, aprueba: false, comercial: false, comex: false, almacen: false, recibe_archivos: false, plantas: [] };
export const leerYo = (x: unknown): Yo => ({ ...SIN_ACCESO, ...(x && typeof x === 'object' ? (x as Partial<Yo>) : {}) });

/** Secciones del módulo que ve cada persona. */
export function seccionesDe(yo: Yo): { href: string; texto: string }[] {
  return [
    yo.ve && { href: '/expedientes', texto: 'Expedientes' },
    yo.ve && { href: '/expedientes/corporativos', texto: 'Certificados de la empresa' },
    (yo.almacen || yo.ve_todo) && { href: '/expedientes/movimientos', texto: 'Movimientos físicos' },
    yo.ve_todo && { href: '/expedientes/ventas', texto: 'Ventas facturadas' },
    yo.ve_todo && { href: '/expedientes/panel', texto: 'Panel de control' },
  ].filter((x): x is { href: string; texto: string } => !!x);
}

export interface FilaBandeja {
  id: string; codigo: string; titulo: string; mercado: string; pais: string | null; estado: string; cliente: string | null; planta: string | null; responsable: string | null; responsable_id: string | null;
  pedidos: number; cubiertos: number; faltan: number; atrasados: number; abiertas: number; graves: number; sin_comprobar: number; sin_vincular: number;
  facturas: { numero: string | null; etapa: string; estado_sin: string }[] | null; mia: boolean; actualizado_en: string; creado_en: string;
}
export interface Bandeja { total: number; mias: number; pagina: number; por_pagina: number; filas: FilaBandeja[] }
export interface Requisito {
  id: string; tipo: string; area: string; obligatorio: boolean; orden: number; responsable_id: string | null; vence: string | null; no_aplica: string | null; estado: string; documento_id: string | null; detalle: string | null;
  /** Lo que pasa hoy con el documento que ya cubre (venció, por vencer, anulado). No cambia el estado. */
  alerta: string | null; evaluado_desde: string; evaluado: string; evaluado_por: 'salida' | 'dex' | 'factura' | 'cierre' | 'hoy';
  /** Fechas de salida que hay que cubrir, y los documentos que las cubren (más de uno si se renovó entre salidas). */
  fechas: number; documentos: string[];
  /** Todavía no es obligatorio: lo será cuando el recorrido llegue a ese punto. */
  momento: string | null; origen: string[]; exento: string | null; motivo: string | null;
}

export const TIPO_DOCUMENTO: Record<string, string> = {
  factura_sin: 'Factura del SIN', dex: 'Declaración de exportación (DEX)', certificado_origen: 'Certificado de origen', fitosanitario: 'Certificado fitosanitario', certificado_analisis: 'Certificado de análisis',
  lista_empaque: 'Lista de empaque', bl: 'Conocimiento de embarque (BL)', crt: 'Carta de porte (CRT)', mic_dta: 'Manifiesto de carga (MIC/DTA)', guia: 'Guía de remisión', orden_compra: 'Orden de compra', contrato: 'Contrato',
  informe_inspeccion: 'Informe técnico de inspección', guia_firmada: 'Guía firmada en la entrega', booking: 'Reserva de embarque (booking)', ticket_balanza: 'Ticket de balanza',
  comprobante: 'Comprobante', reporte_sin: 'Comprobación ante el SIN', caipj: 'Informe CAIPJ', referencia_ministerial: 'Referencia ministerial', plantilla: 'Plantilla', otro: 'Otro documento',
};
export const tipoDocumento = (t: string | null | undefined) => (t && TIPO_DOCUMENTO[t]) || 'Documento';
/** Lo que se carga a mano desde el expediente. La factura entra por su propio formulario. */
export const TIPOS_CARGA = ['lista_empaque', 'certificado_origen', 'fitosanitario', 'certificado_analisis', 'informe_inspeccion', 'dex', 'contrato', 'orden_compra', 'guia', 'guia_firmada', 'ticket_balanza', 'crt', 'mic_dta', 'booking', 'bl', 'comprobante', 'otro'];
/** Lo que una regla puede pedir. */
export const TIPOS_REGLA = ['factura_sin', 'reporte_sin', ...TIPOS_CARGA.filter((t) => t !== 'otro')];
/** Documentos con plazo: al cargarlos se pregunta desde y hasta cuándo rigen. */
export const TIPOS_CON_VIGENCIA = ['certificado_origen', 'fitosanitario', 'certificado_analisis', 'informe_inspeccion'];
export const TIPOS_CORPORATIVOS = ['certificado_origen', 'fitosanitario', 'certificado_analisis', 'contrato', 'otro'];
export const MODALIDAD: Record<string, string> = { retiro: 'Retiro en planta', entrega: 'Entrega al cliente', terrestre: 'Terrestre', maritima: 'Marítima', aerea: 'Aérea', muestra: 'Muestra' };
export const modalidadesDe = (mercado: string) => (mercado === 'nacional' ? ['retiro', 'entrega', 'muestra'] : mercado === 'exportacion' ? ['terrestre', 'maritima', 'aerea', 'muestra'] : []);
export const VARIANTE: Record<string, string> = { original_digital: 'Original digital', firmado: 'Firmado', escaneo: 'Escaneado', copia: 'Copia', rectificacion: 'Rectificación', anexo: 'Anexo' };
export const AREA: Record<string, string> = { comercial: 'Comercialización', comercio_exterior: 'Comercio Exterior', contabilidad: 'Contabilidad', almacen: 'Almacén', gerencia: 'Gerencia' };

const de = (t: Record<string, Texto>, x: string | null | undefined): Texto => (x && t[x]) || { texto: x ?? '—', tono: 'neutral' };
const ESTADO_EXPEDIENTE: Record<string, Texto> = { abierto: { texto: 'En trabajo', tono: 'espera' }, completo: { texto: 'Completo', tono: 'ok' }, cerrado: { texto: 'Cerrado', tono: 'neutral' }, anulado: { texto: 'Anulado', tono: 'error' } };
const ESTADO_REQUISITO: Record<string, Texto> = {
  cubierto: { texto: 'Cubierto', tono: 'ok' }, no_aplica: { texto: 'No corresponde', tono: 'neutral' }, falta: { texto: 'Falta', tono: 'error' }, observado: { texto: 'Observado', tono: 'error' },
  por_validar: { texto: 'Por validar', tono: 'espera' }, vencido: { texto: 'Vencido', tono: 'error' }, futuro: { texto: 'Todavía no regía', tono: 'error' }, sin_vigencia: { texto: 'Vigencia desconocida', tono: 'error' }, sin_archivo: { texto: 'Sin archivo', tono: 'espera' },
};
const VINCULACION: Record<string, Texto> = {
  pendiente: { texto: 'Pendiente de vinculación', tono: 'espera' }, provisional: { texto: 'Vinculación provisional', tono: 'espera' }, observada: { texto: 'Vinculación observada', tono: 'error' },
  confirmada: { texto: 'Vinculación confirmada', tono: 'ok' }, rechazada: { texto: 'Vinculación rechazada', tono: 'error' }, anulada: { texto: 'Vinculación anulada', tono: 'neutral' },
};
const FISCAL: Record<string, Texto> = {
  sin_cuf_comprobado: { texto: 'CUF sin comprobar', tono: 'error' }, por_validar: { texto: 'Por validar', tono: 'espera' }, pendiente_de_comprobacion: { texto: 'Pendiente de comprobación ante el SIN', tono: 'espera' },
  confirmada: { texto: 'Vigente ante el SIN', tono: 'ok' }, anulada: { texto: 'Anulada en el SIN', tono: 'error' },
};
const GRAVEDAD: Record<string, Texto> = { aviso: { texto: 'Aviso', tono: 'neutral' }, importante: { texto: 'Importante', tono: 'espera' }, bloquea: { texto: 'Bloquea', tono: 'error' }, critica: { texto: 'Crítica', tono: 'error' } };
export const estadoExpediente = (x?: string | null) => de(ESTADO_EXPEDIENTE, x);
export const estadoRequisito = (x?: string | null) => de(ESTADO_REQUISITO, x);
const EVALUADO: Record<string, string> = { salida: 'la salida física', dex: 'la DEX', factura: 'la emisión de la factura', cierre: 'el cierre del expediente' };
/** Con qué fecha se juzgó la vigencia de los certificados. Las recibe ya escritas para mostrar. */
export function textoVigencia(por: string, desde: string, hasta: string, fechas: number): string {
  if (!EVALUADO[por]) return 'La operación todavía no tiene fecha: la vigencia de los certificados se evalúa con la de hoy.';
  return fechas > 1 ? `Vigencia de los certificados evaluada en ${fechas} fechas, del ${desde} al ${hasta}: cada salida necesita uno que rija ese día.` : `Vigencia de los certificados evaluada al ${hasta}, fecha de ${EVALUADO[por]}.`;
}
/** Vigencia de un certificado: nunca se supone que «sin fecha» sea «no vence». */
export function vigenciaDe(d: { vigencia: string | null; vigente_desde: string | null; vigente_hasta: string | null }, hoy: string, pronto: string): Texto & { fecha?: 'desde' | 'hasta' } {
  if (d.vigencia === 'desconocida') return { texto: 'Vigencia desconocida', tono: 'error' };
  if (d.vigente_desde && d.vigente_desde > hoy) return { texto: 'Todavía no rige', tono: 'espera', fecha: 'desde' };
  if (d.vigente_hasta) return { texto: d.vigente_hasta < hoy ? 'Vencido' : d.vigente_hasta <= pronto ? 'Por vencer' : 'Vigente', tono: d.vigente_hasta < hoy ? 'error' : d.vigente_hasta <= pronto ? 'espera' : 'ok', fecha: 'hasta' };
  return d.vigencia === 'sin_vencimiento' ? { texto: 'Sin vencimiento confirmado', tono: 'ok' } : { texto: 'Sin vencimiento', tono: 'neutral' };
}
const MOMENTO: Record<string, string> = { salida_transbordo: 'Será obligatorio si hay transbordo.', entrega: 'Será obligatorio al enlazar la misión.', embarque: 'Será obligatorio al embarcar.' };
/** Por qué se pide un documento, en palabras. La regla general de la operación no se explica: es lo normal. */
export function porQue(r: Pick<Requisito, 'origen' | 'momento' | 'exento' | 'motivo'>, nombrePais: (c: string) => string): string[] {
  const una = (x: string): string => {
    const [k, ...v] = x.split(':'); const dato = v.join(':');
    return k === 'cliente' ? 'este cliente' : k === 'pais' ? `el destino ${nombrePais(dato)}` : k === 'producto' ? `el producto ${dato}` : k === 'modalidad' ? `la modalidad ${(MODALIDAD[dato] ?? dato).toLowerCase()}` : '';
  };
  const lista = r.origen.map((o) => (o === 'mercado' ? '' : o === 'aparte' ? `Pedido solo aquí${r.motivo ? `: ${r.motivo}` : ''}.` : o === 'erp:no_requerido' ? 'La ficha del cliente dice «no lo requiere»: solo Gerencia puede eximirlo.'
    : o === 'erp:cliente' ? 'Lo exige la ficha del cliente.' : o.startsWith('erp:pais:') ? `Regla del ERP por ${una(o.slice(4))}.` : o.startsWith('erp:') ? '' : `Por ${o.split(' + ').map(una).join(' y ')}.`));
  return [...lista, r.momento ? MOMENTO[r.momento] ?? '' : '', r.exento ? `Gerencia lo eximió: ${r.exento}.` : ''].filter(Boolean);
}
export const estadoVinculacion = (x?: string | null) => de(VINCULACION, x);
export const condicionFiscal = (x?: string | null) => de(FISCAL, x);
export const gravedad = (x?: string | null) => de(GRAVEDAD, x);

export function operacion(mercado: string, pais: string | null, nombrePais: (c: string) => string): string {
  if (mercado === 'nacional') return 'Venta nacional';
  if (mercado === 'exportacion') return pais ? `Exportación · ${nombrePais(pais)}` : 'Exportación · sin destino';
  return 'Por clasificar';
}
export const HECHO: Record<string, string> = { carga: 'Carga en almacén', porteria: 'Salida por portería', en_ruta: 'GPS: en ruta', salida_local: 'Salida de venta local', facturacion: 'Factura emitida' };
export const ENLACE: Record<string, string> = {
  pedido: 'Pedido', envio: 'Envío', mision: 'Misión', camion: 'Camión', nota_local: 'Venta local', documento_mision: 'Documento de la misión', documento_comercial: 'Documento comercial',
  documento_corporativo: 'Certificado de la empresa', factura_erp: 'Factura en Finanzas', factura_anterior: 'Factura del registro anterior',
};

export interface Evento { id: number; en: string; actor: string; tipo: string; tabla: string; que: string | null; campos: string[] | null; motivo: string | null; antes: Record<string, unknown> | null; despues: Record<string, unknown> | null }
const COSA: Record<string, string> = { gd_expedientes: 'el expediente', gd_documentos: 'un documento', gd_versiones: 'un archivo', gd_facturas: 'una factura', gd_factura_lineas: 'el detalle de una factura', gd_vinculos: 'un enlace', gd_observaciones: 'una observación', gd_requisitos: 'un documento pedido' };
const VERBO: Record<string, string> = { alta: 'Registró', cambio: 'Cambió', rectificacion: 'Rectificó', validacion: 'Validó', apertura: 'Abrió', repetido: 'Volvió a cargar', inconsistencia: 'Intentó enlazar', acceso_denegado: 'Intentó abrir', extraccion: 'Leyó' };
const CAMPO: Record<string, string> = {
  estado: 'estado', responsable_id: 'responsable', cliente_id: 'cliente', mercado: 'operación', pais: 'destino', titulo: 'nombre', vence: 'vencimiento', no_aplica: 'excepción', etapa: 'validación', estado_sin: 'estado ante el SIN',
  total: 'total', moneda: 'moneda', cuf: 'CUF', cuf_leido: 'CUF', numero: 'número', fecha_emision: 'fecha', respaldo_id: 'respaldo', sustituida_por: 'reemplazo', resolucion: 'resolución', activo: 'situación', vigencia: 'vigencia', vigente_desde: 'vigente desde', vigente_hasta: 'vigente hasta', productos: 'productos', modalidad: 'modalidad', comprador: 'comprador', mercaderia: 'mercadería',
};
/** Columnas de control que no dicen nada a quien lee el historial. */
const MUDAS = /^(revision|actualizado_en|motivo|clave|cuf_base|huella|diferencia_id|.*_por|.*_en|confirmacion|quitado_motivo|orden|obligatorio|area|vigencia_motivo|origen|momento|exento|aparte)$/;
/** Un mismo paso deja varias anotaciones: se muestra la que lo explica. Todas siguen guardadas. */
export function resumir(filas: Evento[]): Evento[] {
  const explica = new Set(filas.filter((x) => x.tabla === 'gd_facturas' && (x.tipo === 'rectificacion' || x.tipo === 'validacion')).map((x) => x.en));
  return filas.filter((x) => !(x.tipo === 'cambio' && (x.tabla === 'gd_facturas' && explica.has(x.en) || !(x.campos ?? []).some((c) => !MUDAS.test(c) || c === 'sustituida_por'))) && !(x.tipo === 'alta' && x.tabla === 'gd_documentos' && /^factura_sin/.test(x.que ?? '')));
}
/** «Cambió el expediente: responsable y estado». */
export function frase(e: Pick<Evento, 'tipo' | 'tabla' | 'que' | 'campos'>): string {
  const nombre = e.que ? `${COSA[e.tabla] ?? 'un registro'} (${e.que.replace(/^[a-z_]+/, (t) => TIPO_DOCUMENTO[t] ?? ENLACE[t] ?? t)})` : COSA[e.tabla] ?? 'un registro';
  const campos = [...new Set((e.campos ?? []).filter((c) => !MUDAS.test(c) || c === 'sustituida_por').map((c) => CAMPO[c] ?? c.replace(/_/g, ' ')))];
  return `${VERBO[e.tipo] ?? 'Registró'} ${nombre}${campos.length ? `: ${new Intl.ListFormat('es', { type: 'conjunction' }).format(campos)}` : ''}`;
}
/** Valores que cambiaron, para quien audita. Los identificadores internos no se muestran. */
export function cambios(e: Pick<Evento, 'antes' | 'despues'>): { campo: string; antes: string; despues: string }[] {
  const texto = (v: unknown) => (v === null || v === undefined || v === '' ? '—' : typeof v === 'boolean' ? (v ? 'sí' : 'no') : v === 'por_confirmar' ? 'por comprobar' : String(v).replace(/_/g, ' '));
  return Object.keys(e.despues ?? {}).filter((k) => e.antes && k in e.antes && !MUDAS.test(k) && !/_id$/.test(k) && k !== 'sustituida_por' && texto(e.antes[k]) !== texto(e.despues![k]))
    .map((k) => ({ campo: CAMPO[k] ?? k.replace(/_/g, ' '), antes: texto(e.antes![k]), despues: texto(e.despues![k]) }));
}

export const importe = (n: number | string | null | undefined, moneda?: string | null) => (n === null || n === undefined || n === '' ? '—'
  : `${moneda ? `${moneda} ` : ''}${Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`);
export const kilos = (n: number | string | null | undefined) => (n === null || n === undefined ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`);
/** «12.345,67», «12345.67» o «1,234.56» → 12345.67. null si está vacío; NaN si no es un número. `chico`: nunca llega a mil (tipo de cambio). */
export function numero(t: string | null | undefined, chico = false): number | null {
  const s = (t ?? '').trim().replace(/\s/g, '');
  if (!s) return null;
  const coma = s.lastIndexOf(','); const punto = s.lastIndexOf('.');
  // Un solo separador seguido de tres cifras es de miles («12.345»); si aparecen los dos, el último es el decimal.
  const solo = coma < 0 || punto < 0; const ultimo = Math.max(coma, punto);
  const miles = !chico && solo && ultimo >= 0 && /^[1-9]\d{0,2}([.,]\d{3})+$/.test(s);
  const limpio = ultimo < 0 || miles ? s.replace(/[.,]/g, '') : `${s.slice(0, ultimo).replace(/[.,]/g, '')}.${s.slice(ultimo + 1)}`;
  return /^\d+(\.\d+)?$/.test(limpio) ? Number(limpio) : NaN;
}
/** Un número para ponerlo en un campo: «11.915» se leería como once mil, así que lleva un cero más. */
export const enCampo = (n: number | string | null | undefined) => { const x = n === null || n === undefined ? '' : String(n); return /^[1-9]\d{0,2}\.\d{3}$/.test(x) ? `${x}0` : x; };
/** Se muestra dentro de la página; el resto se descarga. */
export const seVe = (mime: string) => mime === 'application/pdf' || mime.startsWith('image/');

/** Lo que halla la comparación con el reporte de ventas del SIN (gd_sin_comparar). */
export const HALLAZGO_SIN: Record<string, string> = {
  fuera_de_periodo: 'Es de otro período', fecha_ilegible: 'La fecha no se entiende', quincena_dudosa: 'El reporte y el CUF la ponen en quincenas distintas', cuf_ilegible: 'El CUF no se descifra', otro_emisor: 'El CUF es de otro emisor',
  falta_en_sistema: 'Está en el SIN y no aquí', falta_en_sin: 'Está aquí y no en el reporte', sin_cuf_en_sistema: 'Aquí no tiene CUF: no se puede buscar', duplicada_en_reporte: 'Repetida en el reporte', duplicada_en_sistema: 'Repetida aquí',
  provisional_en_sistema: 'Aquí sigue provisional', cuf_final_distinto: 'El final del CUF es distinto', cuf_incompleto: 'El CUF del reporte parece incompleto', fecha_distinta: 'Las fechas no coinciden', fecha_sin_comparar: 'Aquí falta la fecha', numero_distinto: 'Los números no coinciden', numero_sin_comparar: 'Falta el número',
  estado_por_revisar: 'Estado vacío o desconocido', estado_por_decidir: 'Contabilidad debe decidir por su estado', anulada_en_sin: 'Anulada en el SIN y no aquí', anulada_solo_en_sistema: 'Anulada aquí y no en el SIN',
  importe_distinto: 'El importe es distinto', importe_redondeo: 'Diferencia por redondeo', importe_sin_comparar: 'Falta el importe en bolivianos', cantidad_distinta: 'La cantidad es distinta', cantidad_sin_comparar: 'Faltan los kilos',
};
export const ESTADO_FISCAL: Record<string, string> = { V: 'Válida', A: 'Anulada', C: 'En contingencia', L: 'Libre consignación' };
/** Un mes («2026-08») y qué parte: el mes completo o una de sus quincenas. */
export function tramoDe(mes: string, parte: string): { desde: string; hasta: string } | null {
  if (!/^20\d{2}-(0[1-9]|1[0-2])$/.test(mes)) return null; const fin = new Date(Date.UTC(Number(mes.slice(0, 4)), Number(mes.slice(5)), 0)).toISOString().slice(0, 10);
  return parte === '1' ? { desde: `${mes}-01`, hasta: `${mes}-15` } : parte === '2' ? { desde: `${mes}-16`, hasta: fin } : { desde: `${mes}-01`, hasta: fin };
}

/** GD-03 Rev. 8: lo que Gerencia autoriza para convertir, clasificar y avisar. */
export const PARAMETRO: Record<string, string> = { unidad: 'Kilos de una unidad', clase: 'Qué es un producto o servicio', unidades: 'Unidades en que se factura un producto', precio: 'Precio habitual por tonelada', cantidad: 'Cantidad habitual por renglón', diferencia: 'Diferencia tolerada con pedido, empaque, despacho y pesaje' };
export const ESTADO_PARAMETRO: Record<string, { texto: string; tono: 'ok' | 'espera' | 'error' | 'neutral' }> = { propuesto: { texto: 'Por aprobar', tono: 'espera' }, aprobado: { texto: 'Aprobado', tono: 'ok' }, rechazado: { texto: 'Rechazado', tono: 'error' }, retirado: { texto: 'Retirado', tono: 'neutral' } };
