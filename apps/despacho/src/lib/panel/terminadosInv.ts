import { fechaBo } from '../fechas.ts';
import { nombrePresentacion, PRESENTACIONES } from '../lotes.ts';
import type { ReservaPT } from './almacen.ts';
import { kgExacto, suma } from './modelo.ts';
import { limpio, type EstadoEvidencia } from './reglasInv.ts';
import { rotacionDe, type RotacionPT } from './rotacionPT.ts';
import type { DatosPanel } from './vistas.ts';
import { queFalta, ultimoDia, type EntregaVista, type FichaLote, type Limite, type Medido, type PedidoVista, type PresentacionVista, type VistaInv } from './resumenInv.ts';
export type { Limite } from './resumenInv.ts';

/**
 * La pestaña Terminados (01.03-C): primero el producto base y después seis vistas, sobre la misma instantánea del Resumen (01.03-A).
 * No vuelve a repartir pedidos ni a sumar lotes por su cuenta: ordena lo que ya calculó el Resumen y le pone motivo, responsable y siguiente paso. No registra, libera, reserva, envasa ni ajusta.
 */
export interface Rango { min: number; max: number }
export const VER_PT = [{ id: 'decisiones', texto: 'Decisiones' }, { id: 'existencias', texto: 'Existencias' }, { id: 'pedidos', texto: 'Pedidos' }, { id: 'proyeccion', texto: 'Proyección' }, { id: 'calidad', texto: 'Calidad y silos' }, { id: 'rotacion', texto: 'Rotación y lotes' }] as const;
export type VerPT = (typeof VER_PT)[number]['id'];
export const leerVerPT = (x: string | undefined): VerPT => (VER_PT.some((y) => y.id === x) ? (x as VerPT) : 'decisiones');
/** Lo que respalda despachar unos kilos ya asignados. Un certificado solo no libera, y un saldo en libros no dice que el producto esté. */
export interface Evidencia { /** Asignado o reservado, en su presentación. */ kg: number; /** Con análisis propio, certificado y conteo vigente. */ comprobado: number; faltan: string[] }
/** Lo que se debe hasta hoy. */
export interface DebeHoy extends Evidencia { debe: number; /** De eso, lo de pedidos que no dicen clase o presentación. */ sinDefinir: number }
/** Una entrega con todo lo de su pedido. */
export interface EntregaPT extends EntregaVista { id: string; pedido: string; venta: string; producto: string; base: string; clase: string; cliente: string | null; destino: string | null; referencia: string | null; encargado: string | null; enlace: string | null; presentacion: string | null; /** Kilos de cada bulto. null: a granel o sin definir. */ peso: number | null; definido: boolean; porValidar: string[]; contrato: number | null; cargado: number; final: string | null; antes: { fecha: string; kg: number }[]; vencida: boolean; evidencia: Evidencia; prioridad: string }
export interface SitioPT { id: string; codigo: string; productos: string[]; silo: boolean; /** Junta lo que está por la planta, o nadie anotó dónde está. */ provisional: string | null; /** Todo lo que guarda en libros. */ kg: number; /** De eso, producto terminado. */ terminado: number; capacidad: number | null; /** Alguien la comprobó en planta. */ capacidadComprobada: boolean; libre: number | null; exceso: number; pct: number | null; fisico: number | null; enParte: boolean; diferencia: { kg: number; pct: number | null } | null; cubierto: number; evidencia: EstadoEvidencia; prueba: string; metodo: string | null; responsable: string | null; restringido: number; accion: string }
export interface LotePT extends FichaLote { base: string; certificado: { numero: string; emitido: string | null } | null | undefined; /** Nadie agregó producto después de analizarlo. null: no se sabe. */ alDia: boolean | null; edad: number; /** Días hasta que vence. null: sin fecha. */ restan: number | null; /** Días desde que salió algo por última vez o, si nunca salió, desde que entró. */ quieto: number; salio: boolean; /** Orden para despachar entre los lotes aptos de su clase y presentación. null: no está apto. */ turno: number | null }
export type NivelPT = 1 | 2 | 3 | 4;
export const NIVEL_PT: Record<NivelPT, string> = { 1: 'Físico y Calidad', 2: 'Vencido o de hoy', 3: 'Próximas entregas', 4: 'Registro' };
export interface AsuntoPT { id: string; nivel: NivelPT; tono: 'alerta' | 'atencion'; base: string; producto: string; que: string; causa: string; kg: number | null; plazo: string; fecha: string | null; quien: string; ver: VerPT; enlace: string | null; pedido: string | null }
export interface Paso { que: string; quien: string; /** Entrega que depende de esto. */ fecha: string | null }
export interface PresentacionPT extends PresentacionVista { sinLiberar: number; reserva: number }
/** Lo que falta para los pedidos. `calidad`, `comercial` y `firme` se reparten el total: ningún kilo está en dos. */
export interface FaltaPT { total: number; /** Producto que ya existe y espera dictamen. */ calidad: number; /** De pedidos que no dicen clase o presentación. */ comercial: number; /** Hay que producirlo de todas formas. */ firme: number; /** Lo asignado a pedidos sin especificar: se suma si al final no les sirve. */ posible: number; /** Aparte: ya existe a granel y falta envasarlo. */ envasar: number; pedidos: number; primera: string | null; vencida: boolean }
export interface ClasePT { clase: string; /** Hay lotes o pedidos que no dicen su clase. */ falta: boolean; kg: number; sinLiberar: number; libre: Rango; validar: boolean; faltante: number; envasar: number; demanda: number; reserva: number; asignado: number; presentaciones: PresentacionPT[] }
export interface FilaPT {
  id: string; nombre: string; catalogo: string | null; kg: number; sinLiberar: number; libre: Rango; /** El libre no se puede comprobar: se muestra el rango y su causa. */ validar: boolean;
  /** Lo que separa los libros de lo libre: primero lo que impide comprobarlo y después lo que más pesa. */ limites: Limite[]; falta: FaltaPT | null; pasos: Paso[]; conClases: boolean; clases: ClasePT[]; pedidos: PedidoVista[];
  /** De los libros a lo libre, sin repetir kilos. null: faltan existencias o pedidos. */ cuenta: { granel: number; reserva: number; asignado: number; condicionado: number; /** Ya en un camión: salió de los libros. */ carga: number } | null;
  medido: Medido | null; metodos: string[]; responsables: string[]; /** Liberado sin ningún análisis propio. null: no se leyeron. */ sinAnalisis: number | null; entregas: EntregaPT[]; /** Lo que se debe hasta hoy y qué se puede cargar. null: no se leyeron los pedidos. */ hoy: DebeHoy | null;
  /** Producción terminada del plan vigente. null: no se pudo leer. */ plan: { fecha: string; kg: number }[] | null; rotacion: RotacionPT[] | null;
}
export interface TerminadosVista { hoy: string; leido: string; corte: string; filas: FilaPT[]; total: Pick<FilaPT, 'kg' | 'sinLiberar' | 'libre' | 'validar' | 'falta'>; fichas: LotePT[]; /** Saldos negativos: no entran en los kilos. */ negativos: number; sinLeer: string[]; sitios: SitioPT[]; asuntos: AsuntoPT[]; reservas: (ReservaPT & { base: string })[] | null; politica: VistaInv['calidad']['bloqueos']; /** Producto anotado en un lote ya liberado. */ adiciones: { lote: string; id: string; en: string; kg: number }[]; /** El cargo ve facturación. */ conFacturas: boolean; /** El módulo de existencias reparte distinto algún pedido. */ difiere: boolean }

const GRANEL = nombrePresentacion('granel'), UNICA = 'Única', SIN_CLASE = 'Sin clase registrada', T = 0.05, SIN_PRODUCTO = '', kg = (x: number) => kgExacto(x).t, ADMIN = 'Administración del ERP';
const primera = (ps: PedidoVista[]) => ps.map((p) => p.fecha).sort()[0] ?? null;
const sumar = (xs: Rango[]): Rango => ({ min: suma(xs.map((x) => x.min)), max: suma(xs.map((x) => x.max)) });
const faltaDe = (ps: PedidoVista[], posible: number): FaltaPT => {
  const con = ps.filter((p) => p.conLiberado > T), f = primera(con);
  return { total: suma(ps.map((p) => p.conLiberado)), calidad: suma(ps.map((p) => p.espera)), comercial: suma(ps.filter((p) => p.porValidar.length).map((p) => p.producir)), firme: suma(ps.filter((p) => !p.porValidar.length).map((p) => p.producir)), posible, envasar: suma(ps.map((p) => p.envasar)), pedidos: con.length, primera: f, vencida: con.some((p) => p.vencida) };
};
const indefinidos = (ps: PedidoVista[]) => ps.filter((p) => p.porValidar.length && p.demanda > T);

/** null: hay un conteo a ciegas o no se pudieron leer los lotes, igual que en el Resumen. */
export function terminadosInv(d: DatosPanel, v: VistaInv | null): TerminadosVista | null {
  if (!v) return null;
  const ve = v.ventas, inv = d.inventario!, base = (id: string) => inv.bases.get(id) ?? id, sinProducto = ve?.pedidos.filter((p) => p.base === SIN_PRODUCTO) ?? [], libreDe = new Map((ve?.productos ?? []).map((p) => [p.base, p]));
  const de = new Map(v.productos.filter((p) => p.grupo === 'terminado').flatMap((p) => p.lotes.map((id) => [id, p.id] as const))), fichas = lotesDe(d, v.fichas.filter((f) => f.kg > 0 && de.has(f.id)).map((f) => ({ ...f, base: de.get(f.id)! }))), porLote = new Map(fichas.map((f) => [f.id, f])), sitios = sitiosDe(v, porLote), rotacion = rotacionDe(d, fichas);
  const nombres = new Map([...v.productos.filter((p) => p.grupo === 'terminado').map((p) => [p.id, { nombre: p.nombre, catalogo: p.catalogo }] as const)]), poner = (id: string, nombre: string) => { if (id && !nombres.has(id)) nombres.set(id, { nombre, catalogo: null }); };
  // El catálogo manda: un terminado nuevo entra solo, con saldo o sin él. Después, lo que solo aparece en las existencias o en un pedido.
  for (const p of d.almacen?.detalle?.terminados ?? []) poner(base(p.id), inv.nombres.get(base(p.id)) ?? p.nombre);
  for (const p of ve?.productos ?? []) poner(p.base, p.producto);
  for (const p of ve?.pedidos ?? []) poner(p.base, inv.nombres.get(p.base) ?? p.producto);
  const orden = [...nombres.keys()], filas = orden.map((id) => filaDe(id, nombres.get(id)!));
  if (sinProducto.length) filas.push({ medido: null, metodos: [], responsables: [], sinAnalisis: null, entregas: sinProducto.flatMap((p) => entregasDe(p, 'sin-producto', 'Sin producto definido')), hoy: null, plan: null, rotacion: null, id: 'sin-producto', nombre: 'Pedidos sin producto definido', catalogo: null, kg: 0, sinLiberar: 0, libre: { min: 0, max: 0 }, validar: false, limites: [{ que: queFalta(sinProducto), quien: 'Comercial', kg: suma(sinProducto.map((p) => p.demanda)) }], falta: faltaDe(sinProducto, 0), pasos: [{ que: `Definir el producto de ${sinProducto.length === 1 ? sinProducto[0]!.venta : `${sinProducto.length} pedidos`}`, quien: 'Comercial', fecha: primera(sinProducto) }], conClases: false, clases: [], pedidos: sinProducto, cuenta: null });
  const reservas = d.almacen?.terminados?.reservas ? d.almacen.terminados.reservas.flatMap((x) => { const l = porLote.get(x.lote_id); return l ? [{ ...x, base: l.base }] : []; }) : null, fs = filas.flatMap((f) => f.falta ?? []), con = fs.flatMap((f) => f.primera ?? []).sort(), s = (k: 'total' | 'calidad' | 'comercial' | 'firme' | 'posible' | 'envasar' | 'pedidos') => suma(fs.map((f) => f[k]));
  return {
    hoy: v.hoy, leido: v.leido, corte: v.corte, filas, fichas, negativos: v.fichas.filter((f) => f.kg < 0 && f.grupo === 'terminado').length, sinLeer: v.pendientes.filter((x) => !['Turnos y cierres', 'Consumos', 'Costos', 'Reservas de insumos'].includes(x)).concat(d.almacen?.terminados ? [d.almacen.terminados.pedidos === null && 'Cronograma de los pedidos', d.almacen.terminados.reservas === null && 'Reservas formales', d.almacen.terminados.movimientos === null && 'Salidas de producto terminado', d.almacen.terminados.facturado === null && 'Facturación'].filter((x): x is string => !!x) : ['Cronograma, reservas y salidas de producto terminado']),
    total: { kg: suma(filas.map((f) => f.kg)), sinLiberar: suma(filas.map((f) => f.sinLiberar)), libre: sumar(filas.map((f) => f.libre)), validar: filas.some((f) => f.validar), falta: ve && { total: s('total'), calidad: s('calidad'), comercial: s('comercial'), firme: s('firme'), posible: s('posible'), envasar: s('envasar'), pedidos: s('pedidos'), primera: con[0] ?? null, vencida: fs.some((f) => f.vencida) } },
    sitios, reservas, politica: v.calidad.bloqueos.filter((x) => !/materia prima/i.test(x.que)), adiciones: (v.calidad.adiciones ?? []).filter((x) => x.vigente > 0 && de.has(x.id)).map((x) => ({ lote: x.lote, id: x.id, en: x.en, kg: x.vigente })), conFacturas: d.almacen?.terminados?.facturado !== undefined, difiere: !!ve?.pedidos.some((p) => Math.abs(p.modulo.listo - p.asignado - p.directo) > T), asuntos: asuntosDe(filas, sitios, fichas, v),
  };

  function entregasDe(p: PedidoVista, id: string, nombre: string): EntregaPT[] {
    // La reserva formal dice el lote; el resto es el que le toca por vencimiento. Sin la lista de reservas no se sabe de qué lote sale.
    let reservado = (d.almacen?.terminados?.reservas ?? []).flatMap((x) => { const l = porLote.get(x.lote_id); return x.venta === p.venta && l?.base === id && (p.porValidar.length || l.clase === p.clase) ? [{ lote: x.lote_id, kg: x.kg }] : []; });
    return p.entregas.map((e) => {
      const lotes = e.lotes.filter((x) => x.que === 'listo').map((x) => ({ lote: x.lote as string | null, kg: x.kg })); let falta = e.reserva;
      for (const x of reservado) { const usa = Math.min(falta, x.kg); if (usa > 0) { lotes.push({ lote: x.lote, kg: usa }); falta = limpio(falta - usa); x.kg = limpio(x.kg - usa); } }
      if (falta > T) lotes.push({ lote: null, kg: falta }); reservado = reservado.filter((x) => x.kg > T);
      return { ...e, id: `${p.id}|${e.numero ?? 0}|${e.fecha ?? ''}`, pedido: p.id, venta: p.venta, producto: nombre, base: id, clase: p.clase, cliente: p.cliente, destino: p.destino, referencia: p.referencia, encargado: p.encargado, enlace: p.enlace, presentacion: p.presentacion, peso: PRESENTACIONES.find((x) => x.id === p.formato)?.kg ?? null, definido: !p.porValidar.length, porValidar: p.porValidar, contrato: p.contrato, cargado: p.cargado, final: p.final, antes: p.antes, vencida: e.fecha !== null && e.fecha < v!.hoy, prioridad: p.prioridad, evidencia: evidenciaDe(p.porValidar.length ? [] : lotes) };
    });
  }
  function evidenciaDe(xs: { lote: string | null; kg: number }[]): Evidencia {
    const faltan = new Set<string>(); let comprobado = 0;
    for (const x of xs) { const l = x.lote ? porLote.get(x.lote) : undefined, no = !l ? ['saber de qué lote sale'] : [...(l.hayAnalisis ? [] : [l.hayAnalisis === null ? 'leer los análisis' : 'análisis registrado']), ...(l.certificado ? [] : [l.certificado === undefined ? 'leer los certificados' : 'certificado emitido']), ...(l.fisico === null ? ['conteo físico vigente'] : [])]; if (no.length) for (const q of no) faltan.add(q); else comprobado += x.kg; }
    return { kg: limpio(suma(xs.map((x) => x.kg))), comprobado: limpio(comprobado), faltan: [...faltan] };
  }

  function filaDe(id: string, n: { nombre: string; catalogo: string | null }): FilaPT {
    const p = v!.productos.find((x) => x.grupo === 'terminado' && x.id === id), suyas = fichas.filter((f) => f.base === id), sacos = suyas.filter((f) => f.presentacion !== GRANEL), granel = suyas.filter((f) => f.presentacion === GRANEL), q = libreDe.get(id), pedidos = ve?.pedidos.filter((x) => x.base === id) ?? [], sueltos = indefinidos(pedidos);
    const kgs = p?.kg ?? 0, sinLiberar = p?.restringido ?? 0, enSacos = suma(sacos.map((f) => f.kg)), detenidos = suma(sacos.map((f) => f.restringido)), granelLibre = suma(granel.map((f) => f.kg - f.restringido)), dudas: Limite[] = [...(q?.dudas ?? [])];
    // Sin existencias o sin pedidos no se sabe qué está prometido: lo más que podría haber es lo liberado en sacos y lo menos, nada.
    const libre: Rango = q ? q.libre : { min: 0, max: ve ? 0 : suma([enSacos, -detenidos]) };
    if (!ve && libre.max > T) dudas.push({ que: `No se pudieron leer ${!inv.existencias ? 'las existencias comerciales' : 'los pedidos'}`, quien: ADMIN, kg: null });
    const limites: Limite[] = [...dudas, ...[
      { que: 'Sin liberar', quien: 'Calidad', kg: sinLiberar }, { que: 'A granel, por envasar', quien: 'Producción', kg: granelLibre }, { que: 'Asignado a pedidos', quien: 'Comercial', kg: q?.asignado ?? 0 }, { que: 'Con reserva formal', quien: 'Comercial', kg: q?.reserva ?? 0 }, { que: 'Reserva en riesgo', quien: 'Calidad', kg: q?.enRiesgo ?? 0 },
    ].filter((x) => x.kg > T).sort((a, b) => b.kg - a.kg)];
    const falta = ve && faltaDe(pedidos, q?.condicionado ?? 0), clases = clasesDe(suyas, pedidos, id), sinClase = clases.find((c) => c.falta && c.kg > T);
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
    const entregas = pedidos.flatMap((x) => entregasDe(x, id, n.nombre)).sort((a, b) => (a.fecha ?? '9').localeCompare(b.fecha ?? '9') || a.venta.localeCompare(b.venta)), deHoy = entregas.filter((e) => e.fecha !== null && e.fecha <= v!.hoy), donde = v!.posiciones.filter((x) => (x.verificada || x.enParte) && x.lotes.some((l) => porLote.get(l.id)?.base === id)), dias = d.almacen?.detalle?.plan?.dias;
    const hoy = ve ? { debe: suma(deHoy.map((e) => e.kg)), sinDefinir: suma(deHoy.filter((e) => !e.definido).map((e) => e.kg)), kg: suma(deHoy.map((e) => e.evidencia.kg)), comprobado: suma(deHoy.map((e) => e.evidencia.comprobado)), faltan: [...new Set(deHoy.flatMap((e) => e.evidencia.faltan))] } : null;
    return { medido: p?.medido ?? null, metodos: [...new Set(donde.flatMap((x) => x.metodo ?? []))], responsables: [...new Set(donde.flatMap((x) => x.responsable ?? []))], sinAnalisis: p?.sinAnalisis ?? null, entregas, hoy, plan: dias ? [...dias.filter((x) => x.producto_id && base(x.producto_id) === id && Number(x.kg) > 0).reduce((m, x) => m.set(x.fecha, (m.get(x.fecha) ?? 0) + Number(x.kg)), new Map<string, number>())].map(([fecha, k]) => ({ fecha, kg: k })).sort((x, y) => x.fecha.localeCompare(y.fecha)) : null, rotacion: rotacion && rotacion.filter((x) => x.base === id), id, ...n, kg: kgs, sinLiberar, libre, validar: dudas.length > 0 && libre.max > T, limites, falta, pasos, conClases: clases.some((c) => c.clase !== UNICA), clases, pedidos, cuenta: q ? { granel: granelLibre, reserva: q.reserva, asignado: q.asignado, condicionado: q.condicionado, carga: q.carga } : null };
  }

  /** Cada clase con lo suyo. Un pedido sin clase puede tomar de cualquiera: por eso baja el mínimo de todas, y los mínimos no se suman entre sí. */
  function clasesDe(suyas: FichaLote[], pedidos: PedidoVista[], id: string): ClasePT[] {
    const cual = (c: string) => (c === 'Sin clase definida' ? SIN_CLASE : c), vs = new Map((ve?.clases ?? []).filter((c) => c.base === id).map((c) => [cual(c.clase), c])), p = v!.productos.find((x) => x.grupo === 'terminado' && x.id === id);
    return [...new Set([...(p?.clases ?? []).map((c) => c.clase), ...vs.keys(), ...pedidos.map((x) => cual(x.clase))])].map((clase): ClasePT => {
      const c = p?.clases.find((x) => x.clase === clase), w = vs.get(clase), fs = suyas.filter((f) => f.clase === clase), ps = pedidos.filter((x) => cual(x.clase) === clase);
      const { min, max } = w ? w.libre : { min: 0, max: ve ? 0 : suma(fs.filter((f) => f.presentacion !== GRANEL).map((f) => f.kg - f.restringido)) };
      return { clase, falta: clase === SIN_CLASE, kg: c?.kg ?? 0, sinLiberar: c?.restringido ?? 0, libre: { min, max }, validar: max - min > T, faltante: suma(ps.map((x) => x.conLiberado)), envasar: suma(ps.map((x) => x.envasar)), demanda: suma(ps.map((x) => x.demanda)), reserva: w?.reserva ?? 0, asignado: suma(ps.filter((x) => !x.porValidar.length).map((x) => x.asignado)),
        presentaciones: (c?.presentaciones ?? []).map((y) => { const suyos = fs.filter((f) => f.presentacion === y.presentacion); return { ...y, sinLiberar: suma(suyos.map((f) => f.restringido)), reserva: suma(suyos.map((f) => f.reservado)) }; }) };
    }).sort((a, b) => Number(a.falta) - Number(b.falta) || a.clase.localeCompare(b.clase, 'es', { numeric: true }));
  }
}

const DIA = 86_400_000, dias = (a: string, b: string) => Math.round((Date.parse(b.slice(0, 10)) - Date.parse(a.slice(0, 10))) / DIA), enBolivia = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);
/** Edad, vigencia y papeles de cada lote. El turno de despacho es solo entre lotes liberados y vigentes de la misma clase y presentación. */
function lotesDe(d: DatosPanel, fs: (FichaLote & { base: string })[]): LotePT[] {
  const c = d.almacen?.calidad, orden = [...fs].filter((f) => f.kg - f.restringido > T).sort((a, b) => (a.vence ?? '9').localeCompare(b.vence ?? '9') || a.fecha.localeCompare(b.fecha) || a.codigo.localeCompare(b.codigo)), cuenta = new Map<string, number>(), turno = new Map(orden.map((f) => { const k = `${f.producto_id}|${f.presentacion}`, n = (cuenta.get(k) ?? 0) + 1; cuenta.set(k, n); return [f.id, n] as const; }));
  return fs.map((f): LotePT => { const salida = d.almacen?.terminados?.movimientos?.filter((m) => m.lote_id === f.id && m.tipo === 'carga').map((m) => m.en).sort().at(-1), an = c?.analisis.get(f.id)?.ultimo, desde = salida ? enBolivia(salida) : f.ultimaEntrada ? enBolivia(f.ultimaEntrada) : f.fecha; return { ...f, certificado: c ? c.certificados.get(f.id) ?? null : undefined, alDia: !an || !f.ultimaEntrada ? null : Date.parse(an) >= Date.parse(f.ultimaEntrada), edad: Math.max(0, dias(f.fecha, d.hoy)), restan: f.vence ? dias(d.hoy, f.vence) : null, quieto: Math.max(0, dias(desde, d.hoy)), salio: !!salida, turno: turno.get(f.id) ?? null }; });
}
/** Las ubicaciones con producto terminado y todos los silos de harina, también los vacíos. El espacio de uno no se descuenta del exceso de otro. */
function sitiosDe(v: VistaInv, porLote: Map<string, LotePT>): SitioPT[] {
  const silos = new Map((v.silos?.lista ?? []).map((s) => [s.codigo, s]));
  return v.posiciones.filter((p) => p.sector === 'harina' || p.lotes.some((l) => porLote.has(l.id))).map((p): SitioPT => { const s = p.sector === 'harina' ? silos.get(p.codigo) : undefined; return { id: p.id, codigo: p.codigo, productos: [...new Set(p.lotes.flatMap((l) => porLote.get(l.id)?.base ?? []))], silo: p.sector === 'harina', provisional: p.sinUbicar ? 'Nadie anotó dónde está' : p.virtual ? 'Ubicación virtual: junta lo que está por la planta' : null, kg: p.kg, terminado: limpio(suma(p.lotes.map((l) => porLote.get(l.id)?.kg ?? 0))), capacidad: s ? s.util ?? s.nominal : p.capacidad, capacidadComprobada: !!s && s.util !== null, libre: s ? s.libre : null, exceso: s?.exceso ?? 0, pct: s?.pct ?? null, fisico: p.fisico, enParte: p.enParte, diferencia: p.diferencia, cubierto: p.cubierto, evidencia: p.evidencia, prueba: p.prueba, metodo: p.metodo, responsable: p.responsable, restringido: p.restringido, accion: s?.accion ?? p.accion }; }).sort((a, b) => Number(b.silo) - Number(a.silo) || a.codigo.localeCompare(b.codigo, 'es', { numeric: true }));
}
/** Qué resolver primero: lo físico y Calidad, después lo vencido y lo de hoy, y al final lo que viene. Dos asuntos pueden hablar de los mismos kilos: no se suman. */
function asuntosDe(filas: FilaPT[], sitios: SitioPT[], fichas: LotePT[], v: VistaInv): AsuntoPT[] {
  const r: AsuntoPT[] = [], nombre = (id: string) => filas.find((f) => f.id === id)?.nombre ?? 'Varios', pocos = (xs: string[]) => `${xs.slice(0, 3).join(', ')}${xs.length > 3 ? ` y ${xs.length - 3} más` : ''}`, nada = { fecha: null, enlace: null, pedido: null };
  for (const s of sitios) if (s.exceso > T) r.push({ ...nada, id: `exceso-${s.id}`, nivel: 1, tono: 'alerta', base: s.productos[0] ?? '', producto: s.productos.map(nombre).join(', ') || 'Silo de harina', que: `Medir ${s.codigo} antes de descargar`, causa: `En libros tiene más de lo que entra: ${kg(s.kg)} para ${kg(s.capacidad!)}${s.capacidadComprobada ? '' : ' de capacidad de referencia'}`, kg: s.exceso, plazo: 'Antes de la próxima descarga', quien: 'Producción y Almacenes', ver: 'calidad' });
  for (const f of filas) {
    const suyos = fichas.filter((l) => l.base === f.id), sin = suyos.filter((l) => l.hayAnalisis === false && l.kg - l.restringido > T), riesgo = suma(f.pedidos.map((p) => p.riesgo)), vencidos = suyos.filter((l) => l.restan !== null && l.restan < 0), uno = { base: f.id, producto: f.nombre };
    if ((f.sinAnalisis ?? 0) > T) r.push({ ...nada, ...uno, id: `sin-analisis-${f.id}`, nivel: 1, tono: 'alerta', que: 'Comprobar el respaldo antes de cargar', causa: `Liberado sin análisis registrado: ${pocos(sin.map((l) => l.codigo))}`, kg: f.sinAnalisis, plazo: 'Antes de despacharlo', quien: 'Calidad', ver: 'calidad' });
    if (riesgo > T) r.push({ ...nada, ...uno, id: `riesgo-${f.id}`, nivel: 1, tono: 'alerta', que: 'Revisar reservas sobre producto detenido', causa: 'Una reserva no vuelve apto a un lote que Calidad detuvo', kg: riesgo, plazo: 'Antes de cargar', quien: 'Calidad y Comercial', ver: 'pedidos' });
    if (vencidos.length) r.push({ ...nada, ...uno, id: `vencido-${f.id}`, nivel: 1, tono: 'alerta', que: 'Separar lo vencido', causa: pocos(vencidos.map((l) => l.codigo)), kg: suma(vencidos.map((l) => l.kg)), plazo: 'Antes de cargar', quien: 'Calidad', ver: 'rotacion' });
    if (f.id !== 'sin-producto') for (const x of f.limites.filter((y) => y.kg === null)) r.push({ ...nada, ...uno, id: `duda-${f.id}-${x.que}`, nivel: 1, tono: 'alerta', que: 'No confirmar libre hasta aclararlo', causa: x.que, kg: null, plazo: 'Antes de ofrecer', quien: x.quien, ver: 'existencias' });
    // Una entrega puede tener tareas de varias áreas: cada una va en su renglón.
    for (const p of f.pedidos) {
      type K = 'kg' | 'reserva' | 'listo' | 'envasar' | 'espera' | 'producir'; const es = f.entregas.filter((e) => e.pedido === p.id), pre = es.filter((e) => e.fecha !== null && e.fecha <= v.hoy), post = es.filter((e) => e.fecha !== null && e.fecha > v.hoy), s = (xs: EntregaPT[], k: K) => limpio(suma(xs.map((e) => e[k]))), plazo = (x: string) => (x < v.hoy ? `Vencido desde el ${fechaBo(x)}` : x === v.hoy ? 'Hoy' : fechaBo(x));
      const pon = (id: string, xs: EntregaPT[], que: string, causa: string, k: number, quien: string, ver: VerPT) => { if (k <= T) return; const fecha = xs.map((e) => e.fecha!).sort()[0]!; r.push({ ...uno, id: `${id}-${p.id}`, nivel: fecha <= v.hoy ? 2 : 3, tono: fecha <= v.hoy ? 'alerta' : 'atencion', que, causa, kg: k, plazo: plazo(fecha), fecha, quien, ver, enlace: p.enlace, pedido: p.id }); };
      const sueltas = es.filter((e) => e.fecha === null); if (sueltas.length) r.push({ ...nada, ...uno, id: `calendario-${p.id}`, nivel: 4, tono: 'atencion', que: `Poner fecha al resto de ${p.venta}`, causa: 'Debe más de lo que dice su cronograma', kg: s(sueltas, 'kg'), plazo: 'Sin fecha', quien: 'Comercial', ver: 'pedidos', enlace: p.enlace, pedido: p.id });
      if (p.porValidar.length) { const con = es.filter((e) => e.fecha !== null); if (con.length) pon('definir', con, `Definir ${p.porValidar.join(' y ')} de ${p.venta}`, 'Hasta entonces no se sabe qué producto sirve ni qué queda libre', s(es, 'kg'), 'Comercial', 'pedidos'); continue; }
      const con = (xs: EntregaPT[], k: K) => xs.filter((e) => e[k] > T), faltan = [...new Set(pre.flatMap((e) => e.evidencia.faltan))];
      pon('entregar', pre.filter((e) => e.reserva + e.listo > T), `Verificar la entrega de ${p.venta}`, faltan.length ? `Asignado en libros. Falta ${faltan.join(', ')}` : 'Preparado y con sus respaldos', s(pre, 'reserva') + s(pre, 'listo'), 'Despacho', 'pedidos');
      for (const [n, xs] of [['a', pre], ['b', post]] as const) { pon(`envasar-${n}`, con(xs, 'envasar'), `Envasar para ${p.venta}`, 'Liberado a granel y asignado por fecha', s(xs, 'envasar'), 'Producción', 'pedidos'); pon(`dictaminar-${n}`, con(xs, 'espera'), `Dictaminar para ${p.venta}`, 'El producto existe y espera a Calidad', s(xs, 'espera'), 'Calidad', 'calidad'); pon(`producir-${n}`, con(xs, 'producir'), `Programar producción para ${p.venta}`, `Lo que hay ${p.clase === UNICA ? 'en planta' : `de ${p.clase}`} no alcanza, ni liberando lo pendiente`, s(xs, 'producir'), 'Planificación', 'proyeccion'); }
      if (p.antes.length) r.push({ ...uno, id: `cronograma-${p.id}`, nivel: p.antes[0]!.fecha <= v.hoy ? 2 : 3, tono: p.antes[0]!.fecha < v.hoy ? 'alerta' : 'atencion', que: `Confirmar la fecha de ${p.venta}`, causa: `El pedido vence el ${fechaBo(p.final!)}, pero su cronograma pide ${p.antes.map((x) => `${kg(x.kg)} el ${fechaBo(x.fecha)}`).join(' y ')}`, kg: suma(p.antes.map((x) => x.kg)), plazo: plazo(p.antes[0]!.fecha), fecha: p.antes[0]!.fecha, quien: 'Comercial', ver: 'pedidos', enlace: p.enlace, pedido: p.id });
    }
  }
  return r.sort((a, b) => a.nivel - b.nivel || (a.fecha ?? '').localeCompare(b.fecha ?? '') || (b.kg ?? 0) - (a.kg ?? 0));
}

// ───────── Proyección ─────────
export interface Supuesto { /** Primer día del tramo; lo anterior sin entregar va aparte y también se debe. */ desde: string; hasta: string; /** Kilos que liberaría Calidad. null: todo lo pendiente que sirve. */ libera: number | null; /** Kilos en envase que aceptaría el pedido sin especificar. */ acepta: number }
export interface Proyectado { /** Vencido o anterior al tramo, que sigue sin entregarse. */ anterior: number; tramo: number; acumulado: number; preparado: number; /** Vendido y listo a granel, dentro de lo preparado. */ envasar: number; espera: number; producir: number; /** Lo pendiente de Calidad que se usaría, según el supuesto. */ liberado: number; requerida: number; sinLiberar: number; liberandoTodo: number; sinEspecificar: number; posible: number; /** Del pedido sin especificar, lo que ni aceptando se cubre con lo que hay. */ sinCubrir: number; libre: number; plan: number | null; brecha: number | null; /** Primera entrega que no se cubre ni liberando lo pendiente. */ cierta: string | null; /** Primera que depende de un dictamen. */ condicionada: string | null }
/** Lo definido y lo que no está especificado van separados: no se da por cubierto un pedido que nadie sabe con qué se cumple. */
export function proyectar(f: Pick<FilaPT, 'entregas' | 'libre' | 'plan'>, x: Supuesto): Proyectado {
  const hasta = f.entregas.filter((e) => e.fecha !== null && e.fecha <= x.hasta), def = hasta.filter((e) => e.definido), sin = hasta.filter((e) => !e.definido), s = (xs: EntregaPT[], k: 'kg' | 'reserva' | 'listo' | 'envasar' | 'espera' | 'producir') => limpio(suma(xs.map((e) => e[k]))), espera = s(def, 'espera'), producir = s(def, 'producir'), liberado = Math.min(espera, Math.max(0, x.libera ?? espera)), requerida = limpio(espera + producir - liberado);
  const debe = limpio(s(sin, 'kg') - s(sin, 'reserva')), posible = Math.min(debe, limpio(suma(sin.map((e) => e.listo)))), acepta = Math.min(posible, Math.max(0, x.acepta)), plan = f.plan && limpio(suma(f.plan.filter((q) => q.fecha <= x.hasta).map((q) => q.kg)));
  return { anterior: s(hasta.filter((e) => e.fecha! < x.desde), 'kg'), tramo: s(hasta.filter((e) => e.fecha! >= x.desde), 'kg'), acumulado: s(hasta, 'kg'), preparado: limpio(s(def, 'reserva') + s(def, 'listo')), envasar: s(def, 'envasar'), espera, producir, liberado, requerida, sinLiberar: limpio(espera + producir), liberandoTodo: producir, sinEspecificar: debe, posible, sinCubrir: limpio(debe - acepta), libre: Math.max(0, limpio(f.libre.max - acepta)), plan, brecha: plan === null ? null : Math.max(0, limpio(requerida - plan)), cierta: def.find((e) => e.producir > T)?.fecha ?? null, condicionada: def.find((e) => e.espera > T)?.fecha ?? null };
}
export const TRAMOS_PT = [{ id: 'hoy', texto: 'Hoy', dias: 1 }, { id: '7', texto: '7 días', dias: 7 }, { id: '15', texto: '15 días', dias: 15 }, { id: '30', texto: '30 días', dias: 30 }] as const;
export const topeDe = (hoy: string, n: number) => ultimoDia(hoy, n);
/** Bultos completos y lo que no llena uno. Un pedido en sacos no se cumple con una fracción. */
export const bultos = (k: number, peso: number | null): { completos: number; resto: number } | null => { if (!peso) return null; const completos = Math.floor(limpio(k / peso)); return { completos, resto: limpio(k - completos * peso) }; };

/** El producto que pide la dirección: su identificador, o «harina» y «leche», que son los códigos de las líneas. */
export const leerProducto = (q: string | undefined, t: TerminadosVista, lineas: Record<string, string>): string => t.filas.find((f) => f.id === q || (!!q && lineas[q] === f.nombre))?.id ?? '';
export const textoLibre = (f: Pick<FilaPT, 'libre' | 'validar'>, k: (x: number) => string = kg): string => (f.validar ? `Por validar, entre ${k(f.libre.min)} y ${k(f.libre.max)}` : k(f.libre.min));
export const textoLimite = (x: Limite, k: (n: number) => string = kg) => (x.kg === null || x.que.includes(k(x.kg).replace('\u00a0', ' ')) ? x.que : `${x.que}, ${k(x.kg)}`);
/** Con saldo o con pedidos. Los demás se buscan en el catálogo. */
export const conActividad = (f: FilaPT) => f.kg > 0 || f.pedidos.length > 0;
