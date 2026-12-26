/**
 * Panel gerencial · Comercial y Logística (PG-03). Venta, salida, entrega y cobro son hechos distintos y nunca se reemplazan entre sí.
 * Los totales salen de los mismos cálculos de Control de facturación, Despachos de planta y Compromisos.
 */
import { fechaBo } from '../fechas.ts';
import type { Ciclo } from '../ciclo.ts';
import { agrupar, type FilaDespacho, type Totales } from '../despachos.ts';
import type { Compromiso } from '../existencias.ts';
import { coberturaPedidos, faltantePorFecha, tablaCobertura, tablaFaltantes, tablaPedidos, tablaPlazos, tablaProximas, totalCobertura, type Cubierto, type Existe, type PlanPanel } from './cobertura.ts';
import { CLASES_FACTURA, porRegularizar, totalesFacturacion, type FilaFactura } from '../facturacion.ts';
import { FALTA, cifra, kgCelda, num, sinCifra, suma, type Falta, type Grafico, type Indicador, type Seccion, type Tabla } from './modelo.ts';
import { cambio, textoTramo, type Periodo } from './periodo.ts';
import { diaLaPaz, type Pendiente } from '../trabajo.ts';

export interface DatosDespachos { filas: FilaDespacho[]; t: Totales; programado: number }
export interface DatosComercial {
  /** null: no se pudo leer; undefined: el usuario no tiene acceso. */
  facturas: FilaFactura[] | null | undefined; facturasPrevias: FilaFactura[] | null | undefined;
  despachos: DatosDespachos | null; despachosPrevios: DatosDespachos | null;
  compromisos: Compromiso[] | null;
  /** Plan aprobado y demanda, para proyectar. null: no se pudo leer; undefined: esta vista no lo pide. */
  plan?: PlanPanel | null; existencias?: Map<string, Existe> | null;
  /** Camiones con una factura vigente registrada en el ERP. null: no se pudo leer. */
  facturados?: Set<string> | null;
  /** Archivos cargados como factura en los viajes del período. null: no se pudieron leer. */
  adjuntos?: FacturaAdjunta[] | null;
  /** Kilos reservados por venta sobre lotes que Calidad detuvo después. null: no se pudo leer. */
  sinRespaldo?: Map<string, number> | null;
  porFacturar: PorFacturar | null; ciclos: Ciclo[] | null | undefined;
  oculto: { falta: Falta; nota: string } | null; hoy: string;
}

/** Archivo cargado en un viaje; sin camión, vale para todo el viaje. */
export interface FacturaAdjunta { mision_id: string; asignacion_id: string | null; numero: string | null; nombre_original: string | null }
/** Camiones de la lista «Por facturar»: salieron y nadie registró su factura. */
export interface PorFacturar { camiones: number; kg: number; ids: string[] }
export interface VentaNeta { BOB: number; USD: number; documentos: number; porRegularizar: number }
/** Ventas netas: documentos vigentes menos notas de crédito. Las anuladas y las facturas sin fecha comprobada no suman. */
export function ventasNetas(filas: FilaFactura[]): VentaNeta {
  const t = totalesFacturacion(filas);
  const de = (m: 'BOB' | 'USD') => suma(t.filter((x) => x.moneda === m).map((x) => x.total - x.acreditado));
  return { BOB: de('BOB'), USD: de('USD'), documentos: suma(t.map((x) => x.documentos)), porRegularizar: filas.filter(porRegularizar).length };
}

export function indicadorVentas(d: Pick<DatosComercial, 'facturas' | 'facturasPrevias'> & { porFacturar?: PorFacturar | null }, p: Periodo): Indicador {
  const base = { id: 'ventas', nombre: 'Ventas netas', unidad: 'BOB' as const, certeza: 'documentos' as const, alcance: 'Facturas y notas de venta, menos notas de crédito', fuente: 'Control de facturación', corte: textoTramo(p), enlace: `/erp/ventas/facturacion?desde=${p.desde}&hasta=${p.hasta}` };
  if (d.facturas === undefined) return sinCifra(base, 'acceso', 'Su cargo no ve los montos de venta.');
  if (!d.facturas) return sinCifra(base, 'lectura', 'No se pudieron leer las ventas.');
  if (!d.facturas.length) return sinCifra(base, 'registro', 'No hay ventas registradas en el período.');
  const v = ventasNetas(d.facturas), a = d.facturasPrevias?.length ? ventasNetas(d.facturasPrevias) : null, f = d.porFacturar, soloNotas = !d.facturas.some((x) => (x.clase === 'nacional' || x.clase === 'exportacion') && x.estado !== 'anulada');
  const nota = [soloNotas ? 'Solo notas de venta locales: no hay facturas nacionales ni de exportación registradas.' : `${v.documentos} ${v.documentos === 1 ? 'documento' : 'documentos'}.`,
    f && f.camiones > 0 ? `${cifra(f.camiones, 'camiones')} sin factura registrada: su venta no está en este total.` : '', v.porRegularizar ? `${v.porRegularizar} ${v.porRegularizar === 1 ? 'factura no suma: falta comprobar su fecha' : 'facturas no suman: falta comprobar su fecha'}.` : ''].filter(Boolean).join(' ');
  if (!v.documentos) return sinCifra(base, 'validacion', nota);
  return { ...base, valor: v.BOB, falta: v.porRegularizar || (f && f.camiones > 0) || f === null ? 'validacion' : undefined, ademas: v.USD ? `y ${cifra(v.USD, 'USD')}` : undefined, tono: 'neutro', nota, comparacion: d.facturasPrevias === null && p.previo ? 'No se pudo leer el tramo anterior' : cambio(v.BOB, a?.documentos ? a.BOB : null, p) };
}

/** Solo las notas de venta locales. No es la venta total: una exportación o una factura nacional van en Ventas netas. */
export function indicadorVentasLocales(d: Pick<DatosComercial, 'facturas' | 'facturasPrevias'> & { porFacturar?: PorFacturar | null }, p: Periodo): Indicador {
  const notas = (fs: FilaFactura[] | null | undefined) => fs?.filter((x) => x.clase === 'nota_con_factura' || x.clase === 'nota_sin_factura'), suyas = notas(d.facturas), i = indicadorVentas({ facturas: suyas ?? d.facturas as null | undefined, facturasPrevias: notas(d.facturasPrevias) ?? d.facturasPrevias as null | undefined }, p), f = d.porFacturar;
  const n = suyas ? ventasNetas(suyas).documentos : 0;
  return { ...i, id: 'ventas-locales', nombre: 'Ventas locales', alcance: 'Notas de venta locales, menos notas de crédito', ...(i.valor === null ? {} : { falta: f === null || (f && f.camiones > 0) ? 'validacion' as const : i.falta, meta: `${n} ${n === 1 ? 'nota' : 'notas'}`,
    nota: f && f.camiones > 0 ? `Las ventas totales están incompletas: ${cifra(f.camiones, 'camiones')} sin factura registrada.` : 'No incluye facturas nacionales ni exportaciones.' }) };
}

export function indicadorDespachos(d: Pick<DatosComercial, 'despachos' | 'despachosPrevios'>, p: Periodo): Indicador {
  const base = { id: 'despachos', nombre: 'Despachos', unidad: 'kg' as const, certeza: 'medido' as const, alcance: 'Camiones que salieron de planta', fuente: 'Despachos de planta', corte: textoTramo(p), enlace: `/reportes/despachos?desde=${p.desde}&hasta=${p.hasta}` };
  if (!d.despachos) return sinCifra(base, 'lectura', 'No se pudieron leer los despachos.');
  const t = d.despachos.t;
  if (!t.camiones) return sinCifra(base, 'registro', 'Ningún camión registró su salida en el período.');
  const a = d.despachosPrevios?.t.camiones ? d.despachosPrevios.t.toneladas * 1000 : null;
  return { ...base, valor: t.toneladas * 1000, certeza: !t.sinTicket ? 'medido' : t.pesadas > 0 ? 'mixto' : 'declarado', partes: t.sinTicket ? [{ certeza: 'medido', valor: t.pesadas * 1000, como: 'pesado en balanza' }, { certeza: 'declarado', valor: t.previstas * 1000, como: 'sin ticket de balanza' }] : undefined, falta: t.sinTicket ? 'validacion' : undefined, alcance: `${cifra(t.camiones, 'camiones')} que salieron de planta`, tono: 'neutro',
    nota: t.sinTicket ? 'Salir de planta no es entregar ni cobrar.' : 'Todo pesado en balanza. Salir de planta no es entregar ni cobrar.',
    meta: d.despachos.programado > 0 ? `Programado ${cifra(d.despachos.programado * 1000, 'kg')}` : undefined, comparacion: d.despachosPrevios === null && p.previo ? 'No se pudo leer el tramo anterior' : cambio(t.toneladas * 1000, a, p) };
}

/** Pedidos con su cobertura; null si no se puede mostrar. */
const cubiertos = (d: Pick<DatosComercial, 'compromisos' | 'oculto' | 'plan' | 'hoy' | 'sinRespaldo' | 'existencias'>): Cubierto[] | null => (d.oculto || !d.compromisos ? null : coberturaPedidos(d.compromisos, d.plan ?? SIN_PLAN, d.hoy, d.sinRespaldo ?? undefined, !!d.plan, d.existencias ?? undefined));
const SIN_PLAN: PlanPanel = { aprobado: null, diasLiberacion: new Map(), producidoHoy: new Map(), bases: new Map(), demanda: [] };

const sinDefinir = (n: number) => `Provisional: ${n === 1 ? 'un pedido no tiene' : `${n} pedidos no tienen`} presentación definida.`;
/** Parte de lo que falta cargar que ya está en sacos y asignada (F05). Lo demás no es todo por producir: la nota lo reparte. */
export function indicadorCobertura(d: Pick<DatosComercial, 'compromisos' | 'oculto'> & Partial<Pick<DatosComercial, 'plan' | 'hoy' | 'sinRespaldo' | 'existencias'>>): Indicador {
  const base = { id: 'cobertura-comercial', nombre: 'Pedidos con producto en sacos', unidad: '%' as const, certeza: 'libros' as const, alcance: 'De lo que falta cargar en pedidos y notas', fuente: 'Compromisos (F05)', corte: 'Situación actual', enlace: '/existencias/compromisos' };
  if (d.oculto) return sinCifra(base, d.oculto.falta, d.oculto.nota);
  if (!d.compromisos) return sinCifra(base, 'lectura', 'No se pudieron leer los compromisos.');
  const t = totalCobertura(coberturaPedidos(d.compromisos, d.plan ?? SIN_PLAN, d.hoy ?? '', d.sinRespaldo ?? undefined, true, d.existencias ?? undefined));
  if (!t.pide) return sinCifra(base, 'registro', 'No hay ventas con producto por cargar.');
  const v = Math.min(100, (t.sacos / t.pide) * 100), resto = [t.envasar > 0 && `${cifra(t.envasar, 'kg')} por envasar`, t.liberar > 0 && `${cifra(t.liberar, 'kg')} por liberar`, t.plan + t.sinPlan > 0 && `${cifra(t.plan + t.sinPlan, 'kg')} por producir`].filter(Boolean);
  return { ...base, valor: v, meta: `${cifra(t.sacos, 'kg')} de ${cifra(t.pide, 'kg')}`, falta: t.sinPresentacion ? 'validacion' : undefined, nota: [resto.length ? `Falta: ${resto.join(', ')}.` : '', t.sinPresentacion ? sinDefinir(t.sinPresentacion) : ''].filter(Boolean).join(' ') || undefined, tono: v >= 99.5 ? 'bien' : v >= 80 ? 'atencion' : 'alerta' };
}
/** Las cuatro situaciones que no se deben confundir: disponible inmediatamente, requiere envasado, pendiente de Calidad y producción futura (con y sin plan). */
function indicadoresCobertura(d: DatosComercial): Indicador[] {
  const base = (id: string, nombre: string, alcance: string) => ({ id, nombre, unidad: 'kg' as const, certeza: 'libros' as const, alcance, fuente: 'Compromisos (F05) y plan aprobado', corte: 'Situación actual', enlace: '/existencias/compromisos' });
  const xs = cubiertos(d);
  if (!xs) return [];
  const t = totalCobertura(xs), sinPlan = !d.plan?.aprobado;
  return [
    { ...base('cubre-hoy', 'Disponible inmediatamente', 'Liberado y envasado, asignado a pedidos'), valor: t.sacos, meta: `De ${cifra(t.pide, 'kg')} por cargar`, falta: t.sinPresentacion ? 'validacion' : undefined, nota: t.sinPresentacion ? sinDefinir(t.sinPresentacion) : undefined, tono: 'neutro' },
    { ...base('cubre-envasando', 'Requiere envasado', 'Liberado, a granel y con pedido'), valor: t.envasar, falta: t.sinPresentacion ? 'validacion' : undefined, tono: 'neutro' },
    { ...base('cubre-liberando', 'Pendiente de Calidad', 'Producido y con pedido; no se carga hasta liberarlo'), valor: t.liberar, tono: t.liberar > 0 ? 'atencion' : 'neutro' },
    d.plan === null ? sinCifra(base('cubre-plan', 'Producción futura, en el plan', 'Proyección con el plan aprobado'), 'lectura', 'No se pudo leer el plan.')
      : sinPlan ? sinCifra(base('cubre-plan', 'Producción futura, en el plan', 'Proyección con el plan aprobado'), 'registro', 'No hay plan aprobado.') : { ...base('cubre-plan', 'Producción futura, en el plan', 'Proyección con el plan aprobado'), certeza: 'calculado', valor: t.plan, falta: 'validacion', nota: 'Vale si el plan se cumple y Calidad libera a tiempo.', tono: 'neutro' },
    d.plan === null && t.sinPlan > 0 ? sinCifra(base('sin-plan', 'Producción futura, sin plan', 'Por producir y fuera del plan aprobado'), 'lectura', `${cifra(t.sinPlan, 'kg')} por producir: no se pudo leer si están en el plan.`)
      : { ...base('sin-plan', 'Producción futura, sin plan', 'Por producir y fuera del plan aprobado'), certeza: 'calculado', valor: t.sinPlan, tono: t.sinPlan > 0 ? 'alerta' : 'bien' },
    { ...base('en-riesgo', 'Pedidos en riesgo', 'Vencidos, sin plan o que llegan tarde'), unidad: 'casos', certeza: 'calculado', valor: t.alto, meta: `De ${t.pedidos} por cargar`, tono: t.alto > 0 ? 'alerta' : 'bien' },
  ];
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

const PAIS = (p: string | null) => (p === 'BO' ? 'mercado nacional' : p ? 'exportación' : 'sin país anotado');
/** Lo registrado y lo que falta registrar, mercado por mercado. Un mercado sin documentos no vendió cero: nadie registró sus facturas. */
function tablaMercado(d: DatosComercial): Tabla {
  const fs = d.facturas ?? [], ts = totalesFacturacion(fs), ids = new Set(d.porFacturar?.ids ?? []), salieron = d.despachos?.filas ?? [];
  const vacias = (['nacional', 'exportacion'] as const).filter((c) => !ts.some((t) => t.clase === c)).map((c) => [{ t: CLASES_FACTURA[c] }, { t: 'Ninguno', v: null }, { t: FALTA.registro, v: null }, { t: FALTA.registro, v: null }, { t: '—', v: null }, { t: FALTA.registro, v: null }]);
  const grupo = (xs: typeof salieron, que: string) => [...new Set(xs.map((x) => PAIS(x.pais)))].sort().map((m) => { const g = xs.filter((x) => PAIS(x.pais) === m); return [{ t: `Camiones, ${m}: ${que}` }, { t: `${cifra(g.length, 'camiones')}`, v: g.length }, kgCelda(suma(g.map((x) => x.toneladas)) * 1000), { t: 'Monto desconocido', v: null }, { t: '—', v: null }, { t: 'Monto desconocido', v: null, tono: 'atencion' as const }]; });
  return {
    id: 'mercado', titulo: 'Ventas registradas y ventas que faltan registrar', nota: 'Un camión que salió y no tiene su factura registrada es una venta que no figura en los montos: no vale cero.', columnas: [{ t: 'Mercado' }, { t: 'Documentos', der: true }, { t: 'Kilos', der: true }, { t: 'Vendido', der: true }, { t: 'Notas de crédito', der: true }, { t: 'Neto', der: true }],
    filas: [...ts.map((t) => [{ t: `${CLASES_FACTURA[t.clase]}, ${t.moneda}` }, { t: String(t.documentos), v: t.documentos }, kgCelda(t.kg || null), { t: cifra(t.total, t.moneda), v: t.total }, { t: cifra(t.acreditado, t.moneda), v: t.acreditado }, { t: cifra(t.total - t.acreditado, t.moneda), v: t.total - t.acreditado }]), ...vacias,
      ...(d.porFacturar ? [...grupo(salieron.filter((x) => ids.has(x.id)), 'en la lista por facturar'), ...grupo(salieron.filter((x) => !ids.has(x.id) && !x.factura), 'sin factura y fuera de esa lista'), ...grupo(salieron.filter((x) => !ids.has(x.id) && !!x.factura), 'con número de factura anotado en el viaje, sin su monto')] : [])],
    vacio: 'No hay ventas registradas en el período.', enlace: { t: 'Abrir control de facturación', href: '/erp/ventas/facturacion' },
  };
}
/** Ventas netas por día de venta, en bolivianos. Un día sin documentos queda sin barra: no hay registro. */
export function graficoVentas(d: Pick<DatosComercial, 'facturas'>): Grafico | null {
  if (!d.facturas?.length) return null;
  const dias = new Map<string, FilaFactura[]>();
  for (const f of d.facturas) dias.set(f.fecha_venta, [...(dias.get(f.fecha_venta) ?? []), f]);
  return { id: 'ventas-dia', titulo: 'Ventas netas por día', nota: `Solo documentos registrados, en bolivianos.${[...dias.values()].some((xs) => { const v = ventasNetas(xs); return v.USD > 0 && !v.BOB; }) ? ' Un día en cero tuvo ventas solo en dólares.' : ''}${dias.size > 31 ? ' Se muestran los últimos 31 días con ventas.' : ''}`, unidad: 'BOB', real: 'Venta neta', meta: null, puntos: [...dias].sort(([a], [b]) => a.localeCompare(b)).slice(-31).map(([f, xs]) => { const v = ventasNetas(xs); return { etiqueta: fechaBo(f), real: v.documentos ? v.BOB : null, meta: null }; }) };
}

export type EstadoFactura = 'registrada' | 'adjunta' | 'anotada' | 'verificar' | 'pendiente';
export const ESTADO_FACTURA: Record<EstadoFactura, { t: string; que: string }> = {
  registrada: { t: 'Documento tributario registrado', que: 'La factura vigente está en el ERP, con su número y su monto' },
  adjunta: { t: 'Archivo adjunto, sin verificar', que: 'El camión tiene un archivo cargado como factura. Nadie comprobó que sea la suya ni registró su monto' },
  anotada: { t: 'Solo número anotado', que: 'El viaje tiene un número escrito, sin archivo de ese camión. No es un documento tributario' },
  verificar: { t: 'Estado por verificar', que: 'Salió y no hay número ni archivo. No prueba que no se emitió: hay que preguntar' },
  pendiente: { t: 'Pendiente de emisión', que: 'Todavía no salió de planta y no tiene número' },
};
/** Un número anotado de verdad: «0», «s/n» o «sin factura» no son un número. */
const conNumero = (n: string | null | undefined) => /[1-9]/.test(n ?? '') && !/sin\s+fact|s\/n/i.test(n ?? '');
type CamionFactura = { id: string; mision_id?: string; factura: string | null; salida: string | null };
const suyos = (x: CamionFactura, adjuntos: FacturaAdjunta[]) => adjuntos.filter((a) => (a.asignacion_id ? a.asignacion_id === x.id : a.mision_id === x.mision_id));
/** La falta de registro nunca se toma como prueba de que no se facturó, ni un número escrito como prueba de que sí. */
export const estadoFactura = (x: CamionFactura, facturados: Set<string>, adjuntos: FacturaAdjunta[] = []): EstadoFactura => (facturados.has(x.id) ? 'registrada' : suyos(x, adjuntos).length ? 'adjunta' : conNumero(x.factura) ? 'anotada' : x.salida ? 'verificar' : 'pendiente');
export function tablaFacturas(filas: FilaDespacho[], facturados: Set<string>, adjuntos: FacturaAdjunta[] | null = []): Tabla {
  return {
    id: 'facturas-camion', titulo: 'Camiones según su factura', nota: `Son los camiones que salieron en el período. Un viaje de varios camiones puede llevar un solo número de factura.${adjuntos ? '' : ' No se pudieron leer los archivos adjuntos: esos camiones figuran como solo número anotado.'}`, columnas: [{ t: 'Estado' }, { t: 'Camiones', der: true }, { t: 'Kilos', der: true }, { t: 'Qué significa' }],
    filas: (Object.keys(ESTADO_FACTURA) as EstadoFactura[]).map((k) => { const g = filas.filter((x) => estadoFactura(x, facturados, adjuntos ?? []) === k); return [{ t: ESTADO_FACTURA[k].t }, { t: cifra(g.length, 'camiones'), v: g.length, tono: g.length && k !== 'registrada' && k !== 'pendiente' ? 'atencion' as const : undefined }, kgCelda(suma(g.map((x) => x.toneladas)) * 1000), { t: ESTADO_FACTURA[k].que }]; }),
    vacio: 'Ningún camión registró su salida en el período.', enlace: { t: 'Abrir camiones por facturar', href: '/erp/cobros/por-facturar' },
  };
}
/** Números escritos en un viaje: «69-72» nombra dos. Un número de nota de venta o «0» no cuenta. */
export const numerosFactura = (t: string | null | undefined): string[] => (conNumero(t) ? [...new Set((t!.match(/\d+(?:\/\d+)?/g) ?? []).filter((x) => /[1-9]/.test(x)))] : []);
/** Número que dice el nombre del archivo: «FACTURA COMERCIAL 69.pdf», «FACT.73.pdf», «Boleta_228_F.74.pdf». */
export const numeroArchivo = (n: string | null | undefined): string | null => /(?:^|[^a-z])f(?:act(?:ura)?)?\.?\s*(?:comercial)?\s*[-.]?\s*(\d+)/i.exec(n ?? '')?.[1] ?? null;
/** Camión por camión, con lo que hay que revisar: un número usado con dos clientes o un archivo de otra factura. Solo señala: no corrige nada. */
export function tablaListadoFacturas(filas: FilaDespacho[], facturados: Set<string>, adjuntos: FacturaAdjunta[]): Tabla {
  const clientes = new Map<string, Set<string>>();
  for (const x of filas) for (const n of numerosFactura(x.factura)) clientes.set(n, (clientes.get(n) ?? new Set()).add(x.cliente));
  const revisar = (x: FilaDespacho) => {
    const ns = numerosFactura(x.factura), archivos = [...new Set(suyos(x, adjuntos).map((a) => numeroArchivo(a.nombre_original)).filter((n): n is string => !!n && ns.length > 0 && !ns.includes(n)))];
    return [...ns.filter((n) => clientes.get(n)!.size > 1).map((n) => `La ${n} figura con ${clientes.get(n)!.size} clientes`), ...archivos.map((n) => `El archivo dice ser la ${n}`)].join('. ');
  };
  return {
    id: 'facturas-listado', titulo: 'Camiones y su factura, uno por uno', plegada: true, nota: 'El número anotado en el viaje y el archivo adjunto no son una factura verificada. La comprobación es de Finanzas, contra el documento emitido.',
    columnas: [{ t: 'Salida' }, { t: 'Camión' }, { t: 'Cliente' }, { t: 'Viaje' }, { t: 'Kilos', der: true }, { t: 'Número anotado' }, { t: 'Estado' }, { t: 'Revisar' }],
    filas: [...filas].sort((a, b) => a.salida.localeCompare(b.salida)).map((x) => { const e = estadoFactura(x, facturados, adjuntos), r = revisar(x); return [{ t: fechaBo(diaLaPaz(x.salida)) }, { t: x.placa ?? 'Sin placa' }, { t: x.cliente }, { t: x.mision, enlace: `/misiones/${x.mision_id}` }, kgCelda(x.toneladas * 1000), conNumero(x.factura) ? { t: x.factura! } : { t: 'Ninguno' }, { t: ESTADO_FACTURA[e].t, tono: e === 'verificar' ? 'atencion' as const : undefined }, { t: r || '—', tono: r ? 'atencion' as const : undefined }]; }),
    vacio: 'Ningún camión registró su salida en el período.', enlace: { t: 'Abrir camiones por facturar', href: '/erp/cobros/por-facturar' },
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

export function indicadorPorFacturar(d: Pick<DatosComercial, 'porFacturar' | 'facturas'>): Indicador {
  const f = d.porFacturar;
  return f === null ? sinCifra({ id: 'por-facturar', nombre: 'Camiones sin factura registrada', unidad: 'camiones', certeza: 'documentos', alcance: 'Salieron y su factura no está en el ERP', fuente: 'Por facturar', corte: 'Situación actual' }, d.facturas === undefined ? 'acceso' : 'lectura', d.facturas === undefined ? 'Su cargo no ve la facturación.' : 'No se pudo leer.')
    : { id: 'por-facturar', nombre: 'Camiones sin factura registrada', valor: f.camiones, unidad: 'camiones', certeza: 'documentos', alcance: 'Salieron y su factura no está en el ERP', nota: f.camiones > 0 ? 'No prueba que no se facturó: puede faltar el registro.' : undefined, fuente: 'Por facturar', corte: 'Situación actual', enlace: '/erp/cobros/por-facturar', ademas: f.kg > 0 ? cifra(f.kg, 'kg') : undefined, tono: f.camiones > 0 ? 'atencion' : 'bien' };
}

export function seccionesComercial(d: DatosComercial, p: Periodo, pendientes: Pendiente[]): Seccion[] {
  const xs = cubiertos(d);
  return [
    { titulo: 'Ventas y despachos', indicadores: [indicadorVentas(d, p), indicadorDespachos(d, p), indicadorPorFacturar(d)], graficos: [graficoVentas(d)].filter((g): g is Grafico => !!g), tablas: [...(d.facturas ? [tablaMercado(d)] : []), ...(d.despachos && d.facturados ? [tablaFacturas(d.despachos.filas, d.facturados, d.adjuntos), ...(d.adjuntos ? [tablaListadoFacturas(d.despachos.filas, d.facturados, d.adjuntos)] : [])] : []), ...(d.despachos ? [tablaDespachos(d.despachos)] : [])] },
    { titulo: 'Pedidos y producto', nota: d.oculto?.nota, indicadores: [indicadorCobertura(d), ...indicadoresCobertura(d)], tablas: [...(d.compromisos ? [tablaProximas(xs ?? coberturaPedidos(d.compromisos, { ...SIN_PLAN, plazos: d.plan?.plazos }, d.hoy), d.hoy, !!d.oculto, d.plan?.plazos)] : []), ...(xs ? [tablaCobertura(xs, d.hoy)] : []), ...(d.compromisos ? [tablaPedidos(xs ?? coberturaPedidos(d.compromisos, SIN_PLAN, d.hoy), !!d.oculto)] : []), ...(d.compromisos && d.plan?.plazos ? [tablaPlazos(xs ?? coberturaPedidos(d.compromisos, { ...SIN_PLAN, plazos: d.plan.plazos }, d.hoy), d.plan.plazos)] : []),
      ...(!d.oculto && d.plan && d.existencias ? [tablaFaltantes(faltantePorFecha(d.plan, d.existencias, d.hoy), d.plan)] : []), ...(d.ciclos ? [tablaCiclo(d.ciclos)] : [])] },
    { titulo: 'Transporte, contratos, estiba y consultas', tablas: [tablaAvisos('avisos-comercial', 'Avisos comerciales y logísticos', pendientes, ['Comercial y Ventas', 'Logística y Rastreo'])] },
  ];
}
export const ultimaVenta = (fs: FilaFactura[] | null | undefined) => fs?.length ? fechaBo([...fs].sort((a, b) => b.fecha_venta.localeCompare(a.fecha_venta))[0]!.fecha_venta) : null;
export const ultimaSalida = (d: DatosDespachos | null) => (d?.filas.length ? fechaBo(diaLaPaz([...d.filas].sort((a, b) => b.salida.localeCompare(a.salida))[0]!.salida)) : null);
