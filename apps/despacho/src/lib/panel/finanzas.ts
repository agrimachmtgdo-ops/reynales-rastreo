/**
 * Panel gerencial · Finanzas y rentabilidad (PG-03). Bolivianos y dólares nunca se suman. Nada se presenta como definitivo mientras
 * falten saldos iniciales, facturas o precios. Un costo que no está aprobado no es un costo cero: sin él no hay margen.
 */
import { fechaBo } from '../fechas.ts';
import type { FilaCartera } from '../carteras.ts';
import { filasDe, sumarDias, type Prevision } from '../prevision.ts';
import { FALTA, cifra, kgCelda, sinCifra, suma, type Indicador, type Seccion, type Tabla } from './modelo.ts';
import { saldosOcultos, type DatosInventario } from './inventario.ts';
import type { Periodo } from './periodo.ts';
import { textoTramo } from './periodo.ts';

export interface LoteSoya { numero: number; producto: string; camiones: number; kilos: number; precio_t: number | null; monto: number | null; moneda: 'BOB' | 'USD' | null; pagado: number }

export interface DatosFinanzas {
  /** false: el usuario no ve finanzas. */
  acceso: boolean;
  totales: { BOB: number; USD: number } | null; tc: number | null; cobertura: string | null;
  cobrar: FilaCartera[] | null; pagar: FilaCartera[] | null; /** kg null: oculto por el conteo a ciegas. */ soyaSinPrecio: { lotes: number; kg: number | null } | null; porFacturar: number | null;
  /**
   * Lo que dice Cobranzas, el módulo anterior, que sigue vivo y no alimenta a Cuentas por cobrar. No se suma: son dos registros sin conciliar.
   * null: no se pudo leer; undefined: sin acceso.
   */
  historico?: Record<'BOB' | 'USD', { saldo: number; vencido: number; porFacturar: number }> | null;
  /** Lotes de compra de soya; null: no se pudieron leer. */
  soya?: LoteSoya[] | null;
  /** Cuentas en uso y cuántas tienen su saldo inicial aprobado. */ cuentas?: { activas: number; aprobadas: number } | null;
  prevision: Prevision | null; costosAprobados: number | null; leido: string;
}
const total = (fs: FilaCartera[], m: 'BOB' | 'USD', k: 'saldo' | 'vencido') => Math.round(suma(fs.filter((f) => f.moneda === m).map((f) => f[k])) * 100) / 100;
const SIN_ACCESO = 'Su cargo no ve las finanzas.';

export function indicadorCaja(d: DatosFinanzas): Indicador {
  const base = { id: 'caja', nombre: 'Caja y bancos', unidad: 'BOB' as const, certeza: 'libros' as const, alcance: 'Cobros menos pagos registrados en cuentas y cajas', fuente: 'Resumen financiero', corte: `Saldo al ${d.leido}`, enlace: '/erp/posicion' };
  if (!d.acceso) return sinCifra(base, 'acceso', SIN_ACCESO);
  if (!d.totales) return sinCifra(base, 'lectura', 'No se pudo leer la posición.');
  return { ...base, valor: d.totales.BOB, ademas: `y ${cifra(d.totales.USD, 'USD')}`, falta: d.cobertura ? 'validacion' : undefined, nota: d.cobertura ? d.cobertura.replace(/^Cobertura incompleta: /, 'Incompleto: ').split('. ')[0]!.replace(/\.?$/, '. Es lo registrado: no es el dinero disponible hasta aprobar los saldos iniciales y conciliar.') : undefined, tono: 'neutro' };
}
export function indicadorCobrar(d: DatosFinanzas): Indicador {
  const base = { id: 'cobrar', nombre: 'Cuentas por cobrar', unidad: 'BOB' as const, certeza: 'documentos' as const, alcance: 'Saldo de facturas y notas abiertas', fuente: 'Cuentas por cobrar', corte: `Saldo al ${d.leido}`, enlace: '/erp/cobros' };
  if (!d.acceso) return sinCifra(base, 'acceso', SIN_ACCESO);
  if (!d.cobrar) return sinCifra(base, 'lectura', 'No se pudo leer la cartera.');
  const v = total(d.cobrar, 'BOB', 'vencido'), u = total(d.cobrar, 'USD', 'saldo'), bs = total(d.cobrar, 'BOB', 'saldo');
  const h = d.historico, otra = h ? [h.USD.saldo > 0 && cifra(h.USD.saldo, 'USD'), h.BOB.saldo > 0 && cifra(h.BOB.saldo, 'BOB')].filter(Boolean).join(' y ') : '', aparte = h === null ? 'No se pudo leer el módulo histórico de Cobranzas.' : otra ? `Aparte, el módulo histórico de Cobranzas registra ${otra}: no está en esta cifra y falta conciliarlo.` : '';
  if (!bs && !u && d.porFacturar) return sinCifra(base, 'registro', `${cifra(d.porFacturar, 'camiones')} ${d.porFacturar === 1 ? 'salió' : 'salieron'} sin factura registrada: esa deuda todavía no figura.${aparte ? ` ${aparte}` : ''}`);
  if (!bs && !u && d.porFacturar === null) return sinCifra(base, 'lectura', 'No se pudo comprobar qué falta facturar.');
  return { ...base, valor: bs, ademas: u ? `y ${cifra(u, 'USD')}` : undefined, falta: d.porFacturar === null || d.porFacturar > 0 || aparte ? 'validacion' : undefined, meta: `Vencido ${cifra(v, 'BOB')}`, tono: v > 0 ? 'atencion' : 'neutro',
    nota: [d.porFacturar === null ? 'No se pudo comprobar qué falta facturar.' : d.porFacturar > 0 ? `No incluye ${cifra(d.porFacturar, 'camiones')} que salieron sin factura registrada.` : '', aparte].filter(Boolean).join(' ') || undefined };
}
/** La cartera del módulo anterior, a la vista y sin sumarla. Que no tenga cobros anotados no prueba que se deba: pudo cobrarse sin registrarlo ahí. */
export function indicadorHistorico(d: DatosFinanzas): Indicador | null {
  const base = { id: 'cobrar-historico', nombre: 'Por cobrar en Cobranzas, módulo histórico', unidad: 'USD' as const, certeza: 'documentos' as const, alcance: 'Facturas y anticipos exigibles en ese módulo', fuente: 'Cobranzas, histórico', corte: `Saldo al ${d.leido}`, enlace: '/cobranzas' };
  if (!d.acceso || d.historico === undefined) return null;
  if (!d.historico) return sinCifra(base, 'lectura', 'No se pudo leer Cobranzas.');
  const { USD: u, BOB: b } = d.historico, sin = [u.porFacturar > 0 && cifra(u.porFacturar, 'USD'), b.porFacturar > 0 && cifra(b.porFacturar, 'BOB')].filter(Boolean).join(' y ');
  if (!u.saldo && !b.saldo && !sin) return null;
  return { ...base, valor: u.saldo, ademas: b.saldo ? `y ${cifra(b.saldo, 'BOB')}` : undefined, falta: 'validacion', meta: [`Vencido ${cifra(u.vencido, 'USD')}${b.vencido ? ` y ${cifra(b.vencido, 'BOB')}` : ''}`, sin && `Pedidos por facturar ${sin}`].filter(Boolean).join('. '), nota: 'No se suma a Cuentas por cobrar. Finanzas debe confirmar si ya se cobró y en cuál de los dos registros queda.', tono: 'atencion' };
}
export function indicadorPagar(d: DatosFinanzas): Indicador {
  const base = { id: 'pagar', nombre: 'Cuentas por pagar', unidad: 'BOB' as const, certeza: 'documentos' as const, alcance: 'Proveedores, productores, fletes y estiba', fuente: 'Cuentas por pagar', corte: `Saldo al ${d.leido}`, enlace: '/erp' };
  if (!d.acceso) return sinCifra(base, 'acceso', SIN_ACCESO);
  if (!d.pagar) return sinCifra(base, 'lectura', 'No se pudo leer la cartera.');
  const s = d.soyaSinPrecio, bs = total(d.pagar, 'BOB', 'saldo'), u = total(d.pagar, 'USD', 'saldo'), v = total(d.pagar, 'BOB', 'vencido');
  const falta = s && s.lotes > 0 ? `Falta el precio de ${s.lotes} ${s.lotes === 1 ? 'lote' : 'lotes'} de soya${s.kg === null ? '' : ` (${cifra(s.kg, 'kg')})`}: es una obligación pendiente de valorización, no una deuda de cero.` : null, sinLeer = s ? null : 'No se pudo comprobar si hay soya sin precio.';
  // Con todo el saldo en cero y compras sin precio, el cero no es un dato: es lo que falta registrar.
  if (falta && !bs && !u) return sinCifra(base, 'registro', falta);
  if (sinLeer && !bs && !u) return sinCifra(base, 'lectura', sinLeer);
  return { ...base, valor: bs, ademas: u ? `y ${cifra(u, 'USD')}` : undefined, falta: falta || sinLeer ? 'validacion' : undefined, meta: `Vencido ${cifra(v, 'BOB')}`, nota: falta ?? sinLeer ?? undefined, tono: v > 0 ? 'atencion' : 'neutro' };
}

/** Por qué no se puede calcular el margen. Vacío no significa margen: el documento de venta todavía no trae su costo. */
export function faltaMargen(d: DatosFinanzas): string[] {
  return [
    d.costosAprobados === null ? 'No se pudieron leer los costos por mes.' : d.costosAprobados === 0 ? 'No hay ningún costo de planta aprobado.' : 'La venta no trae todavía el producto y el costo de cada documento.',
    ...(d.soyaSinPrecio && d.soyaSinPrecio.lotes > 0 ? [`${d.soyaSinPrecio.lotes} ${d.soyaSinPrecio.lotes === 1 ? 'lote' : 'lotes'} de soya sin precio.`] : []),
  ];
}
export function indicadorMargen(d: DatosFinanzas, p: Periodo): Indicador {
  const base = { id: 'margen', nombre: 'Margen bruto', unidad: 'BOB' as const, certeza: 'calculado' as const, alcance: 'Venta neta menos costo de lo vendido', fuente: 'Ventas y costos por mes', corte: textoTramo(p), enlace: '/precios/costo-cierre' };
  return d.acceso ? sinCifra(base, 'insuficiente', faltaMargen(d).join(' ')) : sinCifra(base, 'acceso', SIN_ACCESO);
}
/** Margen de un grupo de ventas: solo si todas tienen costo. Con una sola sin costo no se muestra (nunca vale cero). */
export function margen(ventas: { neto: number; costo: number | null }[]): { margen: number | null; pct: number | null; sinCosto: number } {
  const sinCosto = ventas.filter((v) => v.costo === null).length;
  if (!ventas.length || sinCosto) return { margen: null, pct: null, sinCosto };
  const neto = suma(ventas.map((v) => v.neto)), m = neto - suma(ventas.map((v) => v.costo));
  return { margen: Math.round(m * 100) / 100, pct: neto ? (m / neto) * 100 : null, sinCosto };
}

/**
 * Soya comprada: cuatro cosas distintas. Lo recibido es acumulado; la existencia es lo que queda hoy; sin precio no hay deuda calculable,
 * y una deuda que no se puede calcular no es una deuda de cero.
 */
export function tablaSoya(d: DatosFinanzas, inv: DatosInventario | null): Tabla {
  const oculto = inv ? saldosOcultos(inv) : null, visto = new Set<string>(), kilos = (v: number) => (oculto ? { t: FALTA[oculto.falta], v: null } : kgCelda(v)), hoy = (producto: string): { t: string; v: number | null } => {
    if (oculto) return { t: FALTA[oculto.falta], v: null };
    const m = inv?.materias?.find((x) => x.nombre === producto);
    // La existencia es del producto, no del lote de compra: se escribe una sola vez.
    if (visto.has(producto)) return { t: 'Incluida arriba', v: null };
    visto.add(producto);
    return m ? { t: kgCelda(m.liberadoKg + m.enAnalisisKg).t, v: Math.round(m.liberadoKg + m.enAnalisisKg) } : { t: 'Sin dato', v: null };
  };
  return {
    id: 'soya-comprada', titulo: 'Soya: recibida, existente y por pagar', nota: 'Recibida es todo lo que entró en el lote de compra. La existencia de hoy es lo que queda después de usarla. Sin precio, la obligación existe y queda pendiente de valorización: no es costo cero ni deuda inexistente.',
    columnas: [{ t: 'Lote de compra' }, { t: 'Camiones', der: true }, { t: 'Recibida', der: true }, { t: 'Existencia de hoy', der: true }, { t: 'Sin precio', der: true }, { t: 'Pagado', der: true }, { t: 'Por pagar', der: true }],
    filas: (d.soya ?? []).map((x) => { const sin = x.monto === null || !x.moneda, m = x.moneda ?? 'BOB'; return [
      { t: `Lote ${x.numero}, ${x.producto.toLowerCase()}` }, { t: String(x.camiones), v: x.camiones }, kilos(x.kilos), hoy(x.producto), sin ? { ...kilos(x.kilos), tono: 'atencion' as const } : kgCelda(0),
      x.pagado > 0 ? { t: cifra(x.pagado, m), v: x.pagado } : { t: 'Ningún pago registrado', v: null }, sin ? { t: 'Pendiente de valorización: falta el precio', v: null, tono: 'alerta' as const } : { t: cifra(x.monto! - x.pagado, m), v: x.monto! - x.pagado }]; }),
    vacio: 'No hay lotes de compra de soya.', enlace: { t: 'Abrir soya por lote', href: '/erp/soya' },
  };
}

export interface Horizonte { dias: number; hasta: string; inicial: number; cobros: number; egresos: number; final: number; /** Saldo más bajo del tramo, día por día. */ minimo: number; /** Lo que falta para no quedar bajo cero. */ necesidad: number }
/** Caja hoy, a 7, 15 y 30 días. Cada horizonte parte del saldo de hoy: no se acumulan entre sí. Solo cuenta lo que tiene fecha y documento. */
export function liquidez(p: Prevision, moneda: 'BOB' | 'USD', horizontes = [1, 7, 15, 30]): Horizonte[] {
  const filas = filasDe(p, moneda), inicial = Number(p.inicial[moneda] ?? 0), r2 = (v: number) => Math.round(v * 100) / 100;
  return horizontes.map((dias) => {
    const hasta = sumarDias(p.hoy, dias - 1), de = (s: 'entrada' | 'salida') => r2(suma(filas.filter((f) => f.sentido === s && f.fecha! <= hasta).map((f) => Number(f.monto))));
    const cobros = de('entrada'), egresos = de('salida');
    let saldo = inicial, minimo = inicial;
    for (const dia of [...new Set(filas.filter((f) => f.fecha! <= hasta).map((f) => f.fecha!))].sort()) { saldo += suma(filas.filter((f) => f.fecha === dia).map((f) => (f.sentido === 'entrada' ? 1 : -1) * Number(f.monto))); minimo = Math.min(minimo, saldo); }
    return { dias, hasta, inicial, cobros, egresos, final: r2(inicial + cobros - egresos), minimo: r2(minimo), necesidad: r2(Math.max(0, -minimo)) };
  });
}

/** Saldo proyectado a 7 y 30 días, en bolivianos. Provisional mientras una cuenta no tenga su saldo inicial aprobado. */
export function indicadoresLiquidez(d: DatosFinanzas): Indicador[] {
  if (!d.acceso) return [];
  return [7, 30].map((dias): Indicador => {
    const base = { id: `liquidez-${dias}`, nombre: `Liquidez a ${dias} días`, unidad: 'BOB' as const, certeza: 'calculado' as const, alcance: 'Saldo de hoy, más cobros y menos egresos con fecha', fuente: 'Previsión de efectivo', corte: `Saldo al ${d.leido}`, enlace: '/erp/prevision' };
    if (!d.prevision) return sinCifra(base, 'lectura', 'No se pudo leer la previsión.');
    const h = liquidez(d.prevision, 'BOB', [dias])[0]!, falta = !d.soyaSinPrecio || d.soyaSinPrecio.lotes > 0;
    return { ...base, valor: h.final, falta: d.prevision.sin_apertura > 0 || falta ? 'validacion' : undefined, meta: `Entran ${cifra(h.cobros, 'BOB')}, salen ${cifra(h.egresos, 'BOB')}`, nota: !d.soyaSinPrecio ? 'No se pudo comprobar si hay soya sin precio.' : falta ? 'No incluye las obligaciones pendientes de valorización.' : undefined, tono: h.final < 0 ? 'alerta' : 'neutro' };
  });
}
/** Kilos comprados sin precio: una obligación que existe y todavía no se puede calcular. */
export function indicadorSinPrecio(d: DatosFinanzas): Indicador {
  const base = { id: 'sin-precio', nombre: 'Obligaciones pendientes de valorización', unidad: 'kg' as const, certeza: 'documentos' as const, alcance: 'Soya recibida sin precio, acumulado; no es la existencia de hoy', fuente: 'Soya por lote', corte: `Al ${d.leido}`, enlace: '/erp/soya' };
  if (!d.acceso) return sinCifra(base, 'acceso', SIN_ACCESO);
  if (!d.soyaSinPrecio) return sinCifra(base, 'lectura', 'No se pudieron leer los lotes.');
  if (d.soyaSinPrecio.kg === null) return sinCifra(base, 'conteo', 'Con lo recibido y lo consumido se deduce cuánta soya hay: vuelve al cerrar el conteo.');
  return { ...base, valor: d.soyaSinPrecio.kg, meta: `${d.soyaSinPrecio.lotes} ${d.soyaSinPrecio.lotes === 1 ? 'lote' : 'lotes'}`, nota: d.soyaSinPrecio.lotes ? 'La deuda existe y falta el precio para calcularla.' : undefined, tono: d.soyaSinPrecio.lotes ? 'alerta' : 'bien' };
}

/** Lo que la proyección no cuenta, primero y a la vista: con una obligación sin precio no hay excedente confiable. */
const excluye = (d: DatosFinanzas): string => {
  const p = d.prevision, s = d.soyaSinPrecio, xs = [p && p.sin_apertura > 0 && `${p.sin_apertura} ${p.sin_apertura === 1 ? 'cuenta' : 'cuentas'} sin saldo inicial aprobado`, !s ? 'la soya sin precio, que no se pudo leer' : s.lotes > 0 && `${s.lotes} ${s.lotes === 1 ? 'lote' : 'lotes'} de soya sin precio`, d.porFacturar === null ? 'los camiones sin factura, que no se pudieron leer' : d.porFacturar > 0 && `${cifra(d.porFacturar, 'camiones')} sin factura registrada`].filter(Boolean);
  return xs.length ? `Cálculo parcial. No incluye: ${xs.join('; ')}. No es dinero disponible. ` : '';
};
export function tablaLiquidez(d: DatosFinanzas): Tabla {
  const p = d.prevision!, parcial = !!excluye(d);
  return {
    id: 'liquidez', titulo: 'Liquidez proyectada', columnas: [{ t: 'Moneda' }, { t: 'Horizonte' }, { t: 'Hasta' }, { t: 'Saldo de hoy', der: true }, { t: 'Cobros previstos', der: true }, { t: 'Egresos previstos', der: true }, { t: 'Saldo proyectado', der: true }, { t: 'Financiamiento que haría falta', der: true }],
    nota: `${excluye(d)}Supuestos: todo se cobra y se paga en su fecha; no cuenta lo vencido, lo que no tiene fecha ni las estimaciones. Cada horizonte parte del saldo de hoy.${p.sin_apertura > 0 ? ` ${p.sin_apertura} ${p.sin_apertura === 1 ? 'cuenta no tiene' : 'cuentas no tienen'} saldo inicial aprobado: es una proyección provisional.` : ''}`,
    filas: (['BOB', 'USD'] as const).flatMap((m) => liquidez(p, m).map((h) => [{ t: m === 'BOB' ? 'Bolivianos' : 'Dólares' }, { t: h.dias === 1 ? 'Hoy' : `${h.dias} días` }, { t: fechaBo(h.hasta) }, { t: cifra(h.inicial, m), v: h.inicial },
      h.cobros ? { t: cifra(h.cobros, m), v: h.cobros } : { t: 'Nada con fecha', v: null }, h.egresos ? { t: cifra(h.egresos, m), v: h.egresos } : { t: 'Nada con fecha', v: null }, { t: cifra(h.final, m), v: h.final, tono: h.final < 0 ? 'alerta' as const : undefined }, h.necesidad > 0 ? { t: `${cifra(h.necesidad, m)}, al menos`, v: h.necesidad, tono: 'alerta' as const } : { t: parcial ? 'Sin déficit en lo registrado' : 'Ninguno', v: parcial ? null : 0 }])),
    vacio: 'No hay previsión de efectivo.', enlace: { t: 'Abrir previsión', href: '/erp/prevision' },
  };
}
const tablaCartera = (id: string, titulo: string, fs: FilaCartera[], href: string, vacio: string): Tabla => ({
  id, titulo, columnas: [{ t: 'Nombre' }, { t: 'Moneda' }, { t: 'Saldo', der: true }, { t: 'Vencido', der: true }, { t: 'Por vencer', der: true }, { t: 'Sin fecha', der: true }],
  filas: fs.filter((f) => f.saldo > 0).map((f) => [{ t: f.nombre }, { t: f.moneda }, { t: cifra(f.saldo, f.moneda), v: f.saldo }, { t: cifra(f.vencido, f.moneda), v: f.vencido, tono: f.vencido > 0 ? 'alerta' : undefined }, { t: cifra(f.porVencer, f.moneda), v: f.porVencer }, { t: cifra(f.sinFecha, f.moneda), v: f.sinFecha }]),
  vacio, enlace: { t: 'Abrir cartera', href },
});
function tablaRentabilidad(d: DatosFinanzas): Tabla {
  const motivo = faltaMargen(d).join(' ');
  return {
    id: 'rentabilidad', titulo: 'Rentabilidad', nota: 'Venta neta menos costo. Se activa sola cuando cada venta tenga su costo aprobado; un costo que falta no cuenta como cero.',
    columnas: [{ t: 'Corte' }, { t: 'Margen', der: true }, { t: 'Qué falta' }],
    filas: ['General', 'Por producto', 'Por línea', 'Por cliente', 'Por pedido', 'Por tonelada', 'Por planta', 'Mercado nacional', 'Mercado internacional'].map((x) => [{ t: x }, { t: 'Información insuficiente', v: null }, { t: motivo }]), vacio: '', enlace: { t: 'Abrir costos por mes', href: '/precios/costo-cierre' },
  };
}

export function seccionesFinanzas(d: DatosFinanzas, p: Periodo, inv: DatosInventario | null = null): Seccion[] {
  if (!d.acceso) return [{ titulo: 'Finanzas y rentabilidad', nota: SIN_ACCESO }];
  return [
    { titulo: 'Posición', nota: 'Bolivianos y dólares por separado.', indicadores: [indicadorCaja(d), indicadorCobrar(d), indicadorHistorico(d), indicadorPagar(d), indicadorSinPrecio(d), indicadorMargen(d, p)].filter((i): i is Indicador => !!i) },
    { titulo: 'Liquidez', tablas: d.prevision ? [tablaLiquidez(d)] : [], nota: d.prevision ? undefined : 'No se pudo leer la previsión de efectivo.' },
    ...(d.soya ? [{ titulo: 'Compras de soya', tablas: [tablaSoya(d, inv)] }] : []),
    { titulo: 'Rentabilidad', tablas: [tablaRentabilidad(d)] },
    { titulo: 'Carteras', tablas: [...(d.cobrar ? [tablaCartera('por-cobrar', 'Por cobrar por cliente', d.cobrar, '/erp/cobros', 'No hay saldos por cobrar.')] : []), ...(d.pagar ? [tablaCartera('por-pagar', 'Por pagar por proveedor', d.pagar, '/erp', 'No hay saldos por pagar registrados.')] : [])] },
  ];
}
