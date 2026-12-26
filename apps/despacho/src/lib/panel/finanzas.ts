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
  /** Lotes de compra de soya; null: no se pudieron leer. */
  soya?: LoteSoya[] | null;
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
  if (!bs && !u && d.porFacturar) return sinCifra(base, 'registro', `${cifra(d.porFacturar, 'camiones')} ${d.porFacturar === 1 ? 'salió' : 'salieron'} sin factura registrada: esa deuda todavía no figura.`);
  if (!bs && !u && d.porFacturar === null) return sinCifra(base, 'lectura', 'No se pudo comprobar qué falta facturar.');
  return { ...base, valor: bs, ademas: u ? `y ${cifra(u, 'USD')}` : undefined, falta: d.porFacturar === null || d.porFacturar > 0 ? 'validacion' : undefined, meta: `Vencido ${cifra(v, 'BOB')}`, tono: v > 0 ? 'atencion' : 'neutro',
    nota: d.porFacturar === null ? 'No se pudo comprobar qué falta facturar.' : d.porFacturar > 0 ? `No incluye ${cifra(d.porFacturar, 'camiones')} que salieron sin factura registrada.` : undefined };
}
export function indicadorPagar(d: DatosFinanzas): Indicador {
  const base = { id: 'pagar', nombre: 'Cuentas por pagar', unidad: 'BOB' as const, certeza: 'documentos' as const, alcance: 'Proveedores, productores, fletes y estiba', fuente: 'Cuentas por pagar', corte: `Saldo al ${d.leido}`, enlace: '/erp' };
  if (!d.acceso) return sinCifra(base, 'acceso', SIN_ACCESO);
  if (!d.pagar) return sinCifra(base, 'lectura', 'No se pudo leer la cartera.');
  const s = d.soyaSinPrecio, bs = total(d.pagar, 'BOB', 'saldo'), u = total(d.pagar, 'USD', 'saldo'), v = total(d.pagar, 'BOB', 'vencido');
  const falta = s && s.lotes > 0 ? `Falta el precio de ${s.lotes} ${s.lotes === 1 ? 'lote' : 'lotes'} de soya${s.kg === null ? '' : ` (${cifra(s.kg, 'kg')})`}: esa deuda todavía no figura.` : null, sinLeer = s ? null : 'No se pudo comprobar si hay soya sin precio.';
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
    id: 'soya-comprada', titulo: 'Soya: recibida, existente y por pagar', nota: 'Recibida es todo lo que entró en el lote de compra. La existencia de hoy es lo que queda después de usarla. Sin precio aprobado no se puede calcular la deuda.',
    columnas: [{ t: 'Lote de compra' }, { t: 'Camiones', der: true }, { t: 'Recibida', der: true }, { t: 'Existencia de hoy', der: true }, { t: 'Sin precio', der: true }, { t: 'Pagado', der: true }, { t: 'Por pagar', der: true }],
    filas: (d.soya ?? []).map((x) => { const sin = x.monto === null || !x.moneda, m = x.moneda ?? 'BOB'; return [
      { t: `Lote ${x.numero}, ${x.producto.toLowerCase()}` }, { t: String(x.camiones), v: x.camiones }, kilos(x.kilos), hoy(x.producto), sin ? { ...kilos(x.kilos), tono: 'atencion' as const } : kgCelda(0),
      x.pagado > 0 ? { t: cifra(x.pagado, m), v: x.pagado } : { t: 'Ningún pago registrado', v: null }, sin ? { t: 'Se desconoce: falta el precio', v: null, tono: 'alerta' as const } : { t: cifra(x.monto! - x.pagado, m), v: x.monto! - x.pagado }]; }),
    vacio: 'No hay lotes de compra de soya.', enlace: { t: 'Abrir soya por lote', href: '/erp/soya' },
  };
}

export interface Horizonte { dias: number; hasta: string; inicial: number; cobros: number; egresos: number; final: number }
/** Caja hoy, a 7 y a 30 días. Cada horizonte parte del saldo de hoy: no se acumulan entre sí. Solo cuenta lo que tiene fecha y documento. */
export function liquidez(p: Prevision, moneda: 'BOB' | 'USD', horizontes = [1, 7, 30]): Horizonte[] {
  const filas = filasDe(p, moneda), inicial = Number(p.inicial[moneda] ?? 0), r2 = (v: number) => Math.round(v * 100) / 100;
  return horizontes.map((dias) => {
    const hasta = sumarDias(p.hoy, dias - 1), de = (s: 'entrada' | 'salida') => r2(suma(filas.filter((f) => f.sentido === s && f.fecha! <= hasta).map((f) => Number(f.monto))));
    const cobros = de('entrada'), egresos = de('salida');
    return { dias, hasta, inicial, cobros, egresos, final: r2(inicial + cobros - egresos) };
  });
}

/** Saldo proyectado a 7 y 30 días, en bolivianos. Provisional mientras una cuenta no tenga su saldo inicial aprobado. */
export function indicadoresLiquidez(d: DatosFinanzas): Indicador[] {
  if (!d.acceso) return [];
  return [7, 30].map((dias): Indicador => {
    const base = { id: `liquidez-${dias}`, nombre: `Liquidez a ${dias} días`, unidad: 'BOB' as const, certeza: 'calculado' as const, alcance: 'Saldo de hoy, más cobros y menos egresos con fecha', fuente: 'Previsión de efectivo', corte: `Saldo al ${d.leido}`, enlace: '/erp/prevision' };
    if (!d.prevision) return sinCifra(base, 'lectura', 'No se pudo leer la previsión.');
    const h = liquidez(d.prevision, 'BOB', [dias])[0]!, falta = !d.soyaSinPrecio || d.soyaSinPrecio.lotes > 0;
    return { ...base, valor: h.final, falta: d.prevision.sin_apertura > 0 || falta ? 'validacion' : undefined, meta: `Entran ${cifra(h.cobros, 'BOB')}, salen ${cifra(h.egresos, 'BOB')}`, nota: !d.soyaSinPrecio ? 'No se pudo comprobar si hay soya sin precio.' : falta ? 'No incluye la soya sin precio.' : undefined, tono: h.final < 0 ? 'alerta' : 'neutro' };
  });
}
/** Kilos comprados sin precio: una obligación que existe y todavía no se puede calcular. */
export function indicadorSinPrecio(d: DatosFinanzas): Indicador {
  const base = { id: 'sin-precio', nombre: 'Soya recibida sin precio', unidad: 'kg' as const, certeza: 'documentos' as const, alcance: 'Acumulado recibido, no es la existencia de hoy', fuente: 'Soya por lote', corte: `Al ${d.leido}`, enlace: '/erp/soya' };
  if (!d.acceso) return sinCifra(base, 'acceso', SIN_ACCESO);
  if (!d.soyaSinPrecio) return sinCifra(base, 'lectura', 'No se pudieron leer los lotes.');
  if (d.soyaSinPrecio.kg === null) return sinCifra(base, 'conteo', 'Con lo recibido y lo consumido se deduce cuánta soya hay: vuelve al cerrar el conteo.');
  return { ...base, valor: d.soyaSinPrecio.kg, meta: `${d.soyaSinPrecio.lotes} ${d.soyaSinPrecio.lotes === 1 ? 'lote' : 'lotes'}`, nota: d.soyaSinPrecio.lotes ? 'Hay una deuda que no se puede calcular.' : undefined, tono: d.soyaSinPrecio.lotes ? 'alerta' : 'bien' };
}

export function tablaLiquidez(d: DatosFinanzas): Tabla {
  const p = d.prevision!;
  return {
    id: 'liquidez', titulo: 'Liquidez proyectada', columnas: [{ t: 'Moneda' }, { t: 'Horizonte' }, { t: 'Hasta' }, { t: 'Saldo de hoy', der: true }, { t: 'Cobros previstos', der: true }, { t: 'Egresos previstos', der: true }, { t: 'Saldo proyectado', der: true }],
    nota: `Supuestos: todo se cobra y se paga en su fecha; no cuenta lo vencido, lo que no tiene fecha ni las estimaciones. Cada horizonte parte del saldo de hoy.${p.sin_apertura > 0 ? ` ${p.sin_apertura} ${p.sin_apertura === 1 ? 'cuenta no tiene' : 'cuentas no tienen'} saldo inicial aprobado: es una proyección provisional.` : ''}`,
    filas: (['BOB', 'USD'] as const).flatMap((m) => liquidez(p, m).map((h) => [{ t: m === 'BOB' ? 'Bolivianos' : 'Dólares' }, { t: h.dias === 1 ? 'Hoy' : `${h.dias} días` }, { t: fechaBo(h.hasta) }, { t: cifra(h.inicial, m), v: h.inicial },
      h.cobros ? { t: cifra(h.cobros, m), v: h.cobros } : { t: 'Nada con fecha', v: null }, h.egresos ? { t: cifra(h.egresos, m), v: h.egresos } : { t: 'Nada con fecha', v: null }, { t: cifra(h.final, m), v: h.final, tono: h.final < 0 ? 'alerta' as const : undefined }])),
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
    filas: ['General', 'Por producto', 'Por cliente', 'Por pedido', 'Mercado nacional', 'Mercado internacional'].map((x) => [{ t: x }, { t: 'Información insuficiente', v: null }, { t: motivo }]), vacio: '', enlace: { t: 'Abrir costos por mes', href: '/precios/costo-cierre' },
  };
}

export function seccionesFinanzas(d: DatosFinanzas, p: Periodo, inv: DatosInventario | null = null): Seccion[] {
  if (!d.acceso) return [{ titulo: 'Finanzas y rentabilidad', nota: SIN_ACCESO }];
  return [
    { titulo: 'Posición', nota: 'Bolivianos y dólares por separado.', indicadores: [indicadorCaja(d), indicadorCobrar(d), indicadorPagar(d), indicadorMargen(d, p)] },
    { titulo: 'Liquidez', tablas: d.prevision ? [tablaLiquidez(d)] : [], nota: d.prevision ? undefined : 'No se pudo leer la previsión de efectivo.' },
    ...(d.soya ? [{ titulo: 'Compras de soya', tablas: [tablaSoya(d, inv)] }] : []),
    { titulo: 'Rentabilidad', tablas: [tablaRentabilidad(d)] },
    { titulo: 'Carteras', tablas: [...(d.cobrar ? [tablaCartera('por-cobrar', 'Por cobrar por cliente', d.cobrar, '/erp/cobros', 'No hay saldos por cobrar.')] : []), ...(d.pagar ? [tablaCartera('por-pagar', 'Por pagar por proveedor', d.pagar, '/erp', 'No hay saldos por pagar registrados.')] : [])] },
  ];
}
