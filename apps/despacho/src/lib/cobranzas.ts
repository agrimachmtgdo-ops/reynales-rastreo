/**
 * Cobranzas C1b: cálculos puros del estado de cuenta (sin base de datos), para poder probarlos.
 * Las cuotas vienen de cuotas_cxc (cargos desde el pedido confirmado o saldos iniciales) y los abonos
 * de cxc_abonos con sus aplicaciones. Los montos de cada movimiento van en la moneda de la cuota.
 */
import { centavos } from './centavos.ts';

export type Moneda = 'USD' | 'BOB';
export type EstadoCuota = 'pagada' | 'por_confirmar' | 'sin_vencimiento' | 'vencida' | 'por_vencer';
export type EstadoAbono = 'declarado' | 'confirmado' | 'rechazado' | 'anulado';
export type Semaforo = 'sin_cuotas' | 'vencido' | 'pendiente' | 'por_confirmar' | 'al_dia';

export interface CuotaCxc {
  id: string; cliente_id: string; pedido_id: string | null; pedido_codigo: string | null; numero: number;
  origen: 'pedido' | 'saldo_inicial'; toneladas: number | null; precio_t: number | null; moneda: Moneda;
  monto: number; ajustes: number; pagado: number; pagado_confirmado: number; saldo: number; saldo_confirmado?: number;
  termino: string; vence_regla: string; vence_dias: number | null; vence_hecho: string | null; vence_el: string | null;
  factura_numero: string | null; factura_fecha: string | null; nota: string | null;
  estado: EstadoCuota; dias_vencida: number | null;
  /** Fecha de alta de la cuota (AAAA-MM-DD): fecha del cargo mientras no haya factura. */
  creado_el?: string | null;
}

export interface AbonoCxc {
  id: string; cliente_id: string; cuenta_id: string | null; fecha_valor: string; moneda: Moneda; monto: number;
  tipo_cambio: number; medio: string; numero_operacion: string | null; banco_origen: string | null; ordenante: string | null;
  glosa: string | null; comprobante_ruta: string | null; origen: string; estado: EstadoAbono;
  registrado_en: string; anulado_motivo: string | null;
  /** R4 · motivo del rechazo de Tesorería y monto avisado cuando entró otro monto al banco. */
  rechazado_motivo?: string | null; monto_declarado?: number | null;
}

export interface AplicacionCxc { id?: string; abono_id: string; cuota_id: string; monto: number }

export interface AjusteCxc {
  id: string; cliente_id: string; cuota_id: string; tipo: 'credito' | 'debito'; monto: number; motivo: string;
  estado: 'propuesto' | 'aprobado' | 'rechazado'; propuesto_en: string; resuelto_en: string | null;
  /** E4a · nota de crédito (documento) que originó el ajuste; se aprueba en Facturas. */
  documento_id?: string | null;
}

export const TERMINOS: Record<string, string> = {
  anticipado: 'Anticipado', anticipo: 'Anticipo', saldo: 'Saldo', credito: 'Crédito', contra_entrega: 'Contra entrega',
  contra_documentos: 'Contra documentos', otro: 'Otro',
};

export const MEDIOS_ABONO = [
  { id: 'transferencia', nombre: 'Transferencia' },
  { id: 'deposito', nombre: 'Depósito en ventanilla' },
  { id: 'cheque', nombre: 'Cheque' },
  { id: 'efectivo', nombre: 'Efectivo' },
  { id: 'otro', nombre: 'Otro' },
] as const;

export const ESTADO_ABONO: Record<EstadoAbono, string> = {
  declarado: 'Por confirmar', confirmado: 'Confirmado en banco', rechazado: 'Rechazado (no está en el banco)', anulado: 'Anulado',
};

/**
 * K1 · ¿La cuota ya se le puede cobrar al cliente? Sí si tiene factura, si es un anticipo (se paga antes de cargar),
 * si viene de antes del sistema o si ya recibió algún pago. Lo demás es «por facturar»: parte de un pedido confirmado
 * que aún no se facturó; no suma a la deuda ni sale en el estado de cuenta del cliente.
 */
export function esExigible(q: Pick<CuotaCxc, 'factura_fecha' | 'termino' | 'origen' | 'pagado'>): boolean {
  return !!q.factura_fecha || q.termino === 'anticipado' || q.termino === 'anticipo' || q.origen === 'saldo_inicial' || q.pagado > 0;
}

/** Un abono rechazado o anulado no cuenta en ningún cálculo. */
export const abonoVigente = (b: Pick<AbonoCxc, 'estado'>) => b.estado === 'declarado' || b.estado === 'confirmado';

/** Nombre corto de la moneda para títulos y columnas. */
export const nombreMoneda = (m: Moneda) => (m === 'USD' ? 'USD' : 'Bs');

export const SEMAFORO: Record<Semaforo, { texto: string; clase: string }> = {
  al_dia: { texto: 'Pago al día', clase: 'semaforo-pago ok' },
  pendiente: { texto: 'Pago pendiente', clase: 'semaforo-pago pendiente' },
  por_confirmar: { texto: 'Pago por confirmar', clase: 'semaforo-pago confirmar' },
  vencido: { texto: 'Pago vencido', clase: 'semaforo-pago vencido' },
  sin_cuotas: { texto: 'Sin cuotas de cobro', clase: 'semaforo-pago sin' },
};

const redondear = (n: number) => Math.round(n * 100) / 100;

/** «USD 32.220,00» o «Bs 1.200,50». */
export function monto(n: number, moneda: Moneda, decimales = 2): string {
  const t = n.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales });
  return `${moneda === 'USD' ? 'USD' : 'Bs'} ${t}`;
}

/** Solo la cifra, con 2 decimales (columnas de la tabla). */
export const cifra = (n: number, decimales = 2) => n.toLocaleString('es-BO', { minimumFractionDigits: decimales, maximumFractionDigits: decimales });

/** Días entre dos fechas AAAA-MM-DD (b − a). */
export function diasEntre(a: string, b: string): number {
  return Math.round((Date.parse(`${b.slice(0, 10)}T12:00:00Z`) - Date.parse(`${a.slice(0, 10)}T12:00:00Z`)) / 86_400_000);
}

/** Monto convertido entre monedas con el tipo de cambio (Bs por USD). */
export function convertir(n: number, de: Moneda, a: Moneda, tc: number): number {
  if (de === a) return n;
  return redondear(de === 'USD' ? n * tc : n / tc);
}

/** Conversión sin redondear: lo que una aplicación descuenta del abono (igual que el servidor). */
export function consumo(n: number, de: Moneda, a: Moneda, tc: number): number {
  if (de === a) return n;
  return de === 'USD' ? n * tc : n / tc;
}

/** Nombre de la cuota: «Factura 70 · cuota 2 de PED-V9PR3W» o «Saldo inicial · factura 136/26». */
export function nombreCuota(q: Pick<CuotaCxc, 'factura_numero' | 'numero' | 'pedido_codigo' | 'origen'>): string {
  const fac = q.factura_numero ? `Factura ${q.factura_numero}` : null;
  if (q.origen === 'saldo_inicial' && !q.pedido_codigo) return ['Saldo inicial', fac?.toLowerCase()].filter(Boolean).join(' · ');
  return [fac, `cuota ${q.numero}${q.pedido_codigo ? ` de ${q.pedido_codigo}` : ''}`].filter(Boolean).join(' · ').replace(/^cuota/, 'Cuota');
}

/** Cómo vence la cuota, en palabras. */
export function textoVencimiento(q: Pick<CuotaCxc, 'vence_regla' | 'vence_dias' | 'vence_hecho' | 'vence_el' | 'factura_fecha'>, formato: (f: string) => string): string {
  const el = q.vence_el ? `vence ${formato(q.vence_el)}` : null;
  switch (q.vence_regla) {
    case 'al_confirmar': return el ?? 'al confirmar el pedido';
    case 'dias_factura':
      return q.factura_fecha ? `${q.vence_dias} días desde la factura · ${el}` : `${q.vence_dias} días desde la factura · sin factura aún no vence`;
    case 'hecho': return [q.vence_hecho, el ?? 'sin fecha aún'].filter(Boolean).join(' · ');
    default: return el ?? 'sin fecha';
  }
}

/** Etiqueta del estado de la cuota respecto de hoy. */
export function estadoCuota(q: Pick<CuotaCxc, 'estado' | 'vence_el' | 'dias_vencida'>, hoy: string): { texto: string; tono: 'ok' | 'aviso' | 'alerta' | 'neutro' } {
  if (q.estado === 'pagada') return { texto: 'Pagada', tono: 'ok' };
  if (q.estado === 'por_confirmar') return { texto: 'Pagada · por confirmar en banco', tono: 'aviso' };
  if (q.estado === 'sin_vencimiento') return { texto: 'Sin vencimiento aún', tono: 'neutro' };
  if (q.estado === 'vencida') return { texto: `Vencida hace ${q.dias_vencida ?? diasEntre(q.vence_el!, hoy)} d`, tono: 'alerta' };
  const d = q.vence_el ? diasEntre(hoy, q.vence_el) : null;
  if (d === 0) return { texto: 'Vence hoy', tono: 'aviso' };
  if (d != null && d <= 7) return { texto: `Vence en ${d} día${d === 1 ? '' : 's'}`, tono: 'aviso' };
  return { texto: 'Por vencer', tono: 'neutro' };
}

export interface Resumen {
  moneda: Moneda; saldo: number; vencido: number; proximo7: number; aFavor: number; declarado: number;
  proximaCuota: CuotaCxc | null; antiguedad: { porVencer: number; d1a30: number; d31a60: number; d61a90: number; mas90: number };
}

/** Disponible (no aplicado) de cada abono, en la moneda del abono. */
export function disponibleAbonos(abonos: AbonoCxc[], aplicaciones: AplicacionCxc[], cuotas: Pick<CuotaCxc, 'id' | 'moneda'>[]): Map<string, number> {
  const monedaCuota = new Map(cuotas.map((q) => [q.id, q.moneda]));
  const r = new Map<string, number>();
  for (const b of abonos) {
    if (!abonoVigente(b)) continue;
    const aplicado = aplicaciones.filter((a) => a.abono_id === b.id)
      .reduce((s, a) => s + consumo(a.monto, monedaCuota.get(a.cuota_id) ?? b.moneda, b.moneda, b.tipo_cambio), 0);
    r.set(b.id, Math.max(redondear(b.monto - aplicado), 0));
  }
  return r;
}

/** Cifras de la cabecera y antigüedad del saldo, en la moneda principal del cliente. */
export function resumenCliente(cuotas: CuotaCxc[], abonos: AbonoCxc[], aplicaciones: AplicacionCxc[], hoy: string): Resumen {
  const conteo = new Map<Moneda, number>();
  for (const q of cuotas) conteo.set(q.moneda, (conteo.get(q.moneda) ?? 0) + 1);
  const moneda: Moneda = (conteo.get('BOB') ?? 0) > (conteo.get('USD') ?? 0) ? 'BOB' : 'USD';
  const propias = cuotas.filter((q) => q.moneda === moneda && q.saldo > 0);
  const ant = { porVencer: 0, d1a30: 0, d31a60: 0, d61a90: 0, mas90: 0 };
  let vencido = 0, proximo7 = 0;
  for (const q of propias) {
    if (q.estado === 'vencida') {
      vencido += q.saldo;
      const d = q.dias_vencida ?? (q.vence_el ? diasEntre(q.vence_el, hoy) : 0);
      if (d <= 30) ant.d1a30 += q.saldo; else if (d <= 60) ant.d31a60 += q.saldo; else if (d <= 90) ant.d61a90 += q.saldo; else ant.mas90 += q.saldo;
    } else {
      ant.porVencer += q.saldo;
      if (q.vence_el && diasEntre(hoy, q.vence_el) <= 7) proximo7 += q.saldo;
    }
  }
  const disp = disponibleAbonos(abonos, aplicaciones, cuotas);
  const aFavor = abonos.filter(abonoVigente)
    .reduce((s, b) => s + convertir(disp.get(b.id) ?? 0, b.moneda, moneda, b.tipo_cambio), 0);
  const declarado = abonos.filter((b) => b.estado === 'declarado').reduce((s, b) => s + convertir(b.monto, b.moneda, moneda, b.tipo_cambio), 0);
  const proximaCuota = [...propias].filter((q) => q.vence_el).sort((a, b) => a.vence_el!.localeCompare(b.vence_el!))[0] ?? null;
  return {
    moneda, saldo: redondear(propias.reduce((s, q) => s + q.saldo, 0)), vencido: redondear(vencido), proximo7: redondear(proximo7),
    aFavor: redondear(aFavor), declarado: redondear(declarado), proximaCuota,
    antiguedad: {
      porVencer: redondear(ant.porVencer), d1a30: redondear(ant.d1a30), d31a60: redondear(ant.d31a60), d61a90: redondear(ant.d61a90), mas90: redondear(ant.mas90),
    },
  };
}

export interface Movimiento {
  fecha: string; tipo: 'cargo' | 'abono' | 'ajuste'; titulo: string; detalle: string;
  cargo: number; abono: number; saldo: number; estado: string; tono: 'ok' | 'aviso' | 'alerta' | 'neutro';
  id: string;
}

/**
 * Movimientos del estado de cuenta en la moneda indicada, en orden de fecha, con saldo corrido.
 * Cargo = cuota (fecha de la factura, o de alta si aún no hay factura). Abono = lo aplicado a cuotas
 * más lo que quedó a cuenta, convertido a la moneda de la cuenta. Ajuste aprobado: crédito baja, débito sube.
 */
export function movimientos(
  moneda: Moneda, cuotas: CuotaCxc[], abonos: AbonoCxc[], ajustes: AjusteCxc[], hoy: string,
  extras: { fechaCuota?: (q: CuotaCxc) => string; etiquetaAbono?: (b: AbonoCxc) => string; formato: (f: string) => string },
): Movimiento[] {
  const lista: Omit<Movimiento, 'saldo'>[] = [];
  const delaMoneda = cuotas.filter((q) => q.moneda === moneda);
  const cuotaPorId = new Map(cuotas.map((q) => [q.id, q]));
  for (const q of delaMoneda) {
    const e = estadoCuota(q, hoy);
    const base = q.toneladas && q.precio_t ? `${q.toneladas.toLocaleString('es-BO')} t × ${monto(q.precio_t, q.moneda, 0)} · ` : '';
    lista.push({
      id: q.id, fecha: q.factura_fecha ?? extras.fechaCuota?.(q) ?? hoy, tipo: 'cargo', titulo: nombreCuota(q),
      detalle: `${base}${TERMINOS[q.termino] ?? q.termino} · ${textoVencimiento(q, extras.formato)}`,
      cargo: q.monto, abono: 0, estado: e.texto, tono: e.tono,
    });
  }
  for (const j of ajustes) {
    const q = cuotaPorId.get(j.cuota_id);
    if (j.estado !== 'aprobado' || !q || q.moneda !== moneda) continue;
    lista.push({
      id: j.id, fecha: (j.resuelto_en ?? j.propuesto_en).slice(0, 10), tipo: 'ajuste',
      titulo: `${j.tipo === 'credito' ? 'Nota de crédito' : 'Nota de débito'} · ${nombreCuota(q)}`, detalle: j.motivo,
      cargo: j.tipo === 'debito' ? j.monto : 0, abono: j.tipo === 'credito' ? j.monto : 0, estado: 'Aprobada', tono: 'neutro',
    });
  }
  for (const b of abonos) {
    if (!abonoVigente(b)) continue;
    const m = convertir(b.monto, b.moneda, moneda, b.tipo_cambio);
    if (b.moneda !== moneda && !delaMoneda.length) continue;
    lista.push({
      id: b.id, fecha: b.fecha_valor, tipo: 'abono', titulo: extras.etiquetaAbono?.(b) ?? 'Abono',
      detalle: [b.moneda !== moneda ? `${monto(b.monto, b.moneda)} al T/C ${b.tipo_cambio.toLocaleString('es-BO')}` : null, b.glosa].filter(Boolean).join(' · ') || ' ',
      cargo: 0, abono: m, estado: ESTADO_ABONO[b.estado], tono: b.estado === 'confirmado' ? 'ok' : 'aviso',
    });
  }
  const orden = { cargo: 0, ajuste: 1, abono: 2 } as const;
  lista.sort((a, b) => a.fecha.localeCompare(b.fecha) || orden[a.tipo] - orden[b.tipo]);
  let saldo = 0;
  return lista.map((m) => {
    saldo = redondear(saldo + m.cargo - m.abono);
    return { ...m, saldo };
  });
}

/**
 * Sugerencia de aplicación de un abono: primero la cuota vencida más antigua, luego la más próxima a vencer
 * y al final las sin vencimiento (FIFO). Devuelve lo aplicado por cuota en la moneda de la cuota.
 */
export function sugerirAplicacion(
  montoAbono: number, monedaAbono: Moneda, tc: number, cuotas: Pick<CuotaCxc, 'id' | 'saldo' | 'moneda' | 'vence_el' | 'numero'>[],
): { cuota_id: string; monto: number }[] {
  const abiertas = cuotas.filter((q) => q.saldo > 0).sort((a, b) =>
    (a.vence_el ?? '9999').localeCompare(b.vence_el ?? '9999') || a.numero - b.numero);
  let resto = montoAbono;
  const r: { cuota_id: string; monto: number }[] = [];
  for (const q of abiertas) {
    if (resto <= 0.004) break;
    const enCuota = convertir(resto, monedaAbono, q.moneda, tc);
    const m = redondear(Math.min(enCuota, q.saldo));
    if (m <= 0) continue;
    r.push({ cuota_id: q.id, monto: m });
    resto = redondear(resto - convertir(m, q.moneda, monedaAbono, tc));
  }
  return r;
}

/** Resumen de cartera por cliente (pestaña Cartera). */
export interface FilaCartera {
  cliente_id: string; moneda: Moneda; saldo: number; vencido: number; proximo7: number; cuotas: number; masAntigua: number; porFacturar: number;
  /** K2 · avisado por el cliente y aún no visto en el banco (no baja la deuda). */
  porConfirmar: number;
  /** K2 · fecha del próximo vencimiento de lo exigible que aún no venció (AAAA-MM-DD). */
  proximoCobro: string | null;
}

export function cartera(cuotas: CuotaCxc[], hoy: string): FilaCartera[] {
  const m = new Map<string, FilaCartera>();
  for (const q of cuotas) {
    // R3 · la cartera cuenta solo lo confirmado en banco (lo avisado no baja la deuda).
    const saldo = q.saldo_confirmado ?? q.saldo;
    if (saldo <= 0) continue;
    const k = `${q.cliente_id}|${q.moneda}`;
    const f = m.get(k) ?? { cliente_id: q.cliente_id, moneda: q.moneda, saldo: 0, vencido: 0, proximo7: 0, cuotas: 0, masAntigua: 0, porFacturar: 0, porConfirmar: 0, proximoCobro: null };
    f.porConfirmar = redondear(f.porConfirmar + Math.max(saldo - Math.max(q.saldo, 0), 0));
    // K1 · lo no facturado se muestra aparte y no suma al saldo exigible.
    if (!esExigible(q)) { f.porFacturar = redondear(f.porFacturar + saldo); m.set(k, f); continue; }
    f.saldo = redondear(f.saldo + saldo);
    f.cuotas += 1;
    if (q.estado === 'vencida') {
      f.vencido = redondear(f.vencido + saldo);
      f.masAntigua = Math.max(f.masAntigua, q.dias_vencida ?? 0);
    } else if (q.vence_el) {
      if (diasEntre(hoy, q.vence_el) <= 7) f.proximo7 = redondear(f.proximo7 + saldo);
      if (!f.proximoCobro || q.vence_el < f.proximoCobro) f.proximoCobro = q.vence_el;
    }
    m.set(k, f);
  }
  return [...m.values()].sort((a, b) => b.vencido - a.vencido || b.saldo - a.saldo);
}

/* ------------------------------------------------------------------------------------------------
 * K2 · Inicio de Cobranzas (diseño «Cobranzas - K2 inicio»): agenda de cobranza del día
 * ---------------------------------------------------------------------------------------------- */

export interface FilaAgenda { cuota: CuotaCxc; saldo: number; porConfirmar: number; dias: number | null }
export interface Agenda { vencidas: FilaAgenda[]; semana: FilaAgenda[]; sinFecha: FilaAgenda[] }

/**
 * Qué cobrar hoy, por urgencia: lo exigible vencido (más antiguo primero), lo exigible que vence en
 * 7 días (más cercano primero) y lo que aún no tiene fecha de cobro (más grande primero; puede ser
 * «por facturar»). Cuenta solo lo confirmado en banco; lo avisado se informa aparte.
 */
export function agendaCobranza(cuotas: CuotaCxc[], hoy: string, dias = 7): Agenda {
  const r: Agenda = { vencidas: [], semana: [], sinFecha: [] };
  for (const q of cuotas) {
    const saldo = q.saldo_confirmado ?? q.saldo;
    if (saldo <= 0) continue;
    const fila: FilaAgenda = { cuota: q, saldo, porConfirmar: redondear(Math.max(saldo - Math.max(q.saldo, 0), 0)), dias: null };
    if (!q.vence_el) { r.sinFecha.push(fila); continue; }
    if (!esExigible(q)) continue;
    const d = diasEntre(hoy, q.vence_el);
    fila.dias = d;
    if (q.estado === 'vencida' || d < 0) r.vencidas.push(fila);
    else if (d <= dias) r.semana.push(fila);
  }
  r.vencidas.sort((a, b) => (a.dias ?? 0) - (b.dias ?? 0) || b.saldo - a.saldo);
  r.semana.sort((a, b) => (a.dias ?? 0) - (b.dias ?? 0) || b.saldo - a.saldo);
  r.sinFecha.sort((a, b) => b.saldo - a.saldo);
  return r;
}

/** K2 · Totales de la cartera por moneda (cifras del Inicio y pie de la tabla de clientes). */
export function totalesCartera(filas: FilaCartera[], moneda: Moneda) {
  const f = filas.filter((x) => x.moneda === moneda);
  const suma = (k: 'saldo' | 'vencido' | 'proximo7' | 'porFacturar' | 'porConfirmar') => redondear(f.reduce((s, x) => s + x[k], 0));
  return {
    clientes: f.filter((x) => x.saldo > 0).length, saldo: suma('saldo'), vencido: suma('vencido'), proximo7: suma('proximo7'),
    porFacturar: suma('porFacturar'), porConfirmar: suma('porConfirmar'),
    conVencido: f.filter((x) => x.vencido > 0).length, masAntigua: Math.max(0, ...f.map((x) => x.masAntigua)),
  };
}

/** K2 · Filtros de la lista de clientes. */
export type FiltroCartera = 'todos' | 'vencido' | 'semana' | 'confirmar';
export function filtrarCartera(filas: FilaCartera[], filtro: FiltroCartera): FilaCartera[] {
  switch (filtro) {
    case 'vencido': return filas.filter((f) => f.vencido > 0);
    case 'semana': return filas.filter((f) => f.proximo7 > 0);
    case 'confirmar': return filas.filter((f) => f.porConfirmar > 0);
    default: return filas;
  }
}

/** K2 · Vista previa de un ajuste por cambio de toneladas (nota de crédito si baja, de débito si sube). */
export function vistaPreviaAjuste(q: Pick<CuotaCxc, 'toneladas' | 'precio_t' | 'monto' | 'ajustes' | 'pagado_confirmado'>, toneladasNuevas: number) {
  if (q.toneladas == null || q.precio_t == null || !Number.isFinite(toneladasNuevas) || toneladasNuevas < 0) return null;
  const diferencia = redondear((toneladasNuevas - q.toneladas) * q.precio_t);
  if (diferencia === 0) return { tipo: null, monto: 0, montoNuevo: redondear(q.monto + q.ajustes), saldoNuevo: redondear(q.monto + q.ajustes - q.pagado_confirmado) };
  const montoNuevo = redondear(q.monto + q.ajustes + diferencia);
  return { tipo: diferencia < 0 ? ('credito' as const) : ('debito' as const), monto: Math.abs(diferencia), montoNuevo, saldoNuevo: redondear(montoNuevo - q.pagado_confirmado) };
}

/**
 * R2 · Cuadre del editor de cuotas: las cuotas deben sumar lo que vale el pedido menos los ajustes
 * (aprobados o propuestos) de las cuotas que se conservan. Igual que guardar_cuotas_pedido en la base.
 */
export function cuadreCuotas(valorPedido: number, ajustesPorNumero: Map<number, number>, filas: { numero: number; monto: number }[]) {
  const ajustes = filas.reduce((s, f) => s + (ajustesPorNumero.get(f.numero) ?? 0), 0);
  const objetivo = redondear(valorPedido - ajustes);
  const suma = redondear(filas.reduce((s, f) => s + (Number.isFinite(f.monto) ? f.monto : 0), 0));
  const diferencia = redondear(objetivo - suma);
  return { objetivo, suma, diferencia, cuadra: Math.abs(diferencia) <= 0.01 };
}

/* ------------------------------------------------------------------------------------------------
 * R3 · Estado de cuenta por moneda y período (diseño «Cobranzas - R3 estado de cuenta v2»)
 * ---------------------------------------------------------------------------------------------- */

/** Monedas en las que el cliente tiene cuotas o abonos, primero la de mayor saldo. */
export function monedasCliente(cuotas: Pick<CuotaCxc, 'moneda' | 'saldo'>[], abonos: Pick<AbonoCxc, 'moneda' | 'estado'>[]): Moneda[] {
  const saldo = new Map<Moneda, number>();
  for (const q of cuotas) saldo.set(q.moneda, (saldo.get(q.moneda) ?? 0) + Math.max(q.saldo, 0));
  for (const b of abonos) if (abonoVigente(b) && !saldo.has(b.moneda)) saldo.set(b.moneda, 0);
  return [...saldo.entries()].sort((a, b) => b[1] - a[1] || (a[0] === 'USD' ? -1 : 1)).map(([m]) => m);
}

export interface FilaEstado {
  id: string; fecha: string; tipo: 'cargo' | 'ajuste' | 'abono'; titulo: string; detalle: string;
  cargo: number; abono: number; saldo: number; estado: string; tono: 'ok' | 'aviso' | 'alerta' | 'neutro';
  /** Abono avisado y aún no confirmado en banco: se muestra entre paréntesis y no resta. */
  porConfirmar: number;
}

export interface EstadoCuenta {
  moneda: Moneda; desde: string | null; hasta: string;
  anterior: number; filas: FilaEstado[]; cargos: number; abonos: number; final: number;
  /** Lo que debe según lo confirmado en banco (suma de cuotas con saldo). */
  porCobrar: number; aFavor: number; porConfirmar: number; vencido: number; proximo7: number;
  proximaCuota: CuotaCxc | null;
  /** K1 · cuotas de pedidos confirmados aún sin facturar (no suman a la deuda ni salen en la tabla). */
  porFacturar: number; cuotasPorFacturar: CuotaCxc[];
  antiguedad: Resumen['antiguedad'];
}

/** Fecha del cargo: la de la factura; sin factura, la de alta de la cuota (no la de hoy). */
export const fechaCargo = (q: Pick<CuotaCxc, 'factura_fecha' | 'creado_el'>, hoy: string) => q.factura_fecha ?? q.creado_el ?? hoy;

/**
 * Lo que un abono paga en una moneda: lo aplicado a cuotas de esa moneda (en la moneda de la cuota)
 * más, si el abono es de esa moneda, lo que quedó sin aplicar (a favor del cliente).
 */
export function abonoEnMoneda(b: AbonoCxc, moneda: Moneda, aplicaciones: AplicacionCxc[], monedaCuota: Map<string, Moneda>, libre: number): number {
  const aplicado = aplicaciones.filter((a) => a.abono_id === b.id && monedaCuota.get(a.cuota_id) === moneda).reduce((s, a) => s + a.monto, 0);
  return redondear(aplicado + (b.moneda === moneda ? libre : 0));
}

/**
 * Estado de cuenta de un cliente en UNA moneda (las monedas nunca se suman) para el período elegido.
 * Saldo corrido = cargos + notas de débito − notas de crédito − abonos CONFIRMADOS. Lo avisado y no
 * confirmado se lista pero no resta. Cuadre: saldo final = por cobrar − a favor del cliente.
 */
export function estadoCuenta(
  moneda: Moneda, cuotas: CuotaCxc[], abonos: AbonoCxc[], aplicaciones: AplicacionCxc[], ajustes: AjusteCxc[],
  periodo: { desde: string | null; hasta: string; hoy: string },
  extras: { etiquetaAbono?: (b: AbonoCxc) => string; formato: (f: string) => string },
): EstadoCuenta {
  const { desde, hasta, hoy } = periodo;
  const monedaCuota = new Map(cuotas.map((q) => [q.id, q.moneda]));
  const cuotaPorId = new Map(cuotas.map((q) => [q.id, q]));
  const disp = disponibleAbonos(abonos, aplicaciones, cuotas);
  const lista: Omit<FilaEstado, 'saldo'>[] = [];
  for (const q of cuotas.filter((x) => x.moneda === moneda && esExigible(x))) {
    const e = estadoCuota(q, hoy);
    const base = q.toneladas && q.precio_t ? `${q.toneladas.toLocaleString('es-BO')} t × ${cifra(q.precio_t)} · ` : '';
    lista.push({
      id: q.id, fecha: fechaCargo(q, hoy), tipo: 'cargo', titulo: nombreCuota(q),
      detalle: `${base}${TERMINOS[q.termino] ?? q.termino} · ${textoVencimiento(q, extras.formato)}${q.factura_fecha ? '' : ' · fecha de alta (sin factura)'}`,
      cargo: q.monto, abono: 0, estado: e.texto, tono: e.tono, porConfirmar: 0,
    });
  }
  for (const j of ajustes) {
    const q = cuotaPorId.get(j.cuota_id);
    if (j.estado !== 'aprobado' || !q || q.moneda !== moneda || !esExigible(q)) continue;
    lista.push({
      id: j.id, fecha: (j.resuelto_en ?? j.propuesto_en).slice(0, 10), tipo: 'ajuste',
      titulo: `${j.tipo === 'credito' ? 'Nota de crédito' : 'Nota de débito'} · ${nombreCuota(q)}`, detalle: j.motivo,
      cargo: j.tipo === 'debito' ? j.monto : 0, abono: j.tipo === 'credito' ? j.monto : 0, estado: 'Aprobada', tono: 'neutro', porConfirmar: 0,
    });
  }
  for (const b of abonos) {
    if (!abonoVigente(b)) continue;
    const m = abonoEnMoneda(b, moneda, aplicaciones, monedaCuota, disp.get(b.id) ?? 0);
    if (m <= 0) continue;
    const confirmado = b.estado === 'confirmado';
    const paga = aplicaciones.filter((a) => a.abono_id === b.id && monedaCuota.get(a.cuota_id) === moneda)
      .map((a) => cuotaPorId.get(a.cuota_id)).filter(Boolean).map((q) => nombreCuota(q!).replace(/^Factura/, 'factura'));
    const libre = b.moneda === moneda ? disp.get(b.id) ?? 0 : 0;
    lista.push({
      id: b.id, fecha: b.fecha_valor, tipo: 'abono', titulo: extras.etiquetaAbono?.(b) ?? 'Abono',
      detalle: [
        confirmado ? null : 'Lo avisó el comercial · no resta hasta que Tesorería lo vea en el banco',
        paga.length ? `Pagó ${paga.join(', ')}` : null,
        libre > 0 ? `${cifra(libre)} a favor del cliente` : null,
        b.moneda !== moneda ? `depósito de ${monto(b.monto, b.moneda)} al T/C ${b.tipo_cambio.toLocaleString('es-BO')}` : null,
      ].filter(Boolean).join(' · '),
      cargo: 0, abono: confirmado ? m : 0, porConfirmar: confirmado ? 0 : m,
      estado: ESTADO_ABONO[b.estado], tono: confirmado ? 'ok' : 'aviso',
    });
  }
  const orden = { cargo: 0, ajuste: 1, abono: 2 } as const;
  lista.sort((a, b) => a.fecha.localeCompare(b.fecha) || orden[a.tipo] - orden[b.tipo]);
  let anterior = 0;
  const enPeriodo = lista.filter((f) => {
    if (desde && f.fecha < desde) { anterior = redondear(anterior + f.cargo - f.abono); return false; }
    return f.fecha <= hasta;
  });
  let saldo = anterior;
  const filas = enPeriodo.map((f) => { saldo = redondear(saldo + f.cargo - f.abono); return { ...f, saldo }; });

  const conSaldo = cuotas.filter((q) => q.moneda === moneda && (q.saldo_confirmado ?? q.saldo) > 0);
  const abiertas = conSaldo.filter(esExigible);
  const cuotasPorFacturar = conSaldo.filter((q) => !esExigible(q));
  const ant = { porVencer: 0, d1a30: 0, d31a60: 0, d61a90: 0, mas90: 0 };
  let vencido = 0, proximo7 = 0, porCobrar = 0;
  for (const q of abiertas) {
    const s = q.saldo_confirmado ?? q.saldo;
    porCobrar += s;
    if (q.estado === 'vencida') {
      vencido += s;
      const d = q.dias_vencida ?? (q.vence_el ? diasEntre(q.vence_el, hoy) : 0);
      if (d <= 30) ant.d1a30 += s; else if (d <= 60) ant.d31a60 += s; else if (d <= 90) ant.d61a90 += s; else ant.mas90 += s;
    } else {
      ant.porVencer += s;
      if (q.vence_el && diasEntre(hoy, q.vence_el) <= 7) proximo7 += s;
    }
  }
  const aFavor = abonos.filter((b) => b.estado === 'confirmado' && b.moneda === moneda).reduce((s, b) => s + (disp.get(b.id) ?? 0), 0);
  const porConfirmar = lista.reduce((s, f) => s + f.porConfirmar, 0);
  return {
    moneda, desde, hasta, anterior, filas,
    cargos: redondear(filas.reduce((s, f) => s + f.cargo, 0)), abonos: redondear(filas.reduce((s, f) => s + f.abono, 0)),
    final: filas.at(-1)?.saldo ?? anterior,
    porCobrar: redondear(porCobrar), aFavor: redondear(aFavor), porConfirmar: redondear(porConfirmar),
    vencido: redondear(vencido), proximo7: redondear(proximo7),
    porFacturar: redondear(cuotasPorFacturar.reduce((t, q) => t + (q.saldo_confirmado ?? q.saldo), 0)), cuotasPorFacturar,
    proximaCuota: [...abiertas].filter((q) => q.vence_el).sort((a, b) => a.vence_el!.localeCompare(b.vence_el!))[0] ?? null,
    antiguedad: {
      porVencer: redondear(ant.porVencer), d1a30: redondear(ant.d1a30), d31a60: redondear(ant.d31a60), d61a90: redondear(ant.d61a90), mas90: redondear(ant.mas90),
    },
  };
}

/** ¿Cuadra el saldo final de la tabla (hasta hoy) con por cobrar − a favor? Solo vale cuando el período llega a hoy. */
export const cuadraEstado = (e: Pick<EstadoCuenta, 'final' | 'porCobrar' | 'aFavor'>) => centavos(e.final) === centavos(e.porCobrar) - centavos(e.aFavor);

/* ------------------------------------------------------------------------------------------------
 * R4 · Tesorería (diseño «Cobranzas - R4 abonos por confirmar»)
 * ---------------------------------------------------------------------------------------------- */

/** Hasta este monto (en USD) Tesorería cierra sola la diferencia; más, la aprueba gerencia. */
export const UMBRAL_DIFERENCIA_USD = 50;

export const CATEGORIAS_DIFERENCIA = [
  { id: 'comision_banco', nombre: 'Comisión del banco' },
  { id: 'itf', nombre: 'ITF' },
  { id: 'corresponsal', nombre: 'Banco corresponsal' },
  { id: 'redondeo', nombre: 'Redondeo' },
  { id: 'diferencia_cambio', nombre: 'Diferencia de cambio' },
] as const;

export interface DiferenciaCuota {
  cuota: CuotaCxc; debe: number; enUsd: number; cierraTesoreria: boolean;
}

/**
 * Cuotas que este abono paga y que quedan debiendo si se confirma por el monto que entró al banco.
 * Si entró menos de lo aplicado, se descuenta de las últimas aplicaciones (como hace el servidor).
 */
export function diferenciasAlConfirmar(
  abono: AbonoCxc, aplicaciones: AplicacionCxc[], cuotas: CuotaCxc[], montoBanco: number,
): DiferenciaCuota[] {
  const cuotaPorId = new Map(cuotas.map((q) => [q.id, q]));
  const propias = aplicaciones.filter((a) => a.abono_id === abono.id);
  const aplicado = propias.reduce((s, a) => s + consumo(a.monto, cuotaPorId.get(a.cuota_id)?.moneda ?? abono.moneda, abono.moneda, abono.tipo_cambio), 0);
  let exceso = aplicado - montoBanco;
  const menos = new Map<string, number>();
  for (const a of [...propias].reverse()) {
    if (exceso <= 0.005) break;
    const q = cuotaPorId.get(a.cuota_id);
    if (!q) continue;
    const c = consumo(a.monto, q.moneda, abono.moneda, abono.tipo_cambio);
    const quita = c <= exceso + 0.005 ? a.monto : redondear(consumo(exceso, abono.moneda, q.moneda, abono.tipo_cambio));
    menos.set(q.id, (menos.get(q.id) ?? 0) + quita);
    exceso -= c <= exceso + 0.005 ? c : exceso;
  }
  const r: DiferenciaCuota[] = [];
  for (const id of new Set(propias.map((a) => a.cuota_id))) {
    const q = cuotaPorId.get(id);
    if (!q) continue;
    const debe = redondear(q.saldo + (menos.get(id) ?? 0));
    if (debe <= 0) continue;
    const enUsd = q.moneda === 'USD' ? debe : redondear(debe / abono.tipo_cambio);
    r.push({ cuota: q, debe, enUsd, cierraTesoreria: enUsd <= UMBRAL_DIFERENCIA_USD });
  }
  return r;
}

export type EstadoMes = 'cerrado' | 'en_curso' | 'con_pendientes' | 'listo';

export interface MesCxc {
  mes: string; estado: EstadoMes; abonos_por_confirmar: number; ajustes_por_aprobar: number;
  cerrado_en: string | null; cerrado_por: string | null; reabierto_en: string | null; reabierto_motivo: string | null;
  saldos: { cliente_id: string; cliente: string; moneda: Moneda; cargos: number; abonos: number; saldo: number }[] | null;
  movimientos: number;
}

const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];

/** «noviembre 2026» a partir de AAAA-MM-DD. */
export function nombreMes(f: string): string {
  const [a, m] = f.split('-').map(Number);
  return `${MESES[(m ?? 1) - 1]} ${a}`;
}

/** Qué falta para cerrar el mes, en palabras («2 abonos por confirmar · 1 ajuste por aprobar»). */
export function pendientesMes(m: Pick<MesCxc, 'abonos_por_confirmar' | 'ajustes_por_aprobar'>): string | null {
  const p = [
    m.abonos_por_confirmar ? `${m.abonos_por_confirmar} abono${m.abonos_por_confirmar === 1 ? '' : 's'} por confirmar` : null,
    m.ajustes_por_aprobar ? `${m.ajustes_por_aprobar} ajuste${m.ajustes_por_aprobar === 1 ? '' : 's'} por aprobar` : null,
  ].filter(Boolean);
  return p.length ? p.join(' · ') : null;
}
