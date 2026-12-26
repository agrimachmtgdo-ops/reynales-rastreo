/**
 * Panel gerencial · Comercial y Logística (PG-03). Venta, salida, entrega y cobro son hechos distintos y nunca se reemplazan entre sí.
 * Los totales salen de los mismos cálculos de Control de facturación, Despachos de planta y Compromisos.
 */
import { fechaBo } from '../fechas.ts';
import type { Ciclo } from '../ciclo.ts';
import { agrupar, type FilaDespacho, type Totales } from '../despachos.ts';
import type { Compromiso } from '../existencias.ts';
import { CLASES_FACTURA, porRegularizar, totalesFacturacion, type FilaFactura } from '../facturacion.ts';
import { cifra, kgCelda, num, sinCifra, suma, type CeldaTabla, type Falta, type Indicador, type Seccion, type Tabla } from './modelo.ts';
import { cambio, textoTramo, type Periodo } from './periodo.ts';
import { diaLaPaz, type Pendiente } from '../trabajo.ts';

export interface DatosDespachos { filas: FilaDespacho[]; t: Totales; programado: number }
export interface DatosComercial {
  /** null: no se pudo leer; undefined: el usuario no tiene acceso. */
  facturas: FilaFactura[] | null | undefined; facturasPrevias: FilaFactura[] | null | undefined;
  despachos: DatosDespachos | null; despachosPrevios: DatosDespachos | null;
  compromisos: Compromiso[] | null; porFacturar: number | null; ciclos: Ciclo[] | null | undefined;
  oculto: { falta: Falta; nota: string } | null; hoy: string;
}

export interface VentaNeta { BOB: number; USD: number; documentos: number; porRegularizar: number }
/** Ventas netas: documentos vigentes menos notas de crédito. Las anuladas y las facturas sin fecha comprobada no suman. */
export function ventasNetas(filas: FilaFactura[]): VentaNeta {
  const t = totalesFacturacion(filas);
  const de = (m: 'BOB' | 'USD') => suma(t.filter((x) => x.moneda === m).map((x) => x.total - x.acreditado));
  return { BOB: de('BOB'), USD: de('USD'), documentos: suma(t.map((x) => x.documentos)), porRegularizar: filas.filter(porRegularizar).length };
}

export function indicadorVentas(d: Pick<DatosComercial, 'facturas' | 'facturasPrevias'>, p: Periodo): Indicador {
  const base = { id: 'ventas', nombre: 'Ventas netas', unidad: 'BOB' as const, certeza: 'documentos' as const, alcance: 'Facturas y notas de venta, menos notas de crédito', fuente: 'Control de facturación', corte: textoTramo(p), enlace: `/erp/ventas/facturacion?desde=${p.desde}&hasta=${p.hasta}` };
  if (d.facturas === undefined) return sinCifra(base, 'acceso', 'Su cargo no ve los montos de venta.');
  if (!d.facturas) return sinCifra(base, 'lectura', 'No se pudieron leer las ventas.');
  if (!d.facturas.length) return sinCifra(base, 'registro', 'No hay ventas registradas en el período.');
  const v = ventasNetas(d.facturas), a = d.facturasPrevias?.length ? ventasNetas(d.facturasPrevias) : null;
  return { ...base, valor: v.BOB, falta: v.porRegularizar ? 'validacion' : undefined, ademas: v.USD ? `y ${cifra(v.USD, 'USD')}` : undefined, tono: 'neutro',
    nota: v.porRegularizar ? `${v.porRegularizar} ${v.porRegularizar === 1 ? 'factura no suma: falta comprobar su fecha' : 'facturas no suman: falta comprobar su fecha'}.` : `${v.documentos} ${v.documentos === 1 ? 'documento' : 'documentos'}. Bolivianos y dólares no se suman.`,
    comparacion: cambio(v.BOB, a ? a.BOB : null, p) };
}

export function indicadorDespachos(d: Pick<DatosComercial, 'despachos' | 'despachosPrevios'>, p: Periodo): Indicador {
  const base = { id: 'despachos', nombre: 'Despachos', unidad: 'kg' as const, certeza: 'medido' as const, alcance: 'Camiones que salieron de planta', fuente: 'Despachos de planta', corte: textoTramo(p), enlace: `/reportes/despachos?desde=${p.desde}&hasta=${p.hasta}` };
  if (!d.despachos) return sinCifra(base, 'lectura', 'No se pudieron leer los despachos.');
  const t = d.despachos.t;
  if (!t.camiones) return sinCifra(base, 'registro', 'Ningún camión registró su salida en el período.');
  const a = d.despachosPrevios?.t.camiones ? d.despachosPrevios.t.toneladas * 1000 : null;
  return { ...base, valor: t.toneladas * 1000, certeza: t.sinTicket ? 'declarado' : 'medido', falta: t.sinTicket ? 'validacion' : undefined, alcance: `${cifra(t.camiones, 'camiones')} que salieron de planta`, tono: 'neutro',
    nota: t.sinTicket ? `${cifra(t.pesadas * 1000, 'kg')} pesados en balanza; ${cifra(t.previstas * 1000, 'kg')} sin ticket, según lo declarado.` : 'Todo pesado en balanza. Salir de planta no es entregar ni cobrar.',
    meta: d.despachos.programado > 0 ? `Programado ${cifra(d.despachos.programado * 1000, 'kg')}` : undefined, comparacion: cambio(t.toneladas * 1000, a, p) };
}

/** Parte de lo que falta cargar de las ventas que ya tiene un lote asignado (F05). Cada lote se asigna una sola vez. */
export function indicadorCobertura(d: Pick<DatosComercial, 'compromisos' | 'oculto'>): Indicador {
  const base = { id: 'cobertura-comercial', nombre: 'Ventas con producto asignado', unidad: '%' as const, certeza: 'libros' as const, alcance: 'De lo que falta cargar en pedidos y notas', fuente: 'Compromisos (F05)', corte: 'Situación actual', enlace: '/existencias/compromisos' };
  if (d.oculto) return sinCifra(base, d.oculto.falta, d.oculto.nota);
  if (!d.compromisos) return sinCifra(base, 'lectura', 'No se pudieron leer los compromisos.');
  const pide = suma(d.compromisos.map((c) => Number(c.reservado_kg) + Number(c.por_reservar_kg)));
  if (!pide) return sinCifra(base, 'registro', 'No hay ventas con producto por cargar.');
  const tiene = suma(d.compromisos.map((c) => Number(c.reservado_kg) + Number(c.disponible_kg))), v = Math.min(100, (tiene / pide) * 100);
  return { ...base, valor: v, nota: `${cifra(pide - Math.min(pide, tiene), 'kg')} de ${cifra(pide, 'kg')} todavía sin producto.`, tono: v >= 99.5 ? 'bien' : v >= 80 ? 'atencion' : 'alerta' };
}

function tablaCompromisos(d: DatosComercial): Tabla {
  const oculto = !!d.oculto;
  const filas = (d.compromisos ?? []).filter((c) => Number(c.reservado_kg) + Number(c.por_reservar_kg) > 0).sort((a, b) => a.fecha.localeCompare(b.fecha)).map((c): CeldaTabla[] => [
    { t: c.venta, enlace: c.tipo === 'pedido' ? `/pedidos/${c.id}` : undefined }, { t: c.cliente ?? 'Sin cliente' }, { t: c.producto }, { t: fechaBo(c.fecha), tono: c.fecha < d.hoy ? 'alerta' : undefined }, kgCelda(Number(c.reservado_kg) + Number(c.por_reservar_kg)),
    ...(oculto ? [] : [kgCelda(Number(c.reservado_kg) + Number(c.disponible_kg)), kgCelda(c.por_liberar_kg), kgCelda(c.por_producir_kg)]),
  ]);
  return {
    id: 'compromisos', titulo: 'Ventas por cargar y su producto', nota: oculto ? 'La parte de existencias está oculta mientras dure el conteo.' : 'Oferta contra demanda, con cada lote asignado una sola vez.',
    columnas: [{ t: 'Venta' }, { t: 'Cliente' }, { t: 'Producto' }, { t: 'Fecha' }, { t: 'Por cargar', der: true }, ...(oculto ? [] : [{ t: 'Con lote', der: true }, { t: 'Falta liberar', der: true }, { t: 'Falta producir', der: true }])],
    filas, vacio: 'No hay ventas con producto por cargar.', enlace: { t: 'Abrir compromisos', href: '/existencias/compromisos' },
  };
}

function tablaCiclo(cs: Ciclo[]): Tabla {
  return {
    id: 'ciclo', titulo: 'Pedidos: de lo pedido a lo cobrado', nota: 'Cada paso por separado: lo despachado no está entregado, y lo entregado no está cobrado.',
    columnas: [{ t: 'Pedido' }, { t: 'Cliente' }, { t: 'Entrega hasta' }, { t: 'Pedido', der: true }, { t: 'Salió', der: true }, { t: 'Entregado', der: true }, { t: 'Facturado', der: true }, { t: 'Cobrado', der: true }],
    filas: cs.filter((c) => !c.cerrado).sort((a, b) => a.entrega_hasta.localeCompare(b.entrega_hasta)).map((c) => [
      { t: c.codigo, enlace: `/pedidos/${c.id}` }, { t: c.cliente }, { t: fechaBo(c.entrega_hasta) }, kgCelda(num(c.pedido_kg)), kgCelda(num(c.despachado_kg)), kgCelda(num(c.entregado_kg)),
      !c.moneda ? { t: 'Sin venta registrada', v: null } : { t: cifra(Number(c.facturado), c.moneda), v: Number(c.facturado) }, !c.moneda ? { t: '—', v: null } : { t: cifra(Number(c.cobrado), c.moneda), v: Number(c.cobrado) },
    ]), vacio: 'No hay pedidos en curso.', enlace: { t: 'Abrir pedidos hasta el cobro', href: '/erp/ventas/ciclo' },
  };
}

function tablaMercado(fs: FilaFactura[]): Tabla {
  return {
    id: 'mercado', titulo: 'Ventas por mercado', columnas: [{ t: 'Mercado' }, { t: 'Documentos', der: true }, { t: 'Kilos', der: true }, { t: 'Vendido', der: true }, { t: 'Notas de crédito', der: true }, { t: 'Neto', der: true }],
    filas: totalesFacturacion(fs).map((t) => [{ t: `${CLASES_FACTURA[t.clase]}, ${t.moneda}` }, { t: String(t.documentos), v: t.documentos }, kgCelda(t.kg || null), { t: cifra(t.total, t.moneda), v: t.total }, { t: cifra(t.acreditado, t.moneda), v: t.acreditado }, { t: cifra(t.total - t.acreditado, t.moneda), v: t.total - t.acreditado }]),
    vacio: 'No hay ventas registradas en el período.', enlace: { t: 'Abrir control de facturación', href: '/erp/ventas/facturacion' },
  };
}

function tablaDespachos(d: DatosDespachos): Tabla {
  return {
    id: 'despachos', titulo: 'Despachos por producto', nota: 'Peso de balanza; lo que no tiene ticket va según lo declarado.', columnas: [{ t: 'Producto' }, { t: 'Camiones', der: true }, { t: 'Clientes', der: true }, { t: 'Toneladas', der: true }],
    filas: agrupar(d.filas, 'producto').map((g) => [{ t: g.nombre }, { t: String(g.camiones), v: g.camiones }, { t: String(g.clientes), v: g.clientes }, { t: `${g.toneladas.toLocaleString('es-BO', { maximumFractionDigits: 2 })} t`, v: Math.round(g.toneladas * 100) / 100 }]),
    vacio: 'Ningún camión registró su salida en el período.', enlace: { t: 'Abrir despachos', href: '/reportes/despachos' },
  };
}

/** Avisos vivos de un grupo de módulos: transporte, contratos, estiba, consultas. */
export function tablaAvisos(id: string, titulo: string, lista: Pendiente[], modulos: string[]): Tabla {
  return {
    id, titulo, nota: 'Los mismos pendientes de la bandeja, los vencidos primero.', columnas: [{ t: 'Pendiente' }, { t: 'Módulo' }, { t: 'Responsable' }, { t: 'Plazo' }],
    filas: lista.filter((p) => modulos.includes(p.modulo)).map((p) => [{ t: p.titulo, enlace: p.enlace }, { t: p.modulo }, { t: p.responsable, tono: p.porDesignar ? 'atencion' : undefined }, { t: p.vencido ? 'Fuera de plazo' : p.plazo ? fechaBo(p.plazo) : 'Sin plazo', tono: p.vencido ? 'alerta' : undefined }]),
    vacio: 'No hay avisos abiertos.',
  };
}

export function seccionesComercial(d: DatosComercial, p: Periodo, pendientes: Pendiente[]): Seccion[] {
  const f = d.porFacturar;
  const porFacturar: Indicador = f === null ? sinCifra({ id: 'por-facturar', nombre: 'Camiones sin factura', unidad: 'camiones', certeza: 'documentos', alcance: 'Salieron y todavía no se facturan', fuente: 'Por facturar', corte: 'Situación actual' }, d.facturas === undefined ? 'acceso' : 'lectura', d.facturas === undefined ? 'Su cargo no ve la facturación.' : 'No se pudo leer.')
    : { id: 'por-facturar', nombre: 'Camiones sin factura', valor: f, unidad: 'camiones', certeza: 'documentos', alcance: 'Salieron y todavía no se facturan', fuente: 'Por facturar', corte: 'Situación actual', enlace: '/erp/cobros/por-facturar', tono: f > 0 ? 'atencion' : 'bien' };
  return [
    { titulo: 'Ventas y despachos', indicadores: [indicadorVentas(d, p), indicadorDespachos(d, p), indicadorCobertura(d), porFacturar], tablas: [...(d.facturas ? [tablaMercado(d.facturas)] : []), ...(d.despachos ? [tablaDespachos(d.despachos)] : [])] },
    { titulo: 'Demanda y producto', tablas: [...(d.compromisos ? [tablaCompromisos(d)] : []), ...(d.ciclos ? [tablaCiclo(d.ciclos)] : [])] },
    { titulo: 'Transporte, contratos, estiba y consultas', tablas: [tablaAvisos('avisos-comercial', 'Avisos comerciales y logísticos', pendientes, ['Comercial y Ventas', 'Logística y Rastreo'])] },
  ];
}
export const ultimaVenta = (fs: FilaFactura[] | null | undefined) => fs?.length ? fechaBo([...fs].sort((a, b) => b.fecha_venta.localeCompare(a.fecha_venta))[0]!.fecha_venta) : null;
export const ultimaSalida = (d: DatosDespachos | null) => (d?.filas.length ? fechaBo(diaLaPaz([...d.filas].sort((a, b) => b.salida.localeCompare(a.salida))[0]!.salida)) : null);
