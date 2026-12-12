/** Flujo comercial (V0): nombres y formatos de las condiciones y documentos comerciales del pedido. */

export const TERMINOS_PAGO = [
  { id: 'anticipado', nombre: 'Anticipado (100 %)', tarjeta: 'Todo por adelantado', ayuda: '100 % antes de cargar' },
  { id: 'anticipo_y_saldo', nombre: 'Anticipo y saldo', tarjeta: 'Anticipo y saldo', ayuda: 'Una parte antes y el resto después' },
  { id: 'credito', nombre: 'Crédito', tarjeta: 'Crédito', ayuda: 'Todo a plazo' },
  { id: 'contra_documentos', nombre: 'Contra documentos', tarjeta: 'Contra documentos', ayuda: '100 % al recibir los documentos' },
  // F4 · La carta de crédito pasa de medio a forma de pago, con sus datos.
  { id: 'carta_credito', nombre: 'Carta de crédito', tarjeta: 'Carta de crédito', ayuda: 'Paga el banco del cliente' },
] as const;
export type TerminosPago = (typeof TERMINOS_PAGO)[number]['id'];

/** F4 · Carta de crédito a la vista o a días (cotizaciones.lc_plazo y condiciones_pedido.lc_plazo). */
export const LC_PLAZO = [
  { id: 'a_la_vista', nombre: 'A la vista' },
  { id: 'dias', nombre: 'A días' },
] as const;
export type LcPlazo = (typeof LC_PLAZO)[number]['id'];

/** F7 · Por dónde se hace el próximo seguimiento (cotizaciones.seguimiento_canal). */
export const CANALES_SEGUIMIENTO = [
  { id: 'whatsapp', nombre: 'WhatsApp' },
  { id: 'llamada', nombre: 'Llamada' },
  { id: 'correo', nombre: 'Correo' },
  { id: 'visita', nombre: 'Visita' },
] as const;
export type CanalSeguimiento = (typeof CANALES_SEGUIMIENTO)[number]['id'];

/** O2 · Desde cuándo corren los días del saldo (cotizaciones.saldo_desde). */
export const SALDO_DESDE = [
  { id: 'factura', nombre: 'Fecha de factura' },
  { id: 'documento_transporte', nombre: 'Fecha del B/L o documento de transporte' },
  { id: 'llegada_destino', nombre: 'Llegada a destino' },
] as const;
export type SaldoDesde = (typeof SALDO_DESDE)[number]['id'];

/** F3 · Cuándo se paga el anticipo (cotizaciones.anticipo_vence). */
export const ANTICIPO_VENCE = [
  { id: 'antes_despacho', nombre: 'Antes del despacho' },
  { id: 'dias_desde', nombre: 'A días hábiles' },
  { id: 'fecha', nombre: 'Fecha fija' },
] as const;
export type AnticipoVence = (typeof ANTICIPO_VENCE)[number]['id'];
/** F3 · Desde cuándo corre el plazo del anticipo. */
export const ANTICIPO_DESDE = [
  { id: 'firma_contrato', nombre: 'Firma del contrato', texto: 'desde la firma del contrato' },
  { id: 'emision_proforma', nombre: 'Emisión de la proforma', texto: 'desde la emisión de la proforma' },
] as const;
export type AnticipoDesde = (typeof ANTICIPO_DESDE)[number]['id'];

/** F3 · Monto de cada parte: anticipo redondeado a centavos y saldo = total − anticipo (suman exacto). */
export function partesPago(total: number, anticipoPct: number | null | undefined): { anticipo: number; saldo: number } {
  const anticipo = Math.round(total * Number(anticipoPct ?? 0)) / 100;
  return { anticipo, saldo: Math.round((total - anticipo) * 100) / 100 };
}

/** F3 · «en 5 días hábiles desde la firma del contrato», «antes del despacho», «hasta el 20/12/2026» (vacío = dato anterior). */
export function textoPlazoAnticipo(c: { anticipo_vence?: string | null; anticipo_plazo_dias?: number | null; anticipo_desde?: string | null; anticipo_fecha?: string | null }): string {
  switch (c.anticipo_vence) {
    case 'antes_despacho': return 'antes del despacho';
    case 'dias_desde': {
      const n = Number(c.anticipo_plazo_dias ?? 0);
      const desde = ANTICIPO_DESDE.find((x) => x.id === c.anticipo_desde)?.texto ?? '';
      return `en ${n} ${n === 1 ? 'día hábil' : 'días hábiles'}${desde ? ` ${desde}` : ''}`;
    }
    case 'fecha': {
      const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(c.anticipo_fecha ?? '');
      return m ? `hasta el ${m[3]}/${m[2]}/${m[1]}` : '';
    }
    default: return '';
  }
}

/** F1 · Cuándo se paga el saldo (cotizaciones.saldo_vence y condiciones_pedido.saldo_vence). */
export const SALDO_VENCE = [
  { id: 'antes_embarque', nombre: 'Antes de cargar' },
  { id: 'dias_desde', nombre: 'A días' },
  { id: 'contra_documentos', nombre: 'Contra documentos' },
  { id: 'fecha', nombre: 'Fecha fija' },
] as const;
export type SaldoVence = (typeof SALDO_VENCE)[number]['id'];

/** F1 · Opciones que admite cada término: con crédito no hay «antes de cargar» ni «contra documentos». */
export function opcionesSaldoVence(terminos: string): readonly { id: SaldoVence; nombre: string }[] {
  if (terminos === 'credito') return SALDO_VENCE.filter((o) => o.id === 'dias_desde' || o.id === 'fecha');
  if (terminos === 'anticipo_y_saldo') return SALDO_VENCE;
  return [];
}

/**
 * F1 · Cuándo se paga el saldo, también para datos guardados antes de F1 (saldo_vence vacío):
 * se lee por los días, como siempre (0 → antes de cargar; más de 0 → a días).
 */
export function saldoVence(c: { terminos_pago: string; saldo_dias?: number | null; saldo_vence?: string | null }): SaldoVence | null {
  if (c.terminos_pago !== 'anticipo_y_saldo' && c.terminos_pago !== 'credito') return null;
  if (c.saldo_vence && SALDO_VENCE.some((o) => o.id === c.saldo_vence)) return c.saldo_vence as SaldoVence;
  if (c.terminos_pago === 'anticipo_y_saldo' && Number(c.saldo_dias ?? 0) === 0) return 'antes_embarque';
  return 'dias_desde';
}

/** «23/12/2026» a partir de «2026-12-23» (sin cambio de zona horaria). */
export function fechaCorta(iso: string | null | undefined): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(iso ?? '');
  return m ? `${m[3]}/${m[2]}/${m[1]}` : '';
}

/** F2 · Cómo recibe el cliente los documentos (cotizaciones.documentos_modo y condiciones_pedido.documentos_modo). */
export const DOCUMENTOS_MODO = [
  { id: 'copias_electronicas', nombre: 'Copias electrónicas', texto: 'contra entrega de copias electrónicas de los documentos de embarque' },
  { id: 'originales_banco', nombre: 'Originales por banco', texto: 'contra entrega de los documentos originales por vía bancaria' },
  { id: 'originales_courier', nombre: 'Originales por courier', texto: 'contra entrega de los documentos originales por courier' },
] as const;
export type DocumentosModo = (typeof DOCUMENTOS_MODO)[number]['id'];

/** F2 · «contra entrega de copias electrónicas de los documentos de embarque» (vacío si no se indicó). */
export function textoDocumentosModo(modo: string | null | undefined): string {
  return DOCUMENTOS_MODO.find((m) => m.id === modo)?.texto ?? '';
}

/** F2 · Se pregunta con términos que tienen saldo o pago contra documentos; es obligatorio contra documentos. */
export const pideDocumentosModo = (terminos: string) => terminos === 'anticipo_y_saldo' || terminos === 'credito' || terminos === 'contra_documentos';

/** O2 · ¿Hay saldo con días que contar? (anticipo y saldo con días > 0, o crédito). */
export function saldoConDias(terminos: string, saldoDias: number | null | undefined): boolean {
  return terminos === 'credito' || (terminos === 'anticipo_y_saldo' && (saldoDias ?? 0) > 0);
}

/** O2 · «desde la fecha del B/L»; en reglas no marítimas, «desde la fecha del documento de transporte». */
export function textoSaldoDesde(desde: string | null | undefined, maritima: boolean): string {
  switch (desde) {
    case 'factura': return 'desde la fecha de factura';
    case 'documento_transporte': return maritima ? 'desde la fecha del B/L' : 'desde la fecha del documento de transporte';
    case 'llegada_destino': return 'desde la llegada a destino';
    default: return '';
  }
}

export const MEDIOS_PAGO_COMERCIAL = [
  { id: 'transferencia', nombre: 'Transferencia bancaria' },
  { id: 'carta_credito', nombre: 'Carta de crédito' },
  { id: 'cheque', nombre: 'Cheque' },
  { id: 'efectivo', nombre: 'Efectivo' },
  { id: 'otro', nombre: 'Otro' },
] as const;

export const SEGUROS = [
  { id: 'comprador', nombre: 'Por cuenta del comprador' },
  { id: 'vendedor', nombre: 'Por cuenta del vendedor' },
  { id: 'no_aplica', nombre: 'No aplica' },
] as const;

export const TIPOS_DOCUMENTO_COMERCIAL = [
  { id: 'proforma', nombre: 'Proforma' },
  { id: 'contrato', nombre: 'Contrato' },
  { id: 'orden_compra', nombre: 'Orden de compra' },
  { id: 'aceptacion', nombre: 'Aceptación del cliente' },
  { id: 'anticipo', nombre: 'Comprobante de anticipo' },
  { id: 'otro', nombre: 'Otro documento' },
] as const;
export type TipoDocumentoComercial = (typeof TIPOS_DOCUMENTO_COMERCIAL)[number]['id'];
/** W4a · copia fija del PDF de la proforma que genera el sistema al emitir (no se sube a mano ni vale como constancia). */
export const TIPO_PROFORMA_EMITIDA = 'proforma_emitida';

export interface CondicionesPedido {
  precio_t: number;
  moneda: 'USD' | 'BOB';
  tipo_cambio: number | null;
  terminos_pago: TerminosPago;
  anticipo_pct: number | null;
  saldo_dias: number | null;
  /** F3 · Plazo, punto de partida y medio de cada parte (vacío = dato anterior). */
  anticipo_vence?: AnticipoVence | null;
  anticipo_plazo_dias?: number | null;
  anticipo_desde?: AnticipoDesde | null;
  anticipo_fecha?: string | null;
  anticipo_medio?: string | null;
  saldo_medio?: string | null;
  /** F1 · vacío en datos anteriores: se lee por saldo_dias. */
  saldo_vence?: SaldoVence | null;
  saldo_desde?: SaldoDesde | null;
  saldo_fecha?: string | null;
  /** F2 · Cómo recibe el cliente los documentos (vacío = sin indicar). */
  documentos_modo?: DocumentosModo | null;
  /** F4 · Carta de crédito: a la vista o a días, bancos y fecha límite para abrirla. */
  lc_plazo?: LcPlazo | null;
  lc_dias?: number | null;
  lc_banco_emisor?: string | null;
  lc_banco_confirmador?: string | null;
  lc_apertura_hasta?: string | null;
  medio_pago: string;
  seguro: string;
  tolerancia_pct: number | null;
  nota: string | null;
  actualizado_en: string;
}

export interface DocumentoComercial {
  id: string;
  tipo: TipoDocumentoComercial | typeof TIPO_PROFORMA_EMITIDA;
  descripcion: string | null;
  sha256: string;
  bytes: number;
  mime: string;
  subido_en: string;
  subido_por: string | null;
  anulado_en: string | null;
  motivo_anulacion: string | null;
}

const nombreDe = (lista: readonly { id: string; nombre: string }[], id: string | null | undefined) =>
  lista.find((x) => x.id === id)?.nombre ?? id ?? '—';
export const nombreTerminos = (id: string) => nombreDe(TERMINOS_PAGO, id);
export const nombreMedio = (id: string) => nombreDe(MEDIOS_PAGO_COMERCIAL, id);
export const nombreSeguro = (id: string) => nombreDe(SEGUROS, id);
export const nombreTipoDocumento = (id: string) => (id === TIPO_PROFORMA_EMITIDA ? 'Proforma emitida (PDF)' : nombreDe(TIPOS_DOCUMENTO_COMERCIAL, id));
export const esTipoDocumento = (v: string | null): v is TipoDocumentoComercial => TIPOS_DOCUMENTO_COMERCIAL.some((t) => t.id === v);

/** «USD 11.455» o «Bs 135.169,00» con separadores bolivianos. */
export function dinero(monto: number, moneda: 'USD' | 'BOB', decimales = 0): string {
  const n = monto.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales });
  return `${moneda === 'USD' ? 'USD' : 'Bs'} ${n}`;
}

/** Texto corto de la forma de pago: «Anticipado (100 %)», «30 % anticipo · saldo a 15 días». */
export function textoPago(c: Pick<CondicionesPedido, 'terminos_pago' | 'anticipo_pct' | 'saldo_dias'> & {
  lc_plazo?: string | null; lc_dias?: number | null;
  saldo_desde?: string | null; saldo_vence?: string | null; saldo_fecha?: string | null; maritima?: boolean;
}): { principal: string; detalle: string | null } {
  const desde = textoSaldoDesde(c.saldo_desde, !!c.maritima);
  const conDesde = desde ? ` ${desde}` : '';
  const vence = saldoVence(c);
  switch (c.terminos_pago) {
    case 'anticipado':
      return { principal: 'Anticipado', detalle: '100 % antes del despacho' };
    case 'anticipo_y_saldo': {
      const detalle =
        vence === 'antes_embarque' ? 'Saldo antes de cada embarque'
        : vence === 'contra_documentos' ? 'Saldo contra documentos'
        : vence === 'fecha' ? `Saldo el ${fechaCorta(c.saldo_fecha)}`
        : `Saldo a ${c.saldo_dias} días${conDesde}`;
      return { principal: `${Number(c.anticipo_pct ?? 0).toLocaleString('es-BO')} % anticipo`, detalle };
    }
    case 'credito':
      return { principal: 'Crédito', detalle: vence === 'fecha' ? `Hasta el ${fechaCorta(c.saldo_fecha)}` : `A ${c.saldo_dias} días${conDesde}` };
    case 'carta_credito':
      return { principal: 'Carta de crédito', detalle: c.lc_plazo === 'dias' && c.lc_dias ? `A ${c.lc_dias} días` : c.lc_plazo === 'a_la_vista' ? 'A la vista' : null };
    default:
      return { principal: 'Contra documentos', detalle: null };
  }
}

/** F5 · Datos que necesita el texto de pago (cotización o condiciones del pedido). */
export type DatosPago = Pick<CondicionesPedido, 'terminos_pago' | 'anticipo_pct' | 'saldo_dias' | 'medio_pago'> & Partial<Pick<CondicionesPedido,
  'saldo_vence' | 'saldo_desde' | 'saldo_fecha' | 'documentos_modo' | 'anticipo_vence' | 'anticipo_plazo_dias' | 'anticipo_desde' | 'anticipo_fecha'
  | 'anticipo_medio' | 'saldo_medio' | 'lc_plazo' | 'lc_dias' | 'lc_banco_emisor' | 'lc_banco_confirmador' | 'lc_apertura_hasta'>>;

/** «por transferencia bancaria», «con carta de crédito», «en efectivo». */
function porMedio(medio: string | null | undefined): string {
  switch (medio) {
    case 'transferencia': return 'por transferencia bancaria';
    case 'carta_credito': return 'con carta de crédito';
    case 'cheque': return 'con cheque';
    case 'efectivo': return 'en efectivo';
    case 'otro': case null: case undefined: case '': return '';
    default: return `por ${nombreMedio(medio).toLowerCase()}`;
  }
}
const pctTexto = (n: number) => `${n.toLocaleString('es-BO', { maximumFractionDigits: 2 })} %`;
/** Une las partes con coma y cierra con punto: «40 % de anticipo (USD 9.476,00) por transferencia bancaria, antes del despacho.» */
const frase = (...partes: (string | null | undefined | false)[]) => {
  const t = partes.filter(Boolean).join(', ').replace(/ ,/g, ',');
  return t ? `${t.charAt(0).toUpperCase()}${t.slice(1)}.` : '';
};

/** F5 · Cuándo vence el saldo, en palabras («a 30 días desde la fecha del B/L», «contra entrega de copias electrónicas…»). */
function cuandoSaldo(c: DatosPago, maritima: boolean): string {
  switch (saldoVence(c)) {
    case 'antes_embarque': return 'antes de cada embarque';
    case 'contra_documentos': return textoDocumentosModo(c.documentos_modo) || 'contra entrega de los documentos de embarque';
    case 'fecha': return `hasta el ${fechaCorta(c.saldo_fecha)}`;
    case 'dias_desde': {
      const desde = textoSaldoDesde(c.saldo_desde, maritima);
      return `a ${c.saldo_dias} días${desde ? ` ${desde}` : ''}`;
    }
    default: return '';
  }
}

/**
 * F5 · Texto único de las condiciones de pago: lo usan el formulario, la proforma (PDF e imprimible), el contrato y
 * el mensaje de WhatsApp. Con «Anticipo y saldo» da dos partes (Anticipo y Saldo); con los demás términos, una sola.
 * Ejemplo 144/26: «40 % de anticipo (USD 9.476,00) por transferencia bancaria, antes del despacho. Saldo 60 %
 * (USD 14.214,00) por transferencia bancaria, contra entrega de copias electrónicas de los documentos de embarque.»
 * Los datos anteriores a F1–F3 (sin plazo del anticipo, sin «cuándo paga el saldo») dan el mismo contenido de siempre.
 */
export function condicionesPago(c: DatosPago, o: { total?: number | null; moneda?: 'USD' | 'BOB'; maritima?: boolean } = {}): {
  partes: { titulo: string; texto: string }[]; texto: string;
} {
  const moneda = o.moneda ?? 'USD';
  const monto = (n: number) => (o.total != null && o.total > 0 ? `(${dinero(n, moneda, 2)})` : '');
  const maritima = !!o.maritima;
  const total = o.total ?? 0;
  let partes: { titulo: string; texto: string }[];
  switch (c.terminos_pago) {
    case 'anticipado':
      partes = [{ titulo: 'Términos de pago', texto: frase(`100 % anticipado ${monto(total)}`.trim() + (porMedio(c.medio_pago) ? ` ${porMedio(c.medio_pago)}` : ''), 'antes del despacho') }];
      break;
    case 'anticipo_y_saldo': {
      const pct = Number(c.anticipo_pct ?? 0);
      const { anticipo, saldo } = partesPago(total, pct);
      const medioA = porMedio(c.anticipo_medio || c.medio_pago);
      const medioS = porMedio(c.saldo_medio || c.medio_pago);
      partes = [
        { titulo: 'Anticipo', texto: frase([`${pctTexto(pct)} de anticipo`, monto(anticipo), medioA].filter(Boolean).join(' '), textoPlazoAnticipo(c)) },
        { titulo: 'Saldo', texto: frase([`Saldo ${pctTexto(Math.round((100 - pct) * 100) / 100)}`, monto(saldo), medioS].filter(Boolean).join(' '), cuandoSaldo(c, maritima)) },
      ];
      break;
    }
    case 'credito':
      partes = [{ titulo: 'Términos de pago', texto: frase(['Crédito', monto(total), porMedio(c.medio_pago)].filter(Boolean).join(' '), cuandoSaldo(c, maritima)) }];
      break;
    case 'carta_credito': {
      // F4 · «100 % (USD 23.690,00) con carta de crédito a la vista, emitida por …, confirmada por …. El comprador abre la carta hasta el …»
      const plazo = c.lc_plazo === 'dias' && c.lc_dias ? `a ${c.lc_dias} días desde la presentación de los documentos` : c.lc_plazo === 'a_la_vista' ? 'a la vista' : '';
      const emisor = (c.lc_banco_emisor ?? '').trim();
      const confirmador = (c.lc_banco_confirmador ?? '').trim();
      const apertura = fechaCorta(c.lc_apertura_hasta);
      partes = [{ titulo: 'Términos de pago', texto: [
        frase(['100 %', monto(total), 'con carta de crédito', plazo].filter(Boolean).join(' '), emisor && `emitida por ${emisor}`, confirmador && `confirmada por ${confirmador}`),
        apertura ? `El comprador abre la carta de crédito hasta el ${apertura}.` : '',
      ].filter(Boolean).join(' ') }];
      break;
    }
    default:
      partes = [{ titulo: 'Términos de pago', texto: frase(['100 %', monto(total), porMedio(c.medio_pago)].filter(Boolean).join(' '), textoDocumentosModo(c.documentos_modo) || 'contra entrega de los documentos de embarque') }];
  }
  return { partes, texto: partes.map((p) => p.texto).join(' ') };
}

/**
 * F8 · Calendario de cobro del resumen: cada parte con su monto y cuándo vence, en palabras (mismo criterio que
 * condicionesPago y las cuotas de cobranza). Sin total, los montos van en 0.
 */
export function calendarioCobro(c: DatosPago, o: { total?: number | null; maritima?: boolean } = {}): { titulo: string; monto: number; cuando: string }[] {
  const total = o.total ?? 0;
  const maritima = !!o.maritima;
  switch (c.terminos_pago) {
    case 'anticipado': return [{ titulo: 'Todo 100 %', monto: total, cuando: 'antes del despacho' }];
    case 'anticipo_y_saldo': {
      const pct = Number(c.anticipo_pct ?? 0);
      const { anticipo, saldo } = partesPago(total, pct);
      return [
        { titulo: `Anticipo ${pctTexto(pct)}`, monto: anticipo, cuando: textoPlazoAnticipo(c) || 'falta el plazo' },
        { titulo: `Saldo ${pctTexto(Math.round((100 - pct) * 100) / 100)}`, monto: saldo, cuando: cuandoSaldo(c, maritima) || 'falta cuándo' },
      ];
    }
    case 'credito': return [{ titulo: 'Crédito 100 %', monto: total, cuando: cuandoSaldo(c, maritima) || 'falta el plazo' }];
    case 'carta_credito': return [{
      titulo: 'Carta de crédito 100 %', monto: total,
      cuando: c.lc_plazo === 'dias' && c.lc_dias ? `${c.lc_dias} días desde la presentación de documentos al banco`
        : c.lc_plazo === 'a_la_vista' ? 'al presentar los documentos al banco' : 'falta el plazo',
    }];
    default: return [{ titulo: 'Todo 100 %', monto: total, cuando: textoDocumentosModo(c.documentos_modo) || 'contra entrega de los documentos de embarque' }];
  }
}

/** F7 · Seguimiento sugerido al enviar: el siguiente día hábil a las 10:00 («2026-12-14T10:00», para datetime-local). */
export function seguimientoSugerido(hoy: string, feriados: Iterable<string> = []): string {
  const libres = new Set(feriados);
  const d = new Date(`${hoy}T12:00:00Z`);
  do d.setUTCDate(d.getUTCDate() + 1);
  while (d.getUTCDay() === 0 || d.getUTCDay() === 6 || libres.has(d.toISOString().slice(0, 10)));
  return `${d.toISOString().slice(0, 10)}T10:00`;
}

/** «1,2 MB», «340 KB». */
export function tamanoArchivo(bytes: number): string {
  return bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toLocaleString('es-BO', { maximumFractionDigits: 1 })} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;
}
