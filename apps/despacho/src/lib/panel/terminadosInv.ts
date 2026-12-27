import { fechaBo } from '../fechas.ts';
import { nombrePresentacion } from '../lotes.ts';
import { kgExacto, suma, type CeldaTabla, type Tabla } from './modelo.ts';
import { limpio } from './reglasInv.ts';
import type { DatosPanel } from './vistas.ts';
import type { FichaLote, PedidoVista, PresentacionVista, VistaInv } from './resumenInv.ts';

/**
 * La pestaña Terminados: una fila por producto base, sobre la misma instantánea del Resumen (01.03-A).
 * No vuelve a repartir pedidos ni a sumar lotes por su cuenta: ordena lo que ya calculó el Resumen y le pone motivo, responsable y siguiente paso.
 */
export interface Rango { min: number; max: number }
export interface Limite { que: string; quien: string; /** Kilos que explica. null: no se pudo medir. */ kg: number | null }
export interface Paso { que: string; quien: string; /** Entrega que depende de esto. */ fecha: string | null }
export interface PresentacionPT extends PresentacionVista { sinLiberar: number; reserva: number }
/** Lo que falta para los pedidos. `calidad`, `comercial` y `firme` se reparten el total: ningún kilo está en dos. */
export interface FaltaPT { total: number; /** Producto que ya existe y espera dictamen. */ calidad: number; /** De pedidos que no dicen clase o presentación. */ comercial: number; /** Hay que producirlo de todas formas. */ firme: number; /** Lo asignado a pedidos sin especificar: se suma si al final no les sirve. */ posible: number; /** Aparte: ya existe a granel y falta envasarlo. */ envasar: number; pedidos: number; primera: string | null; vencida: boolean }
export interface ClasePT { clase: string; /** Hay lotes o pedidos que no dicen su clase. */ falta: boolean; kg: number; sinLiberar: number; libre: Rango; validar: boolean; faltante: number; envasar: number; presentaciones: PresentacionPT[] }
export interface FilaPT {
  id: string; nombre: string; catalogo: string | null; kg: number; sinLiberar: number; libre: Rango; /** El libre no se puede comprobar: se muestra el rango y su causa. */ validar: boolean;
  /** Lo que separa los libros de lo libre: primero lo que impide comprobarlo y después lo que más pesa. */ limites: Limite[]; falta: FaltaPT | null; pasos: Paso[]; conClases: boolean; clases: ClasePT[]; pedidos: PedidoVista[];
  /** De los libros a lo libre, sin repetir kilos. null: faltan existencias o pedidos. */ cuenta: { granel: number; reserva: number; asignado: number; condicionado: number } | null;
}
export interface TerminadosVista { hoy: string; leido: string; corte: string; filas: FilaPT[]; total: Pick<FilaPT, 'kg' | 'sinLiberar' | 'libre' | 'validar' | 'falta'>; fichas: (FichaLote & { base: string })[]; /** Saldos negativos: no entran en los kilos. */ negativos: number; sinLeer: string[] }

const GRANEL = nombrePresentacion('granel'), UNICA = 'Única', SIN_CLASE = 'Sin clase registrada', T = 0.05, SIN_PRODUCTO = '', kg = (x: number) => kgExacto(x).t, ADMIN = 'Administración del ERP';
const varios = (n: number, uno: string, mas: string) => `${n} ${n === 1 ? uno : mas}`;
const primera = (ps: PedidoVista[]) => ps.map((p) => p.fecha).sort()[0] ?? null;
const sumar = (xs: Rango[]): Rango => ({ min: suma(xs.map((x) => x.min)), max: suma(xs.map((x) => x.max)) });
const faltaDe = (ps: PedidoVista[], posible: number): FaltaPT => {
  const con = ps.filter((p) => p.conLiberado > T), f = primera(con);
  return { total: suma(ps.map((p) => p.conLiberado)), calidad: suma(ps.map((p) => p.espera)), comercial: suma(ps.filter((p) => p.porValidar.length).map((p) => p.producir)), firme: suma(ps.filter((p) => !p.porValidar.length).map((p) => p.producir)), posible, envasar: suma(ps.map((p) => p.envasar)), pedidos: con.length, primera: f, vencida: con.some((p) => p.vencida) };
};
const indefinidos = (ps: PedidoVista[]) => ps.filter((p) => p.porValidar.length && p.demanda > T);
/** «PED-1 no dice la clase ni la presentación». Con varios, cuántos son. */
const queFalta = (ps: PedidoVista[]) => (ps.length === 1 ? `${ps[0]!.venta} no dice ${ps[0]!.porValidar.join(' ni ')}` : `${varios(ps.length, 'pedido', 'pedidos')} sin especificar`);

/** null: hay un conteo a ciegas o no se pudieron leer los lotes, igual que en el Resumen. */
export function terminadosInv(d: DatosPanel, v: VistaInv | null): TerminadosVista | null {
  if (!v) return null;
  const ve = v.ventas, inv = d.inventario!, base = (id: string) => inv.bases.get(id) ?? id, sinProducto = ve?.pedidos.filter((p) => p.base === SIN_PRODUCTO) ?? [], libreDe = new Map((ve?.productos ?? []).map((p) => [p.base, p]));
  const de = new Map(v.productos.filter((p) => p.grupo === 'terminado').flatMap((p) => p.lotes.map((id) => [id, p.id] as const))), fichas = v.fichas.filter((f) => f.kg > 0 && de.has(f.id)).map((f) => ({ ...f, base: de.get(f.id)! }));
  const nombres = new Map([...v.productos.filter((p) => p.grupo === 'terminado').map((p) => [p.id, { nombre: p.nombre, catalogo: p.catalogo }] as const)]), poner = (id: string, nombre: string) => { if (id && !nombres.has(id)) nombres.set(id, { nombre, catalogo: null }); };
  // El catálogo manda: un terminado nuevo entra solo, con saldo o sin él. Después, lo que solo aparece en las existencias o en un pedido.
  for (const p of d.almacen?.detalle?.terminados ?? []) poner(base(p.id), inv.nombres.get(base(p.id)) ?? p.nombre);
  for (const p of ve?.productos ?? []) poner(p.base, p.producto);
  for (const p of ve?.pedidos ?? []) poner(p.base, inv.nombres.get(p.base) ?? p.producto);
  const orden = [...nombres.keys()], filas = orden.map((id) => filaDe(id, nombres.get(id)!));
  if (sinProducto.length) filas.push({ id: 'sin-producto', nombre: 'Pedidos sin producto definido', catalogo: null, kg: 0, sinLiberar: 0, libre: { min: 0, max: 0 }, validar: false, limites: [{ que: queFalta(sinProducto), quien: 'Comercial', kg: suma(sinProducto.map((p) => p.demanda)) }], falta: faltaDe(sinProducto, 0), pasos: [{ que: `Definir el producto de ${sinProducto.length === 1 ? sinProducto[0]!.venta : `${sinProducto.length} pedidos`}`, quien: 'Comercial', fecha: primera(sinProducto) }], conClases: false, clases: [], pedidos: sinProducto, cuenta: null });
  const fs = filas.flatMap((f) => f.falta ?? []), con = fs.flatMap((f) => f.primera ?? []).sort(), s = (k: 'total' | 'calidad' | 'comercial' | 'firme' | 'posible' | 'envasar' | 'pedidos') => suma(fs.map((f) => f[k]));
  return {
    hoy: v.hoy, leido: v.leido, corte: v.corte, filas, fichas, negativos: v.fichas.filter((f) => f.kg < 0 && f.grupo === 'terminado').length, sinLeer: v.pendientes.filter((x) => !['Turnos y cierres', 'Consumos', 'Costos', 'Reservas de insumos'].includes(x)),
    total: { kg: suma(filas.map((f) => f.kg)), sinLiberar: suma(filas.map((f) => f.sinLiberar)), libre: sumar(filas.map((f) => f.libre)), validar: filas.some((f) => f.validar), falta: ve && { total: s('total'), calidad: s('calidad'), comercial: s('comercial'), firme: s('firme'), posible: s('posible'), envasar: s('envasar'), pedidos: s('pedidos'), primera: con[0] ?? null, vencida: fs.some((f) => f.vencida) } },
  };

  function filaDe(id: string, n: { nombre: string; catalogo: string | null }): FilaPT {
    const p = v!.productos.find((x) => x.grupo === 'terminado' && x.id === id), suyas = fichas.filter((f) => f.base === id), sacos = suyas.filter((f) => f.presentacion !== GRANEL), granel = suyas.filter((f) => f.presentacion === GRANEL), q = libreDe.get(id), pedidos = ve?.pedidos.filter((x) => x.base === id) ?? [], sueltos = indefinidos(pedidos);
    const kgs = p?.kg ?? 0, sinLiberar = p?.restringido ?? 0, enSacos = suma(sacos.map((f) => f.kg)), detenidos = suma(sacos.map((f) => f.restringido)), granelLibre = suma(granel.map((f) => f.kg - f.restringido)), dudas: Limite[] = [];
    // Sin existencias o sin pedidos no se sabe qué está prometido: lo más que podría haber es lo liberado en sacos y lo menos, nada.
    let libre: Rango = q ? q.libre : { min: 0, max: ve ? 0 : suma([enSacos, -detenidos]) };
    if (!ve && libre.max > T) dudas.push({ que: `No se pudieron leer ${!inv.existencias ? 'las existencias comerciales' : 'los pedidos'}`, quien: ADMIN, kg: null });
    if (q && q.condicionado > T) dudas.push({ que: `${queFalta(sueltos)}: puede tomar hasta ${kg(q.condicionado)}`, quien: 'Comercial', kg: q.condicionado });
    if (q) {
      // Las dos lecturas del mismo producto tienen que decir lo mismo. Si no, no se confirma nada: se avisa.
      const deMas = limpio(detenidos - q.restringido), otra = limpio(q.sacos - enSacos);
      if (Math.abs(otra) > T) { dudas.push({ que: `Los lotes y las existencias comerciales difieren en ${kg(Math.abs(otra))}`, quien: ADMIN, kg: null }); libre = { min: 0, max: libre.max }; }
      else if (deMas > T) { dudas.push({ que: `${kg(deMas)} con una restricción de Calidad que las existencias no descuentan`, quien: 'Calidad', kg: null }); libre = { min: Math.max(0, libre.min - deMas), max: libre.max }; }
      if (sinProducto.length && libre.max > T) { dudas.push({ que: `Hay ${varios(sinProducto.length, 'pedido', 'pedidos')} sin producto definido`, quien: 'Comercial', kg: null }); libre = { min: Math.max(0, libre.min - suma(sinProducto.map((x) => x.demanda))), max: libre.max }; }
    }
    const limites: Limite[] = [...dudas, ...[
      { que: 'Sin liberar', quien: 'Calidad', kg: sinLiberar }, { que: 'A granel, por envasar', quien: 'Producción', kg: granelLibre }, { que: 'Asignado a pedidos', quien: 'Comercial', kg: q?.asignado ?? 0 }, { que: 'Con reserva formal', quien: 'Comercial', kg: q?.reserva ?? 0 }, { que: 'Reserva en riesgo', quien: 'Calidad', kg: q?.enRiesgo ?? 0 },
    ].filter((x) => x.kg > T).sort((a, b) => b.kg - a.kg)];
    const falta = ve && faltaDe(pedidos, q?.condicionado ?? 0), clases = clasesDe(suyas, pedidos, id, q?.condicionado ?? 0, dudas.some((x) => x.kg === null)), sinClase = clases.find((c) => c.falta && c.kg > T);
    const con = (f: (x: PedidoVista) => number) => pedidos.filter((x) => f(x) > T), paso = (que: string, quien: string, fecha: string | null = null): Paso => ({ que, quien, fecha }), pasos: Paso[] = [];
    if (sueltos.length) pasos.push(paso(`Definir ${[...new Set(sueltos.flatMap((x) => x.porValidar))].join(' y ')} de ${sueltos.length === 1 ? sueltos[0]!.venta : `${sueltos.length} pedidos`}`, 'Comercial', primera(sueltos)));
    if (falta && falta.envasar > T) pasos.push(paso(`Envasar ${kg(falta.envasar)} para pedidos`, 'Producción', primera(con((x) => x.envasar))));
    if (falta && falta.calidad > T) pasos.push(paso(`Dictaminar lo pendiente: cubriría ${kg(falta.calidad)} de pedidos`, 'Calidad', primera(con((x) => x.espera))));
    if (falta && falta.firme > T) pasos.push(paso(`Programar ${kg(falta.firme)} para pedidos`, 'Producción', primera(con((x) => (x.porValidar.length ? 0 : x.producir)))));
    pasos.sort((a, b) => a.fecha!.localeCompare(b.fecha!));
    if (dudas.some((x) => x.quien === ADMIN)) pasos.unshift(paso('No ofrecer hasta volver a leer las fuentes', ADMIN));
    if (sinLiberar > T && !(falta && falta.calidad > T)) pasos.push(paso(`Dictaminar ${kg(sinLiberar)}`, 'Calidad'));
    if (sinClase) pasos.push(paso(`Anotar la clase de ${kg(sinClase.kg)}`, 'Producción'));
    if (libre.min > T) pasos.push(paso(`Se pueden ofrecer ${kg(libre.min)}${clases.length > 1 ? ', según la clase' : ''}`, 'Comercial'));
    if (granelLibre > T && !(falta && falta.envasar > T)) pasos.push(paso('Envasar cuando haya una venta', 'Producción'));
    return { id, ...n, kg: kgs, sinLiberar, libre, validar: dudas.length > 0 && libre.max > T, limites, falta, pasos, conClases: clases.some((c) => c.clase !== UNICA), clases, pedidos, cuenta: q ? { granel: granelLibre, reserva: q.reserva, asignado: q.asignado, condicionado: q.condicionado } : null };
  }

  /** Cada clase con lo suyo. Un pedido sin clase puede tomar de cualquiera: por eso baja el mínimo de todas, y los mínimos no se suman entre sí. */
  function clasesDe(suyas: FichaLote[], pedidos: PedidoVista[], id: string, condicionado: number, sinBase: boolean): ClasePT[] {
    const cual = (c: string) => (c === 'Sin clase definida' ? SIN_CLASE : c), vs = new Map((ve?.clases ?? []).filter((c) => c.base === id).map((c) => [cual(c.clase), c])), p = v!.productos.find((x) => x.grupo === 'terminado' && x.id === id);
    return [...new Set([...(p?.clases ?? []).map((c) => c.clase), ...vs.keys(), ...pedidos.map((x) => cual(x.clase))])].map((clase): ClasePT => {
      const c = p?.clases.find((x) => x.clase === clase), w = vs.get(clase), fs = suyas.filter((f) => f.clase === clase), ps = pedidos.filter((x) => cual(x.clase) === clase), firmes = suma(ps.filter((x) => !x.porValidar.length).map((x) => x.asignado));
      const max = w ? Math.max(0, w.sinAsignar - firmes) : ve ? 0 : suma(fs.filter((f) => f.presentacion !== GRANEL).map((f) => f.kg - f.restringido)), min = sinBase || !ve ? 0 : Math.max(0, max - condicionado);
      return { clase, falta: clase === SIN_CLASE, kg: c?.kg ?? 0, sinLiberar: c?.restringido ?? 0, libre: { min, max }, validar: max - min > T, faltante: suma(ps.map((x) => x.conLiberado)), envasar: suma(ps.map((x) => x.envasar)),
        presentaciones: (c?.presentaciones ?? []).map((y) => { const suyos = fs.filter((f) => f.presentacion === y.presentacion); return { ...y, sinLiberar: suma(suyos.map((f) => f.restringido)), reserva: suma(suyos.map((f) => f.reservado)) }; }) };
    }).sort((a, b) => Number(a.falta) - Number(b.falta) || a.clase.localeCompare(b.clase, 'es', { numeric: true }));
  }
}
/** El producto que pide la dirección: su identificador, o «harina» y «leche», que son los códigos de las líneas. */
export const leerProducto = (q: string | undefined, t: TerminadosVista, lineas: Record<string, string>): string => t.filas.find((f) => f.id === q || (!!q && lineas[q] === f.nombre))?.id ?? '';
export const textoLibre = (f: Pick<FilaPT, 'libre' | 'validar'>, k: (x: number) => string = kg): string => (f.validar ? `Por validar, entre ${k(f.libre.min)} y ${k(f.libre.max)}` : k(f.libre.min));
export const textoLimite = (x: Limite, k: (n: number) => string = kg) => (x.kg === null || x.que.includes(k(x.kg).replace('\u00a0', ' ')) ? x.que : `${x.que}, ${k(x.kg)}`);

/** Las mismas filas para el Excel y el PDF. */
export function tablasProducto(t: TerminadosVista): Tabla[] {
  const c = (x: number): CeldaTabla => kgExacto(x), libre = (f: Pick<FilaPT, 'libre' | 'validar'>): CeldaTabla => (f.validar ? { t: textoLibre(f), v: null, tono: 'atencion' } : c(f.libre.min)), nada: CeldaTabla = { t: 'Sin dato', v: null }, de = (f: FaltaPT | null, k: 'total' | 'calidad' | 'comercial') => (f ? c(f[k]) : nada);
  return [
    { id: 'terminados-producto', titulo: 'Producto por producto', nota: 'Libre es lo envasado y liberado que ningún pedido ni reserva tiene apartado. «Por validar» quiere decir que no se puede comprobar todavía. Lo que sobra de un producto no cubre lo que falta de otro.',
      columnas: [{ t: 'Producto' }, { t: 'En libros', der: true }, { t: 'Sin liberar', der: true }, { t: 'Libre para ventas nuevas', der: true }, { t: 'Qué lo limita' }, { t: 'Responsable' }, { t: 'Falta contra pedidos', der: true }, { t: 'Espera a Calidad', der: true }, { t: 'Espera a Comercial', der: true }, { t: 'Siguiente decisión' }], vacio: 'Sin productos terminados.',
      filas: [...t.filas.map((f): CeldaTabla[] => [{ t: f.nombre }, c(f.kg), c(f.sinLiberar), libre(f), { t: f.limites[0] ? textoLimite(f.limites[0]) : f.kg > T ? 'Nada' : 'Sin saldo' }, { t: f.limites[0]?.quien ?? '—' }, de(f.falta, 'total'), de(f.falta, 'calidad'), de(f.falta, 'comercial'), { t: f.pasos[0] ? `${f.pasos[0].quien}: ${f.pasos[0].que}${f.pasos[0].fecha ? `, entrega del ${fechaBo(f.pasos[0].fecha)}` : ''}` : '—' }]),
        [{ t: 'Total' }, c(t.total.kg), c(t.total.sinLiberar), libre(t.total), { t: '' }, { t: '' }, de(t.total.falta, 'total'), de(t.total.falta, 'calidad'), de(t.total.falta, 'comercial'), { t: '' }]] },
    { id: 'terminados-presentacion', titulo: 'Clase y presentación de cada producto', columnas: [{ t: 'Producto' }, { t: 'Clase' }, { t: 'Presentación' }, { t: 'Unidades', der: true }, { t: 'En libros', der: true }, { t: 'Sin liberar', der: true }], vacio: 'Sin saldo de producto terminado.',
      filas: t.filas.flatMap((f) => f.clases.flatMap((k) => k.presentaciones.map((y): CeldaTabla[] => [{ t: f.nombre }, { t: k.clase, tono: k.falta ? 'atencion' : undefined }, { t: y.presentacion }, y.unidades === null ? { t: y.presentacion === GRANEL ? '—' : 'Sin anotar', v: null } : { t: y.unidades.toLocaleString('es-BO'), v: y.unidades }, c(y.kg), c(y.sinLiberar)]))) },
  ];
}
