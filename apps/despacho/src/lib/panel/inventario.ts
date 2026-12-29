/**
 * Panel gerencial · Inventario y Calidad (PG-02). Un saldo en libros no es producto comprobado. Con un conteo físico abierto,
 * quien puede contar no ve ningún saldo en ninguna parte del panel; si no se sabe si hay conteo, tampoco (falla cerrado).
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import type { Confiabilidad } from '../confiabilidad.ts';
import { textoCobertura } from '../confiabilidad.ts';
import type { Compromiso, Existencia } from '../existencias.ts';
import { estadoSilo, resumenSilos, type ExistenciasSilos, type SiloExistencia } from '../existenciasSilos.ts';
import { nombrePresentacion } from '../lotes.ts';
import { esBigBag, sinPresentacion } from './cobertura.ts';
import { kgDe, repartir } from './repartoPT.ts';
import type { CoberturaMP } from '../planMateriaPrima.ts';
import { cifra, kgCelda, num, sinCifra, suma, type CeldaTabla, type Falta, type Indicador, type Seccion, type Tabla } from './modelo.ts';

export interface DatosInventario {
  silos: ExistenciasSilos | null; confiabilidad: Confiabilidad | null; existencias: Existencia[] | null; compromisos: Compromiso[] | null; materias: CoberturaMP[] | null;
  /** Producto base de cada producto, para no contar dos veces una variante. */
  bases: Map<string, string>; nombres: Map<string, string>;
  /** Puede contar: con un conteo abierto no ve saldos. */
  cuenta: boolean;
  leido: string;
}

/** ¿Hay que ocultar los saldos? null: se pueden mostrar. */
export function saldosOcultos(d: Pick<DatosInventario, 'silos' | 'cuenta'>): { falta: Falta; nota: string } | null {
  if (!d.silos) return { falta: 'lectura', nota: 'No se pudo comprobar si hay un conteo físico abierto. Los saldos no se muestran por seguridad.' };
  if (d.silos.silos === null || (d.silos.conteo_abierto && d.cuenta)) return { falta: 'conteo', nota: 'Hay un conteo físico abierto: el conteo es a ciegas y los saldos vuelven al cerrarlo.' };
  return null;
}

const corte = (d: DatosInventario) => `Saldo al ${fechaHoraBo(d.silos?.calculado_en ?? d.leido)}`;
const esGranel = (e: Pick<Existencia, 'presentacion'>) => e.presentacion === 'granel';

/**
 * El camino completo desde la existencia total hasta lo disponible para vender de nuevo. Los estados de cada lote son excluyentes:
 * total = sin liberar + en carga + reservado + liberado sin reserva. Nada se resta dos veces.
 */
export interface Escalera { total: number; granel: number; envasado: number; retenido: number; analisis: number; produccion: number; otros: number; carga: number; reservado: number; sinReserva: number; granelLiberado: number; sacosLiberados: number; asignado: number; libre: number; envasar: number; liberar: number; granelLibre: number; liberarLibre: number }
export function escalera(ex: Existencia[], co: Compromiso[], bases: Map<string, string>, nombres: Map<string, string>): Escalera {
  const de = (f: (e: Existencia) => boolean, k: 'fisico_kg' | 'retenido_kg' | 'reservado_kg' | 'disponible_kg' | 'en_carga_kg') => suma(ex.filter(f).map((e) => Number(e[k]))), todo = () => true;
  const ds = disponibles(ex, co, bases, nombres), partes = repartir(ex, co, bases).pedidos.flatMap((p) => p.tramos), sinLiberar = de(todo, 'retenido_kg'), analisis = de((e) => e.impedimento === 'En análisis', 'retenido_kg'), produccion = de((e) => e.impedimento === 'En producción', 'retenido_kg'), retenido = de((e) => e.impedimento === null || e.impedimento === 'Retenido', 'retenido_kg');
  const envasar = suma(ds.map((d) => d.envasar + d.granelBig)), liberar = suma(partes.map((t) => kgDe(t.espera))), granelLiberado = suma(ds.map((d) => d.granel));
  return { total: de(todo, 'fisico_kg'), granel: de(esGranel, 'fisico_kg'), envasado: de((e) => !esGranel(e), 'fisico_kg'), retenido, analisis, produccion, otros: sinLiberar - retenido - analisis - produccion, carga: de(todo, 'en_carga_kg'), reservado: de(todo, 'reservado_kg'), sinReserva: de(todo, 'disponible_kg'),
    granelLiberado, sacosLiberados: suma(ds.map((d) => d.liberado)), asignado: suma(ds.map((d) => Math.min(d.liberado, d.comprometido))), libre: suma(ds.map((d) => d.libre)), envasar, liberar,
    granelLibre: suma(ds.map((d) => Math.max(0, d.granel - d.envasar - d.granelPedido - d.granelBig))), liberarLibre: Math.max(0, analisis + produccion - liberar) };
}

export interface Disponible { base: string; producto: string; liberado: number; comprometido: number; libre: number; granel: number; /** Del granel, lo que espera una venta en sacos. */ envasar: number; /** Del granel, lo vendido a granel. */ granelPedido: number; /** Lo que F05 da por producir en big bags: si hay granel, sale de ahí. */ granelBig: number }
/**
 * Disponible para vender por producto: lo liberado y en sacos, sin reservas ni cargas en curso, menos lo que ya tiene asignado cada
 * compromiso. La base reparte cada lote una sola vez entre las ventas, así que nada se descuenta dos veces. El granel va aparte: hay que envasarlo.
 */
export function disponibles(ex: Existencia[], co: Compromiso[], bases: Map<string, string>, nombres: Map<string, string>): Disponible[] {
  const m = new Map<string, Disponible>();
  const de = (id: string, nombre: string) => {
    const base = bases.get(id) ?? id;
    let x = m.get(base);
    if (!x) m.set(base, x = { base, producto: nombres.get(base) ?? nombre, liberado: 0, comprometido: 0, libre: 0, granel: 0, envasar: 0, granelPedido: 0, granelBig: 0 });
    return x;
  };
  for (const e of ex) { const x = de(e.producto_id, e.producto); if (esGranel(e)) x.granel += Number(e.disponible_kg) || 0; else x.liberado += Number(e.disponible_kg) || 0; }
  // El mismo reparto de Resumen, Terminados y Compromisos: cada porción de un lote le toca a una sola venta.
  for (const { c, tramos } of repartir(ex, co, bases).pedidos) if (c.producto_id) { const x = de(c.producto_id, c.producto), s = (k: 'listo' | 'granel') => suma(tramos.map((t) => kgDe(t[k]))); if (esGranel({ presentacion: c.presentacion ?? '' })) x.granelPedido += s('listo'); else x.comprometido += s('listo'); if (esBigBag(c)) x.granelBig += s('granel'); else x.envasar += s('granel'); }
  return [...m.values()].map((x) => ({ ...x, libre: Math.max(0, x.liberado - x.comprometido) })).sort((a, b) => b.libre - a.libre || a.producto.localeCompare(b.producto, 'es'));
}

/** Lo libre después de lo que no se puede comprobar, si se leyeron los lotes: los mismos números del Resumen y de Terminados. `condicionado` es lo que podría tomar un pedido sin clase o presentación. */
export interface Confirmado { min: number; max: number; condicionado: number; dudas: string[] }
export function indicadorDisponible(d: DatosInventario, confirmado?: Confirmado): Indicador {
  const base = { id: 'disponible', nombre: 'Inventario disponible', unidad: 'kg' as const, certeza: 'libros' as const, alcance: 'Para ventas nuevas: liberado, en sacos y sin comprometer', fuente: 'Existencias y compromisos', corte: corte(d), enlace: '/existencias' };
  const o = saldosOcultos(d);
  if (o) return sinCifra(base, o.falta, o.nota);
  if (!d.existencias || !d.compromisos) return sinCifra(base, 'lectura', 'No se pudieron leer las existencias o los compromisos.');
  if (!d.existencias.length) return sinCifra(base, 'registro', 'No hay lotes con saldo en libros.');
  const x = escalera(d.existencias, d.compromisos, d.bases, d.nombres);
  // Un pedido sin presentación puede tomar sacos o granel: aquí se descuenta de los sacos y la cifra queda provisional hasta que alguien la defina.
  const sinPres = d.compromisos.filter(sinPresentacion).length;
  const nota = [confirmado && confirmado.condicionado > 0.05 ? `Por validar, hasta ${cifra(confirmado.max, 'kg')}: depende de lo que acepten los pedidos sin especificar.` : x.libre === 0 && x.sacosLiberados > 0 ? 'Todo lo liberado en sacos ya está asignado a pedidos.' : '', x.granelLiberado > 0 ? `Del granel liberado (${cifra(x.granelLiberado, 'kg')}), ${x.granelLibre > 0 ? `${cifra(x.granelLibre, 'kg')} no tienen pedido` : 'todo tiene pedido'}.` : '', sinPres ? `Provisional: ${sinPres === 1 ? 'hay un pedido' : `hay ${sinPres} pedidos`} sin presentación definida.` : '', confirmado && x.libre - confirmado.min > 0.05 ? `Sin confirmar, ${cifra(x.libre - confirmado.min, 'kg')} más: ${confirmado.dudas.join('; ')}.` : ''].filter(Boolean).join(' ');
  return { ...base, valor: confirmado?.min ?? x.libre, falta: verificado(d) && !sinPres && !confirmado?.dudas.length ? undefined : 'validacion', nota: nota || undefined, meta: `De ${cifra(x.total, 'kg')} en libros`, tono: 'neutro' };
}
/** Todo el producto terminado que dicen los libros, en un solo total. No es lo que se puede vender. */
export function indicadorTerminado(d: DatosInventario): Indicador {
  const base = { id: 'terminado', nombre: 'Producto terminado', unidad: 'kg' as const, certeza: 'libros' as const, alcance: 'A granel y envasado, liberado o no', fuente: 'Existencias', corte: corte(d), enlace: '/inicio?vista=inventario' }, o = saldosOcultos(d);
  if (o) return sinCifra(base, o.falta, o.nota);
  if (!d.existencias) return sinCifra(base, 'lectura', 'No se pudieron leer las existencias.');
  if (!d.existencias.length) return sinCifra(base, 'registro', 'No hay lotes con saldo en libros.');
  const de = (f: (e: Existencia) => boolean, k: 'fisico_kg' | 'retenido_kg') => suma(d.existencias!.filter(f).map((e) => Number(e[k]))), granel = de(esGranel, 'fisico_kg'), total = de(() => true, 'fisico_kg'), sin = de(() => true, 'retenido_kg');
  return { ...base, valor: total, falta: verificado(d) ? undefined : 'validacion', meta: `${cifra(granel, 'kg')} a granel`, nota: sin > 0 ? `${cifra(sin, 'kg')} sin liberar por Calidad.` : undefined, tono: 'neutro' };
}
const verificado = (d: DatosInventario) => !!d.confiabilidad && Number(d.confiabilidad.cobertura.pendientes) === 0 && Number(d.confiabilidad.cobertura.verificado_kg) >= Number(d.confiabilidad.cobertura.teorico_kg);

/** Qué parte de las existencias comprobó alguien contando. Es un porcentaje: no revela saldos. */
export function indicadorCobertura(d: DatosInventario): Indicador {
  const base = { id: 'cobertura', nombre: 'Existencias comprobadas', unidad: '%' as const, certeza: 'medido' as const, alcance: 'Contado en planta en los últimos 7 días', fuente: 'Confiabilidad de inventarios', corte: d.confiabilidad ? `Al ${fechaHoraBo(d.confiabilidad.corte)}` : corte(d), enlace: '/produccion/confiabilidad' };
  const o = saldosOcultos(d);
  if (o) return sinCifra(base, o.falta, o.nota);
  if (!d.confiabilidad) return sinCifra(base, 'lectura', 'No se pudo leer la confiabilidad.');
  const c = d.confiabilidad.cobertura;
  if (c.pct == null) return sinCifra(base, 'insuficiente', 'No hay existencias en libros.');
  const v = Number(textoCobertura(c).replace(/[^\d]/g, ''));
  return { ...base, valor: v, nota: `${c.pendientes} ${c.pendientes === 1 ? 'caso' : 'casos'} por revisar.`, tono: v >= 95 ? 'bien' : v >= 60 ? 'atencion' : 'alerta' };
}

const FISICO: Record<string, string> = { conteo: 'Conteo', cierre: 'Declarado vacío' };
export function tablaSilos(s: SiloExistencia[], ahora: string): Tabla {
  const filas = s.map((x): CeldaTabla[] => {
    const e = estadoSilo(x, s, ahora), dias = x.control ? Math.floor((Date.parse(ahora) - Date.parse(x.control.en)) / 86_400_000) : null;
    return [
      { t: x.codigo }, kgCelda(num(x.saldo_kg)),
      x.control ? { t: `${FISICO[x.control.tipo] ?? x.control.tipo}: ${cifra(Number(x.control.fisico_kg), 'kg')}, ${fechaBo(x.control.en)}`, v: Number(x.control.fisico_kg) } : { t: 'Nunca se contó', v: null, tono: 'alerta' },
      dias === null ? { t: 'Sin respaldo', v: null, tono: 'neutro' } : { t: cifra(dias, 'días'), v: dias, tono: dias > 7 ? 'atencion' : undefined },
      x.capacidad_kg ? { t: `${cifra(Number(x.capacidad_kg), 'kg')}, ${x.capacidad_tipo}`, v: Number(x.capacidad_kg) } : { t: 'Pendiente de registro', v: null },
      e.ocupacion_pct === null ? { t: 'Información insuficiente', v: null } : { t: cifra(e.ocupacion_pct, '%'), v: Math.round(e.ocupacion_pct * 10) / 10, tono: e.exceso_kg > 0 ? 'alerta' : e.ocupacion_pct >= 90 ? 'atencion' : undefined },
      e.exceso_kg > 0 ? { t: `${cifra(e.exceso_kg, 'kg')} sin ubicación conocida`, v: Math.round(e.exceso_kg), tono: 'alerta' } : { t: 'No', v: 0 },
      { t: `${e.confianza.nivel}. ${e.confianza.motivo}` },
    ];
  });
  return {
    id: 'silos', titulo: 'Silos de harina', nota: 'El saldo en libros no es harina comprobada. Lo que pasa la capacidad está en alguna parte de la planta: no se descuenta de otro silo.',
    columnas: [{ t: 'Silo' }, { t: 'Saldo en libros', der: true }, { t: 'Último control físico', der: true }, { t: 'Antigüedad', der: true }, { t: 'Capacidad', der: true }, { t: 'Ocupación', der: true }, { t: 'Exceso', der: true }, { t: 'Confianza' }],
    filas, vacio: 'No hay silos de harina registrados.', enlace: { t: 'Abrir silos', href: '/produccion/silos/existencias' },
  };
}

/** Cada concepto por separado y con su definición: no se suman entre sí. */
export function tablaConceptos(d: DatosInventario): Tabla {
  const x = escalera(d.existencias ?? [], d.compromisos ?? [], d.bases, d.nombres), s = d.silos?.silos ? resumenSilos(d.silos.silos, d.silos.calculado_en) : null;
  const sacos = num((d.confiabilidad?.sacos as { verificado_kg?: number } | undefined)?.verificado_kg), comprobado = s && d.confiabilidad ? s.registrada_kg - s.por_comprobar_kg + (sacos ?? 0) : null;
  const f = (t: string, kg: CeldaTabla, que: string): CeldaTabla[] => [{ t }, kg, { t: que }];
  return {
    id: 'conceptos', titulo: 'Producto terminado, concepto por concepto', nota: 'Un mismo kilo aparece en varios renglones: por ejemplo, está a granel y también está liberado. Por eso no se suman.',
    columnas: [{ t: 'Concepto' }, { t: 'Kilos', der: true }, { t: 'Qué significa' }],
    filas: [
      f('Existencia total', kgCelda(x.total), 'Lo que dicen los libros'), f('Comprobada físicamente', comprobado === null ? { t: 'No se pudo leer', v: null } : { ...kgCelda(comprobado), tono: comprobado < x.total ? 'alerta' : 'bien' }, 'Contada en planta en los últimos 7 días'),
      f('A granel', kgCelda(x.granel), 'En silos, sin envasar'), f('Envasada', kgCelda(x.envasado), 'En sacos o big bags'),
      f('Liberada', kgCelda(x.sinReserva + x.reservado), 'Calidad la aprobó'), f('En análisis', kgCelda(x.analisis), 'Espera un resultado de Calidad'), f('Por liberar', kgCelda(x.produccion), 'Producida, sin decisión de Calidad todavía'), f('Retenida', kgCelda(x.retenido), 'Calidad la detuvo'), ...(x.otros > 0.5 ? [f('En reproceso, vencida o rechazada', kgCelda(x.otros), 'No se vende como está')] : []),
      f('Comprometida', kgCelda(x.reservado + x.asignado + x.envasar + x.liberar), 'Ya tiene un pedido o una nota, en sacos o por envasar y liberar'), f('En carga', kgCelda(x.carga), 'En camiones que no salieron'), f('Libre', { ...kgCelda(x.libre), tono: undefined }, 'Se puede vender hoy'),
    ], vacio: 'No hay existencias en libros.', enlace: { t: 'Abrir existencias', href: '/existencias' },
  };
}
/** La cuenta completa, renglón por renglón. */
export function tablaCalculo(d: DatosInventario, confirmado?: Confirmado): Tabla {
  const x = escalera(d.existencias ?? [], d.compromisos ?? [], d.bases, d.nombres), sinLiberar = x.retenido + x.analisis + x.produccion + x.otros, quizas = confirmado && confirmado.condicionado > 0.05 ? confirmado.condicionado : 0;
  const resta = (v: number): CeldaTabla => (v > 0 ? { t: `− ${kgCelda(v).t}`, v: -Math.round(v) } : kgCelda(0)), igual = (v: number): CeldaTabla => ({ ...kgCelda(v), tono: undefined });
  return {
    id: 'calculo', titulo: 'Cómo se llega a lo disponible', nota: 'Cada lote está en un solo estado y cada pedido toma sus kilos una sola vez: ninguna reserva se descuenta dos veces.', columnas: [{ t: 'Paso' }, { t: 'Kilos', der: true }, { t: 'Por qué' }],
    filas: [
      [{ t: 'Existencia total en libros' }, igual(x.total), { t: 'Producto terminado, a granel y envasado' }], [{ t: 'Sin liberar' }, resta(sinLiberar), { t: 'Falta la decisión de Calidad o está detenido' }], [{ t: 'En carga' }, resta(x.carga), { t: 'Ya está en un camión' }], [{ t: 'Reservado con lote' }, resta(x.reservado), { t: 'Una persona lo apartó para una venta' }],
      [{ t: 'Liberado y sin reserva' }, igual(x.sinReserva), { t: 'Subtotal' }], [{ t: 'A granel, por envasar' }, resta(x.granelLiberado), { t: 'No se vende hasta envasarlo' }], [{ t: `En sacos, asignado a pedidos${quizas ? ' definidos' : ''}` }, resta(x.asignado - quizas), { t: 'Se reparte por fecha de entrega: primero los pedidos definidos' }],
      ...(quizas ? [[{ t: 'Lo que podría tomar un pedido sin especificar' }, resta(quizas), { t: 'Falta la clase o la presentación: no es una asignación' }]] : []),
      ...(confirmado && x.libre - confirmado.min > 0.05 ? [[{ t: 'Sin confirmar' }, resta(x.libre - confirmado.min), { t: confirmado.dudas.join('; ') }]] : []),
      [{ t: 'Disponible para ventas nuevas' }, igual(confirmado?.min ?? x.libre), { t: confirmado ? 'Confirmado' : 'Resultado' }], ...(confirmado && confirmado.max - confirmado.min > 0.05 ? [[{ t: 'Como máximo' }, igual(confirmado.max), { t: 'Si se confirma todo lo que está por validar' }]] : []),
      [{ t: 'Podría sumarse al envasar' }, igual(x.granelLibre), { t: `De ${cifra(x.granelLiberado, 'kg')} a granel, ${cifra(x.granelLiberado - x.granelLibre, 'kg')} ya tienen pedido` }], [{ t: 'Podría sumarse al liberar' }, igual(x.liberarLibre), { t: `De ${cifra(x.analisis + x.produccion, 'kg')} que esperan a Calidad, ${cifra(x.analisis + x.produccion - x.liberarLibre, 'kg')} ya tienen pedido` }],
    ], vacio: 'No hay existencias en libros.',
  };
}

/** «Soya en grano C-1» sobre el producto «Soya en grano» es la clase C-1. */
const clase = (nombre: string, base: string) => (nombre !== base && nombre.startsWith(base) ? nombre.slice(base.length).trim() : nombre === base ? 'Sin clase' : nombre);
const enEspera = (e: Existencia) => e.impedimento === 'En análisis' || e.impedimento === 'En producción';
/**
 * La existencia abierta por producto, clase y presentación, con el total de cada producto. El compromiso y lo libre se calculan por producto:
 * un pedido puede tomar cualquiera de sus clases, así que repartirlos por fila sería inventar el lote que va a salir.
 */
export function tablaDesglose(d: DatosInventario, libres?: Map<string, number>): Tabla {
  const ex = d.existencias ?? [], ds = disponibles(ex, d.compromisos ?? [], d.bases, d.nombres), base = (e: Existencia) => d.bases.get(e.producto_id) ?? e.producto_id;
  const de = (es: Existencia[]) => { const s = (f: (e: Existencia) => number) => suma(es.map(f)); return [kgCelda(s((e) => Number(e.fisico_kg))), kgCelda(s((e) => (enEspera(e) ? Number(e.retenido_kg) : 0))), kgCelda(s((e) => (enEspera(e) ? 0 : Number(e.retenido_kg)))), kgCelda(s((e) => Number(e.disponible_kg) + Number(e.reservado_kg))), kgCelda(s((e) => Number(e.reservado_kg)))]; };
  const filas = ds.filter((x) => ex.some((e) => base(e) === x.base)).sort((a, b) => a.producto.localeCompare(b.producto, 'es')).flatMap((x): CeldaTabla[][] => {
    const es = ex.filter((e) => base(e) === x.base), claves = [...new Set(es.map((e) => `${e.producto}|${e.presentacion}`))].sort((a, b) => a.localeCompare(b, 'es')), envasar = Math.min(x.granel, x.envasar + x.granelPedido);
    return [...claves.map((k) => { const g = es.filter((e) => `${e.producto}|${e.presentacion}` === k); return [{ t: x.producto }, { t: clase(g[0]!.producto, x.producto) }, { t: nombrePresentacion(g[0]!.presentacion) }, { t: String(g.length), v: g.length }, ...de(g), { t: 'Ver total', v: null }, { t: 'Ver total', v: null }]; }),
      [{ t: `Total ${x.producto}` }, { t: 'Todas' }, { t: 'Todas' }, { t: String(es.length), v: es.length }, ...de(es), kgCelda(Math.min(x.liberado, x.comprometido) + envasar), { ...kgCelda(libres?.get(x.base) ?? x.libre), tono: undefined }]];
  });
  return {
    id: 'desglose', titulo: 'Existencia por producto, clase y presentación', nota: 'Pendiente de Calidad es lo producido o en análisis. Liberado incluye lo reservado. Comprometido es lo que los pedidos ya tienen asignado, sin contar otra vez lo reservado. Lo libre para ventas nuevas es solo lo que está en sacos.',
    columnas: [{ t: 'Producto' }, { t: 'Clase' }, { t: 'Presentación' }, { t: 'Lotes', der: true }, { t: 'Existencia', der: true }, { t: 'Pendiente de Calidad', der: true }, { t: 'Retenido', der: true }, { t: 'Liberado', der: true }, { t: 'Reservado', der: true }, { t: 'Comprometido', der: true }, { t: 'Libre para ventas nuevas', der: true }],
    filas, vacio: 'No hay existencias en libros.', enlace: { t: 'Abrir existencias', href: '/existencias' },
  };
}
/** Lote por lote. Lo físico se reparte en estados que no se repiten: en espera o retenido, reservado, en carga y sin reserva. */
export function tablaLotes(d: DatosInventario): Tabla {
  const ex = [...(d.existencias ?? [])].sort((a, b) => a.producto.localeCompare(b.producto, 'es') || a.codigo.localeCompare(b.codigo, 'es', { numeric: true }));
  return {
    id: 'lotes', titulo: 'Existencia lote por lote', plegada: true, nota: 'En cada lote, la existencia es igual a lo no liberado, más lo reservado, más lo que está en carga, más lo que no tiene reserva. Que no tenga reserva no significa que esté libre: puede tener un pedido asignado.',
    columnas: [{ t: 'Lote' }, { t: 'Producto' }, { t: 'Presentación' }, { t: 'Calidad' }, { t: 'Existencia', der: true }, { t: 'No liberado', der: true }, { t: 'Reservado', der: true }, { t: 'En carga', der: true }, { t: 'Sin reserva', der: true }],
    filas: ex.map((e) => [{ t: e.codigo }, { t: e.producto }, { t: nombrePresentacion(e.presentacion) }, { t: e.impedimento === 'En producción' ? 'Por liberar' : e.impedimento ?? (Number(e.retenido_kg) > 0 ? 'Retenido en parte' : 'Liberado'), tono: e.impedimento || Number(e.retenido_kg) > 0 ? 'atencion' as const : 'bien' as const }, kgCelda(e.fisico_kg), kgCelda(e.retenido_kg), kgCelda(e.reservado_kg), kgCelda(e.en_carga_kg), kgCelda(e.disponible_kg)]),
    vacio: 'No hay existencias en libros.', enlace: { t: 'Abrir existencias', href: '/existencias' },
  };
}

/** Lo liberado entre el consumo diario previsto por el plan. Sin consumo no hay base para dividir. */
const sinArribos = (m: CoberturaMP): CeldaTabla => { if (m.consumo14Kg <= 0) return { t: 'Sin base', v: null }; const v = Math.floor(m.liberadoKg / (m.consumo14Kg / 14)); return { t: v > 90 ? 'Más de 90 días' : cifra(v, 'días'), v, tono: v < 7 ? 'alerta' : v < 14 ? 'atencion' : undefined }; };
export function tablaMaterias(ms: CoberturaMP[]): Tabla {
  return {
    id: 'materias', titulo: 'Cobertura de materia prima e insumos', nota: 'Con el consumo previsto por el plan en los próximos 14 días. «Sin arribos» usa solo lo liberado hoy; «con arribos» suma lo que está en análisis y las recepciones programadas. El saldo depende de que cada consumo esté registrado.',
    columnas: [{ t: 'Materia prima' }, { t: 'Líneas' }, { t: 'Liberado', der: true }, { t: 'En análisis', der: true }, { t: 'Consumo previsto', der: true }, { t: 'Alcanza sin arribos', der: true }, { t: 'Alcanza con arribos', der: true }, { t: 'Falta desde' }],
    filas: ms.map((m) => [
      { t: m.nombre }, { t: m.lineas.join(', ') || 'Ninguna' }, kgCelda(m.liberadoKg), kgCelda(m.enAnalisisKg),
      m.consumo14Kg > 0 ? kgCelda(m.consumo14Kg) : { t: 'Sin plan que la consuma', v: null },
      sinArribos(m), m.consumo14Kg <= 0 ? { t: 'Sin base', v: null } : m.diasCobertura === null ? { t: 'Todo el horizonte', v: null, tono: 'bien' } : { t: cifra(m.diasCobertura, 'días'), v: m.diasCobertura, tono: m.diasCobertura < 7 ? 'alerta' : 'atencion' },
      { t: m.faltaDesde ? fechaBo(m.faltaDesde) : 'Sin faltante previsto', tono: m.faltaDesde ? 'alerta' : undefined },
    ]), vacio: 'No hay materias primas con línea asignada.', enlace: { t: 'Abrir plan', href: '/produccion' },
  };
}

/** Días que alcanza la materia prima que se acaba primero, con el plan. */
export function indicadorAutonomia(d: DatosInventario): Indicador {
  const base = { id: 'autonomia', nombre: 'Autonomía de materia prima', unidad: 'días' as const, certeza: 'calculado' as const, alcance: 'La que se acaba primero, con el plan de 14 días', fuente: 'Plan de producción', corte: corte(d), enlace: '/produccion' };
  const o = saldosOcultos(d);
  if (o) return sinCifra(base, o.falta, o.nota);
  if (!d.materias) return sinCifra(base, 'lectura', 'No se pudo leer el plan.');
  const con = d.materias.filter((m) => m.consumo14Kg > 0);
  if (!con.length) return sinCifra(base, 'insuficiente', 'El plan no consume ninguna materia prima.');
  const corta = con.filter((m) => m.diasCobertura !== null).sort((a, b) => a.diasCobertura! - b.diasCobertura!)[0];
  if (!corta) return { ...base, valor: 14, falta: 'validacion', nota: 'Alcanza al menos todo el plan. El saldo depende de consumos estimados.', tono: 'bien' };
  return { ...base, valor: corta.diasCobertura, falta: 'validacion', nota: `${corta.nombre}: falta desde el ${fechaBo(corta.faltaDesde)}. El saldo depende de consumos estimados.`, tono: corta.diasCobertura! < 7 ? 'alerta' : 'atencion' };
}

const NIVEL = { bloqueo: 'Bloqueo', advertencia: 'Advertencia', informativo: 'Informativo' } as const;
/** Controles con casos. Con los saldos ocultos se quitan los kilos y queda solo el número de casos. */
export function tablaControles(c: Confiabilidad, ocultar: boolean): Tabla {
  return {
    id: 'controles', titulo: 'Controles de Calidad y registros con casos', nota: 'Cada caso se corrige en su pantalla, con motivo. Desde aquí no se ajusta nada.',
    columnas: [{ t: 'Control' }, { t: 'Nivel' }, { t: 'Casos', der: true }, { t: 'Kilos', der: true }, { t: 'Efecto' }],
    filas: c.controles.filter((x) => x.casos > 0).sort((a, b) => ['bloqueo', 'advertencia', 'informativo'].indexOf(a.nivel) - ['bloqueo', 'advertencia', 'informativo'].indexOf(b.nivel) || b.casos - a.casos).map((x) => [
      { t: x.nombre }, { t: NIVEL[x.nivel], tono: x.nivel === 'bloqueo' ? 'alerta' : x.nivel === 'advertencia' ? 'atencion' : undefined }, { t: String(x.casos), v: x.casos },
      ocultar ? { t: 'Oculto por el conteo físico', v: null } : x.kg == null ? { t: '—', v: null } : kgCelda(x.kg), { t: x.efecto },
    ]), vacio: 'Ningún control tiene casos.', enlace: { t: 'Abrir confiabilidad', href: '/produccion/confiabilidad' },
  };
}

export function seccionesInventario(d: DatosInventario): Seccion[] {
  const o = saldosOcultos(d);
  const controles: Seccion = { titulo: 'Calidad y confiabilidad de los registros', indicadores: [indicadorCobertura(d)], tablas: d.confiabilidad ? [tablaControles(d.confiabilidad, !!o)] : [] };
  if (o) return [{ titulo: o.falta === 'conteo' ? 'Saldos ocultos por el conteo físico' : 'Saldos sin mostrar', nota: o.nota, indicadores: [indicadorDisponible(d)] }, controles];
  const s = d.silos!.silos!, ahora = d.silos!.calculado_en, r = resumenSilos(s, ahora), ex = d.existencias;
  const uno = (id: string, nombre: string, valor: number, alcance: string, x: Partial<Indicador> = {}): Indicador => ({ id, nombre, valor, unidad: 'kg', certeza: 'libros', alcance, fuente: 'Silos de harina', corte: corte(d), enlace: '/produccion/silos/existencias', tono: 'neutro', ...x });
  const de = (f: (e: Existencia) => number) => (ex ? suma(ex.map(f)) : null);
  const lotes = (id: string, nombre: string, valor: number | null, alcance: string): Indicador => (valor === null
    ? sinCifra({ id, nombre, unidad: 'kg', certeza: 'libros', alcance, fuente: 'Existencias', corte: corte(d), enlace: '/existencias' }, 'lectura', 'No se pudieron leer las existencias.')
    : uno(id, nombre, valor, alcance, { fuente: 'Existencias', enlace: '/existencias' }));
  const provisional = s.some((x) => x.capacidad_kg && x.capacidad_tipo === 'provisional');
  return [
    { titulo: 'Silos de harina', indicadores: [
      uno('silos', 'Harina en silos', r.registrada_kg, `${s.length} silos`, { falta: r.por_comprobar_kg > 0 ? 'validacion' : undefined, nota: r.por_comprobar_kg > 0 ? `${cifra(r.por_comprobar_kg, 'kg')} sin comprobar con un conteo.` : undefined }),
      uno('exceso', 'Harina con ubicación incierta', r.por_ubicar_kg, 'Lo que en libros no cabe en su silo', { tono: r.por_ubicar_kg > 0 ? 'alerta' : 'neutro' }),
      r.capacidad_kg > 0 ? uno('libre', 'Espacio libre neto, teórico', Math.max(0, r.capacidad_kg - r.registrada_kg), `Capacidad ${cifra(r.capacidad_kg, 'kg')} menos libros`, { certeza: 'calculado', falta: provisional ? 'validacion' : undefined, nota: provisional ? 'La capacidad de los silos es provisional.' : undefined })
        : sinCifra({ id: 'libre', nombre: 'Espacio libre neto, teórico', unidad: 'kg', certeza: 'calculado', alcance: 'Capacidad menos libros', fuente: 'Silos de harina', corte: corte(d) }, 'registro', 'Los silos no tienen capacidad cargada.'),
      r.libre_confiable.silos.length ? uno('verificado', 'Espacio verificado', r.libre_confiable.kg, `En ${r.libre_confiable.silos.join(', ')}`, { certeza: 'medido' })
        : sinCifra({ id: 'verificado', nombre: 'Espacio verificado', unidad: 'kg', certeza: 'medido', alcance: 'Silos con control físico vigente', fuente: 'Silos de harina', corte: corte(d), enlace: '/produccion/silos/existencias' }, 'respaldo', 'Ningún silo tiene un control físico que lo confirme.'),
    ], tablas: [tablaSilos(s, ahora)] },
    { titulo: 'Producto terminado', indicadores: [
      indicadorDisponible(d), lotes('sacos', 'Producto en sacos y big bags', de((e) => (esGranel(e) ? 0 : Number(e.fisico_kg))), 'Saldo físico en libros'), lotes('granel', 'Producto a granel', de((e) => (esGranel(e) ? Number(e.fisico_kg) : 0)), 'Saldo físico en libros'),
      lotes('retenido', 'Sin liberar por Calidad', de((e) => Number(e.retenido_kg)), 'Retenido o en análisis: no se vende'), lotes('reservado', 'Reservado para ventas', de((e) => Number(e.reservado_kg)), 'Con lote asignado a un pedido o nota'), lotes('carga', 'En carga', de((e) => Number(e.en_carga_kg)), 'Ya cargado en camiones que no salieron'),
    ], tablas: ex && d.compromisos ? [tablaCalculo(d), tablaDesglose(d), tablaLotes(d), { ...tablaConceptos(d), plegada: true }] : [] },
    ...(d.materias ? [{ titulo: 'Materia prima e insumos', tablas: [tablaMaterias(d.materias)] }] : []),
    controles,
  ];
}
