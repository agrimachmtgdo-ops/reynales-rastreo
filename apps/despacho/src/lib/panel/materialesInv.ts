import type { DatosAbasto, OrdenAbasto, PrecioAbasto, RecepcionAbasto } from './almacen.ts';
import type { BaseEsc } from './escenariosInv.ts';
import { suma } from './modelo.ts';
import { alcance, limpio, repartir, ritmoInsumo, valuar, type Alcance, type Proyeccion, type Ritmo, type Valuado } from './reglasInv.ts';
import { calidadDe, comprometidoDe, pedidoDelPlan, restringidoDe, type Comprometido, type FichaLote, type Grupo, type Medido, type PosicionVista, type VistaInv } from './resumenInv.ts';
import type { DatosPanel } from './vistas.ts';

/**
 * La pestaña Materiales (01.03-B): lo que no es producto terminado, primero por producto y después en ocho vistas, sobre la misma instantánea del Resumen (01.03-A).
 * Los saldos, lo utilizable, el consumo de 30 días y sus fechas son los del Resumen: aquí no se vuelven a calcular. Solo consulta: no compra, libera, declara, cuenta ni ajusta.
 */
export const VENTANAS = [7, 15, 30, 60, 90] as const;
/** Desde cuántos días de cobertura se señala un exceso. Es una referencia para revisar: Gerencia no fijó un máximo. */
export const DIAS_EXCESO = 90;
export const VER_MAT = [{ id: 'resumen', texto: 'Resumen' }, { id: 'existencias', texto: 'Existencias' }, { id: 'mapa', texto: 'Mapa de planta' }, { id: 'consumos', texto: 'Consumos' }, { id: 'abastecimiento', texto: 'Abastecimiento' }, { id: 'compras', texto: 'Compras y arribos' }, { id: 'calidad', texto: 'Calidad' }, { id: 'conciliacion', texto: 'Conciliación' }] as const;
export type VerMat = (typeof VER_MAT)[number]['id'];
export const leerVerMat = (v: string | undefined): VerMat => (VER_MAT.some((x) => x.id === v) ? (v as VerMat) : 'resumen');

export interface VentanaMat { ventana: number; /** null: el ERP no tiene consumos en ese tiempo. */ r: Ritmo | null; /** Días en que se usó este material. */ efectivos: number; /** Kilos por día de uso. */ operativa: number | null }
export interface LineaMat { linea: string; porDia: boolean; kg: number; medido: number; estimado: number; /** Lo que produjo la línea en los mismos turnos o días. */ producido: number; kgt: number | null; /** Parte de lo que consumió la línea. */ mezcla: number | null; /** Según la fórmula aprobada, en kg por tonelada. */ estandar: number | null; /** Turnos o días con consumo y sin producción anotada. */ sinProduccion: number }
export interface UsoMat { fecha: string; linea: string; /** null: la línea anota por día, o el consumo no dice su turno. */ turno: string | null; jefe: string | null; estado: string; kg: number; medido: number; producido: number | null; kgt: number | null; mezcla: number | null; estandar: number | null; lotes: string[] }
export interface ProveedorMat { proveedor: string; entregas: number; kg: number; /** Entregas sin peso neto. */ sinPeso: number; parte: number | null; aceptado: number; dictaminado: number; aceptacion: number | null; ultima: string; ordenes: number | null; conPlazo: number; aTiempo: number; /** Días de la orden a la última recepción. */ plazo: number | null }
export interface EdadMat { rango: string; kg: number; importes: Valuado['importes'] }
export interface AsuntoMat { id: string; /** El orden que fijó Gerencia. */ nivel: 1 | 2 | 3 | 4; material: string; producto: string; que: string; cantidad: number | null; impacto: string; plazo: string; responsable: string; accion: string; ver: VerMat; tono: 'alerta' | 'atencion' }
export const NIVEL_MAT = { 1: 'Uso y paradas', 2: 'Compra fuera de plazo', 3: 'Diferencias por aclarar', 4: 'Exceso' } as const;
export interface FilaMat {
  id: string; nombre: string; grupo: Grupo; /** false: se genera en planta, no se compra. */ compra: boolean; lotes: number; kg: number; negativos: number; restringido: number; comprometido: Comprometido | null; utilizable: number;
  /** Lo que quedaría al declarar el consumo pendiente. null: nada pendiente lo toca. */ posterior: { min: number; max: number } | null; /** Lo que falta para dar por firme lo utilizable. */ provisional: string[];
  usos: string[]; usado: string[]; sitios: string[]; proveedores: string[]; medido: Medido; seguridad: number | null; ritmo: Ritmo | null; historico: Alcance; fechas: Proyeccion | null; ventanas: VentanaMat[]; diario: { fecha: string; kg: number; estimado: number; registro: boolean }[]; lineas: LineaMat[]; turnos: UsoMat[]; base: BaseEsc;
  suministro: ProveedorMat[]; programados: { fecha: string; kg: number; proveedor: string | null }[]; atrasado: number; valor: Valuado | null; edades: EdadMat[]; precio: PrecioAbasto | null; accion: { que: string; quien: string; tono: 'alerta' | 'atencion' | null };
}
export interface HisVista { id: string; nombre: string; desde: string; apertura: number; generado: number; consumido: number; otros: number; saldo: number; pendiente: { total: number; tope: number; turnos: { id: string; fecha: string; turno: string; responsable: string | null; kg: number }[] } | null; con: string | null; reparto: ReturnType<typeof repartir> | null }
export interface LoteMat { id: string; codigo: string; material: string; producto: string; grupo: Grupo; usos: string[]; proveedor: string; f: FichaLote; responsable: string | null; metodo: string | null; especificacion: string; resultados: string; resultadoEn: string | null }
export interface RecepcionMat extends RecepcionAbasto { material: string; producto: string; codigo: string | null; /** Estado de Calidad del lote al que entró. */ lote: string | null }
export interface MaterialesVista { hoy: string; leido: string; corte: string; sinLeer: string[]; veCostos: boolean; bloquea: boolean | null; filas: FilaMat[]; lotes: LoteMat[]; posiciones: PosicionVista[]; asuntos: AsuntoMat[]; his: HisVista | null; ordenes: OrdenAbasto[] | null; recepciones: RecepcionMat[] | null; tardios: { material: string; producto: string; fecha: string; en: string; kg: number }[]; bultos: DatosAbasto['bultos']; total: { kg: number; conciliado: number } }

const DIA = 86_400_000, mas = (f: string, n: number) => new Date(Date.parse(f) + n * DIA).toISOString().slice(0, 10), diaBo = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10), entre = (a: string, b: string) => Math.round((Date.parse(b.slice(0, 10)) - Date.parse(a.slice(0, 10))) / DIA);
const ESTADO: Record<string, string> = { abierto: 'Turno abierto', cerrado: 'Cerrado, por aprobar', aprobado: 'Aprobado' };
const RANGOS = [['Hasta 30 días', 30], ['31 a 60 días', 60], ['61 a 90 días', 90], ['Más de 90 días', Infinity]] as const, T = 0.0005;
const porT = (kg: number, producido: number) => (producido > 0 ? (kg / producido) * 1000 : null);

/** null: hay un conteo a ciegas o no se pudieron leer los lotes, igual que en el Resumen. */
export function materialesInv(d: DatosPanel, v: VistaInv | null): MaterialesVista | null {
  if (!v || !d.almacen?.lotes) return null;
  const a = d.almacen, inv = d.inventario!, ab = a.abasto, det = a.detalle, usos = ab?.usos ?? a.consumos ?? null, ls = a.lotes!.filter((l) => l.kg > 0), propios = v.productos.filter((p) => p.grupo !== 'terminado'), insumo = new Map((v.insumos ?? []).map((x) => [x.id, x]));
  const terminados = new Set(v.productos.filter((p) => p.grupo === 'terminado').map((p) => p.id)), ids = [...new Set([...(v.insumos ?? []).map((x) => x.id), ...propios.map((p) => p.id), ...v.fichas.filter((f) => f.kg < 0 && f.grupo !== 'terminado').map((f) => f.producto_id)])].filter((id) => !terminados.has(id) || insumo.has(id));
  const suyas = (id: string) => v.fichas.filter((f) => f.producto_id === id && f.grupo !== 'terminado'), nombre = (id: string) => insumo.get(id)?.nombre ?? propios.find((p) => p.id === id)?.nombre ?? inv.nombres.get(id) ?? suyas(id)[0]?.producto ?? 'Sin nombre';
  const linea = new Map((ab?.lineas ?? []).map((l) => [l.id, l])), nombreLinea = (id: string | null | undefined) => (id && (linea.get(id)?.nombre ?? det?.lineas?.find((l) => l.id === id)?.nombre)) || 'Sin línea', desde30 = mas(v.hoy, -30), ayer = mas(v.hoy, -1);
  const estandar = (id: string, l: string) => { const f = det?.plan?.formulas.find((q) => q.linea_id === l && q.partes.some((p) => p.producto_id === id)), r = det?.lineas?.find((q) => q.id === l)?.rendimiento; return f && r ? (1000 / (r / 100)) * (f.partes.find((p) => p.producto_id === id)!.pct / 100) : null; };

  // Cada consumo cae en un turno o, si la línea anota por día, en su día: con lo que produjo ese mismo turno o día.
  type Grupa = { fecha: string; linea: string; turno: string | null; kg: Map<string, { kg: number; medido: number }>; total: number; producido: number | null };
  const turno = new Map((ab?.turnos ?? []).map((t) => [t.id, t])), grupas = new Map<string, Grupa>();
  for (const c of usos ?? []) {
    if (c.fecha < desde30 || c.fecha > ayer || (c.clase && c.clase === 'terminado')) continue;
    const l = c.linea_id ?? '', t = !linea.get(l)?.porDia && c.turno_id ? c.turno_id : null, k = `${c.fecha}|${l}|${t ?? ''}`, g = grupas.get(k) ?? { fecha: c.fecha, linea: l, turno: t, kg: new Map(), total: 0, producido: !ab?.turnos ? null : t ? turno.get(t)?.producido ?? null : suma(ab.turnos.filter((x) => x.fecha === c.fecha && x.linea_id === l).map((x) => x.producido)) };
    const x = g.kg.get(c.producto_id) ?? { kg: 0, medido: 0 }; g.kg.set(c.producto_id, { kg: x.kg + c.kg, medido: x.medido + (c.estimado ? 0 : c.kg) }); g.total += c.kg; grupas.set(k, g);
  }
  const gs = [...grupas.values()].sort((p, q) => q.fecha.localeCompare(p.fecha) || p.linea.localeCompare(q.linea) || (p.turno ?? '').localeCompare(q.turno ?? ''));
  const turnosDe = (id: string): UsoMat[] => gs.flatMap((g): UsoMat[] => { const x = g.kg.get(id), ts = g.turno ? [turno.get(g.turno)] : (ab?.turnos ?? []).filter((t) => t.fecha === g.fecha && t.linea_id === g.linea), t = g.turno ? ts[0] : undefined; if (!x || Math.abs(x.kg) < T) return []; return [{ fecha: g.fecha, linea: nombreLinea(g.linea), turno: t?.turno ?? null, jefe: t?.jefe ?? null, estado: t ? ESTADO[t.estado] ?? t.estado : ts.length ? (ts.every((y) => y?.estado === 'aprobado') ? 'Aprobado' : 'Por aprobar') : 'Sin turno', kg: limpio(x.kg), medido: limpio(x.medido), producido: g.producido, kgt: g.producido === null ? null : porT(x.kg, g.producido), mezcla: g.total > 0 ? (x.kg / g.total) * 100 : null, estandar: estandar(id, g.linea), lotes: ts.flatMap((y) => y?.lotes ?? []) }]; });
  const lineasDe = (id: string): LineaMat[] => [...new Set(gs.filter((g) => g.kg.has(id)).map((g) => g.linea))].flatMap((l): LineaMat[] => {
    // El denominador es lo producido en los turnos con consumo anotado: el mismo alcance que el numerador.
    const xs = gs.filter((g) => g.linea === l && Math.abs(g.total) > T), kg = limpio(suma(xs.map((g) => g.kg.get(id)?.kg ?? 0))), medido = limpio(suma(xs.map((g) => g.kg.get(id)?.medido ?? 0))), producido = suma(xs.map((g) => g.producido ?? 0)), total = suma(xs.map((g) => g.total));
    return kg <= T ? [] : [{ linea: nombreLinea(l), porDia: !!linea.get(l)?.porDia, kg, medido, estimado: limpio(kg - medido), producido, kgt: ab?.turnos ? porT(kg, producido) : null, mezcla: total > 0 ? (kg / total) * 100 : null, estandar: estandar(id, l), sinProduccion: xs.filter((g) => !g.producido && (g.kg.get(id)?.kg ?? 0) > T).length }];
  });

  const his = hisDe(), compartida = his?.reparto ? his : null;
  const filas = ids.map(filaDe), porId = new Map(filas.map((f) => [f.id, f])), codigo = new Map(v.fichas.map((f) => [f.id, f])), recepciones = ab?.recepciones?.map((r): RecepcionMat => ({ ...r, material: r.producto_id, producto: nombre(r.producto_id), codigo: (r.lote_id && codigo.get(r.lote_id)?.codigo) || null, lote: (r.lote_id && codigo.get(r.lote_id)?.estado) || null })) ?? null;
  const asuntos = asuntosDe(); for (const f of filas) f.accion = accionDe(f);
  const lotes = v.fichas.filter((f) => f.grupo !== 'terminado' && f.kg !== 0).map(loteDe), sitios = new Set(lotes.map((l) => l.f.posicion));
  return {
    hoy: v.hoy, leido: v.leido, corte: v.corte, veCostos: !!ab?.veCostos && !!v.valor?.acceso, bloquea: a.calidad?.bloquea ?? null, filas, lotes, asuntos, his, ordenes: ab?.ordenes ?? null, recepciones, bultos: ab?.bultos ?? null,
    posiciones: v.posiciones.filter((p) => sitios.has(p.id) || (!p.kg && (p.sector === 'materia' || p.sector === 'ingredientes' || p.sector === 'otros'))), total: { kg: limpio(suma(filas.map((f) => f.kg))), conciliado: limpio(v.total - suma(v.fichas.filter((f) => f.grupo === 'terminado').map((f) => f.kg))) },
    // Un consumo de un día que se anotó dos o más días después: entra en su fecha, y se dice.
    tardios: (usos ?? []).filter((c) => c.en && c.fecha >= desde30 && Math.abs(c.kg) > T && entre(c.fecha, diaBo(c.en)) > 1).map((c) => ({ material: c.producto_id, producto: nombre(c.producto_id), fecha: c.fecha, en: c.en!, kg: limpio(c.kg) })).sort((p, q) => q.en.localeCompare(p.en)),
    sinLeer: [...new Set([...v.pendientes.filter((x) => !['Turnos y cierres', 'Conteo general', 'Existencias comerciales'].includes(x)), ...(!ab ? ['Abastecimiento'] : [...(!ab.usos ? ['Consumos'] : []), ...(!ab.turnos ? ['Producción por turno'] : []), ...(!ab.lineas ? ['Capacidad de las líneas'] : []), ...(!ab.arribos ? ['Arribos programados'] : []), ...(!ab.ordenes ? ['Órdenes de compra'] : []), ...(!ab.recepciones ? ['Recepciones'] : []), ...(ab.his && (!ab.his.movimientos || !ab.his.pendiente) ? ['Conciliación del extraído'] : []), ...(ab.veCostos && !ab.precios ? ['Precios de compra'] : []), ...(!ab.limites || !ab.resultados ? ['Resultados de laboratorio'] : [])])])],
  };

  /** Lo que se genera y se vuelve a usar. La apertura sale del saldo hacia atrás: así la cuenta cierra con los libros y no con una estimación. */
  function hisDe(): HisVista | null {
    const h = ab?.his; if (!h?.movimientos) return null;
    const saldo = limpio(suma(suyas(h.producto_id).map((f) => f.kg))), ms = h.movimientos.filter((m) => m.fecha >= desde30), de = (f: (t: string) => boolean) => limpio(suma(ms.filter((m) => f(m.tipo)).map((m) => m.kg))), prod = (t: string) => t === 'produccion' || t === 'anulacion_produccion', uso = (t: string) => t === 'consumo' || t === 'anulacion_consumo', generado = de(prod), consumido = limpio(-de(uso)), otros = de((t) => !prod(t) && !uso(t));
    // Lo pendiente salió del extraído, de la soya del mismo turno o de los dos: es una sola cantidad.
    const p = h.pendiente, otra = p?.silo_soya ? v!.fichas.find((f) => f.donde === p.silo_soya && f.grupo === 'materia_prima' && f.kg > 0)?.producto_id ?? null : null;
    return { id: h.producto_id, nombre: nombre(h.producto_id), desde: desde30, apertura: limpio(saldo - generado + consumido - otros), generado, consumido, otros, saldo, pendiente: p && { total: p.total, tope: p.tope, turnos: p.turnos }, con: otra, reparto: p && p.total > T && otra ? repartir(p.total, libre(h.producto_id), libre(otra), p.tope) : null };
  }
  function deLotes(id: string) { const suyos = ls.filter((l) => l.producto_id === id && l.clase !== 'terminado'), kg = suma(suyos.map((l) => l.kg)), restringido = suma(suyos.map((l) => restringidoDe(calidadDe(l, d)))), comprometido = comprometidoDe(id, suyos, d); return { suyos, kg, restringido, comprometido, utilizable: limpio(kg - restringido - (comprometido?.total ?? 0)) }; }
  function libre(id: string) { return insumo.get(id)?.utilizable ?? deLotes(id).utilizable; }

  function filaDe(id: string): FilaMat {
    const x = insumo.get(id), q = x ?? deLotes(id), fs = suyas(id), p = propios.find((y) => y.id === id), grupo = x?.grupo ?? p?.grupo ?? fs[0]?.grupo ?? 'otro', positivos = fs.filter((f) => f.kg > 0), usan = (ab?.lineas ?? []).filter((l) => (x?.usos ?? []).includes(l.nombre) || (x?.usado ?? []).includes(l.nombre)), lineas = lineasDe(id);
    const ritmo = x?.ritmo ?? (usos ? ritmoInsumo(usos, id, v!.hoy) : null), porDia = new Map<string, { kg: number; estimado: number }>(), registro = new Set((usos ?? []).map((c) => c.fecha));
    for (const c of usos ?? []) if (c.producto_id === id) { const y = porDia.get(c.fecha) ?? { kg: 0, estimado: 0 }; porDia.set(c.fecha, { kg: y.kg + c.kg, estimado: y.estimado + (c.estimado ? c.kg : 0) }); }
    const ventanas = VENTANAS.map((n): VentanaMat => { const r = n === 30 ? ritmo : usos ? ritmoInsumo(usos, id, v!.hoy, n) : null, con = r ? [...porDia].filter(([f, y]) => f >= r.desde && f <= r.hasta && y.kg > T).length : 0; return { ventana: n, r, efectivos: con, operativa: r && con ? Math.max(0, r.kg) / con : null }; });
    const largo = ventanas.at(-1)!.r, diario = largo ? Array.from({ length: largo.dias }, (_, i) => mas(largo.desde, i)).map((f) => ({ fecha: f, kg: limpio(porDia.get(f)?.kg ?? 0), estimado: limpio(porDia.get(f)?.estimado ?? 0), registro: registro.has(f) })) : [];
    const r = compartida?.reparto, toca = r ? (id === compartida!.id ? { de: r.deA, queda: r.a } : id === compartida!.con ? { de: { min: limpio(compartida!.pendiente!.total - r.insuficiente - r.deA.max), max: limpio(compartida!.pendiente!.total - r.insuficiente - r.deA.min) }, queda: r.b } : null) : null;
    const plan = det ? pedidoDelPlan(d, id, usan) : { pide: [], sinPlan: 'No se pudieron leer el plan o las fórmulas' }, nombres = new Map((ab?.lineas ?? []).map((l) => [l.id, l.nombre])), generado = his?.id === id && ritmo ? Math.max(0, his.generado) / ritmo.dias : 0, valor = v!.valor?.acceso && v!.valor.leido ? valuar(positivos) : null, precios = (ab?.precios ?? []).filter((y) => y.producto_id === id);
    const materia = inv.materias?.find((m) => m.productoId === id), arribos = (ab?.arribos ?? [...(materia?.arribos ?? []), ...(materia?.atrasados ?? [])].map((y) => ({ producto_id: id, fecha: y.fecha, kg: Number(y.kg), proveedor: y.proveedor ?? null }))).filter((y) => y.producto_id === id), programados = arribos.filter((y) => y.fecha > v!.hoy).map(({ fecha, kg, proveedor }) => ({ fecha, kg, proveedor }));
    const provisional = [...(x?.comprometido === null || q.comprometido === null ? ['No se pudo leer lo comprometido'] : []), ...(a.calidad === null ? ['No se pudo leer Calidad'] : []), ...(toca ? ['Hay consumo sin declarar'] : []), ...(fs.some((f) => f.kg < 0) ? ['Tiene saldos negativos'] : [])];
    return {
      id, nombre: nombre(id), grupo, compra: grupo !== 'subproducto', lotes: positivos.length, kg: q.kg, negativos: limpio(suma(fs.filter((f) => f.kg < 0).map((f) => f.kg))), restringido: q.restringido, comprometido: q.comprometido, utilizable: q.utilizable, posterior: toca && toca.queda, provisional,
      usos: x?.usos ?? [], usado: x?.usado ?? [], sitios: x?.sitios ?? [...new Set(positivos.map((f) => f.donde))].sort(), proveedores: x?.proveedores ?? [...new Set(positivos.flatMap((f) => (f.recepciones ?? []).map((y) => y.proveedor)))].sort(), medido: x?.medido ?? p?.medido ?? { estado: 'sin', fisico: null, base: 0, cubre: 0, junto: 0, kg: 0, diferencia: null, fecha: null, enteras: 0, donde: 0 }, seguridad: x?.seguridad ?? null, ritmo, historico: x?.historico ?? alcance(q.utilizable, ritmo && ritmo.diario, v!.hoy), fechas: x?.fechas ?? null, ventanas, diario, lineas, turnos: turnosDe(id),
      base: { hoy: v!.hoy, utilizable: q.utilizable, diario: ritmo && ritmo.diario, dias: ritmo?.dias ?? 0, aprobado: plan.pide, sinPlan: plan.sinPlan, plan: (det?.plan?.dias ?? []).filter((y) => usan.some((l) => l.id === y.linea_id)).map((y) => ({ linea: nombres.get(y.linea_id)!, fecha: y.fecha, kg: y.kg })), lineas: usan.map((l) => ({ linea: l.nombre, kgt: lineas.find((y) => y.linea === l.nombre)?.kgt ?? null, nominal: l.nominal, factor: l.factor })), programados: programados.map(({ fecha, kg }) => ({ fecha, kg })), seguridad: x?.seguridad ?? null, genera: generado, serie: diario.map((y) => y.kg), pendiente: toca && toca.de },
      suministro: proveedoresDe(id), programados, atrasado: suma(arribos.filter((y) => y.fecha <= v!.hoy).map((y) => y.kg)), valor, edades: RANGOS.map(([rango, tope], i) => { const de = i ? RANGOS[i - 1]![1] : -Infinity, y = positivos.filter((f) => { const e = entre(f.fecha, v!.hoy); return e > de && e <= tope; }); return { rango, kg: limpio(suma(y.map((f) => f.kg))), importes: valor ? valuar(y).importes : [] }; }),
      precio: precios.find((y) => y.tipo === 'aprobado') ?? precios[0] ?? null, accion: { que: '', quien: '', tono: null },
    };
  }

  function proveedoresDe(id: string): ProveedorMat[] {
    const rs = (ab?.recepciones ?? []).filter((r) => r.producto_id === id), total = suma(rs.map((r) => (r.decision === 'rechazada' ? 0 : r.neto ?? 0)));
    return [...new Set(rs.map((r) => r.proveedor_id ?? r.proveedor))].map((k): ProveedorMat => {
      const xs = rs.filter((r) => (r.proveedor_id ?? r.proveedor) === k), con = xs.filter((r) => r.decision && r.neto !== null), dictaminado = suma(con.map((r) => r.neto!)), aceptado = suma(con.filter((r) => r.decision !== 'rechazada').map((r) => r.neto!)), kg = suma(xs.map((r) => (r.decision === 'rechazada' ? 0 : r.neto ?? 0))), tercero = xs.find((r) => r.tercero_id)?.tercero_id;
      const os = ab?.ordenes?.filter((o) => tercero && o.tercero_id === tercero) ?? null, llenas = (os ?? []).filter((o) => o.ultima && o.lineas.length && o.lineas.every((l) => l.recibido >= l.pedido - T)), prometidas = (os ?? []).filter((o) => o.espera && (llenas.includes(o) || o.espera < v!.hoy)), plazos = llenas.map((o) => entre(o.aprobada ? diaBo(o.aprobada) : o.fecha, o.ultima!));
      return { proveedor: xs[0]!.proveedor, entregas: xs.length, kg, sinPeso: xs.filter((r) => r.neto === null).length, parte: total > 0 ? (kg / total) * 100 : null, aceptado, dictaminado, aceptacion: dictaminado > 0 ? (aceptado / dictaminado) * 100 : null, ultima: xs.map((r) => r.fecha).sort().at(-1)!, ordenes: os && os.length, conPlazo: prometidas.length, aTiempo: prometidas.filter((o) => llenas.includes(o) && diaBo(`${o.ultima!.slice(0, 10)}T12:00:00Z`) <= o.espera!).length, plazo: plazos.length ? suma(plazos) / plazos.length : null };
    }).sort((p, q) => q.kg - p.kg);
  }

  function loteDe(f: FichaLote): LoteMat {
    const fila = porId.get(f.producto_id), pos = v!.posiciones.find((p) => p.id === f.posicion), lim = (ab?.limites ?? []).filter((l) => l.producto_id === f.producto_id), res = ab?.resultados?.get(f.id), rec = (ab?.recepciones ?? []).filter((r) => r.lote_id === f.id && r.resultados.length)[0], c = (x: number) => x.toLocaleString('es-BO', { maximumFractionDigits: 3 });
    return {
      id: f.id, codigo: f.codigo, material: f.producto_id, producto: nombre(f.producto_id), grupo: f.grupo, usos: fila?.usos ?? [], proveedor: [...new Set((f.recepciones ?? []).map((r) => r.proveedor))].join(', ') || (f.recepciones === null ? 'No se pudo leer' : 'Sin proveedor anotado'), f, responsable: f.fisico !== null ? pos?.responsable ?? null : null, metodo: f.fisico !== null ? pos?.metodo ?? null : null,
      especificacion: !ab?.limites ? 'No se pudo leer' : lim.length ? lim.map((l) => `${l.nombre}${l.minimo !== null ? ` desde ${c(l.minimo)}` : ''}${l.maximo !== null ? ` hasta ${c(l.maximo)}` : ''}${l.unidad ? ` ${l.unidad}` : ''}`).join('; ') : 'Sin especificación registrada',
      resultados: !ab?.resultados ? 'No se pudo leer' : res ? res.valores.map((y) => `${y.que}: ${y.valor}`).join('; ') || 'Análisis sin valores anotados' : rec ? `Al recibir: ${rec.resultados.map((y) => `${y.que.toLowerCase()} ${c(y.valor)} %`).join(', ')}` : 'Sin resultados', resultadoEn: res?.en ?? rec?.fecha ?? null,
    };
  }

  /** Lo que hay que resolver, en el orden de Gerencia: uso y paradas, compra fuera de plazo, diferencias y exceso. Cada asunto sale de un dato leído. */
  function asuntosDe(): AsuntoMat[] {
    const r: AsuntoMat[] = [], poner = (f: Pick<FilaMat, 'id' | 'nombre'>, x: Omit<AsuntoMat, 'id' | 'material' | 'producto'>, k: string) => r.push({ id: `${k}-${f.id}`, material: f.id, producto: f.nombre, ...x }), sin = 'Sin plazo fijado', dm = (f: string) => `${f.slice(8, 10)}/${f.slice(5, 7)}/${f.slice(0, 4)}`;
    for (const f of filas) {
      const dias = f.historico.tipo === 'dias' ? Math.floor(f.historico.dias) : null;
      if (f.compra && dias !== null && dias < 14) poner(f, { nivel: 1, que: dias < 1 ? 'No cubre un día completo' : `Alcanza ${dias} ${dias === 1 ? 'día completo' : 'días completos'}`, cantidad: f.utilizable, impacto: 'Sin este material la línea para o cambia la mezcla', plazo: f.fechas?.faltante ? `Falta desde el ${dm(f.fechas.faltante)}` : sin, responsable: 'Compras', accion: 'Confirmar cantidad y fecha de entrega', ver: 'abastecimiento', tono: dias < 7 ? 'alerta' : 'atencion' }, 'uso');
      if (f.negativos < 0) poner(f, { nivel: 1, que: 'Saldo negativo en libros', cantidad: f.negativos, impacto: 'Se consumió más de lo que figuraba: lo utilizable no es firme', plazo: 'Antes del próximo cierre', responsable: 'Almacenes', accion: 'Revisar los movimientos del lote', ver: 'conciliacion', tono: 'alerta' }, 'negativo');
      if (f.restringido > 0) poner(f, { nivel: 1, que: 'Sin liberar por Calidad', cantidad: f.restringido, impacto: a.calidad?.bloquea ? 'No se puede cargar hasta que Calidad decida' : 'El ERP avisa, pero no impide usarlo', plazo: 'Antes de usarlo', responsable: 'Calidad', accion: 'Dictaminar o separar', ver: 'calidad', tono: 'atencion' }, 'calidad');
      if (f.comprometido && f.comprometido.enRiesgo > 0) poner(f, { nivel: 1, que: 'Reservado sin producto libre que lo respalde', cantidad: f.comprometido.enRiesgo, impacto: 'La reserva cuenta con kilos que no pueden salir', plazo: sin, responsable: 'Planificación y Calidad', accion: 'Revisar la reserva', ver: 'existencias', tono: 'alerta' }, 'reserva');
      if (f.atrasado > 0) poner(f, { nivel: 2, que: 'Arribo programado que no figura recibido', cantidad: f.atrasado, impacto: 'No está en libros ni en la proyección', plazo: 'Vencido', responsable: 'Compras', accion: 'Confirmar una fecha nueva o darlo de baja', ver: 'compras', tono: 'alerta' }, 'arribo');
      const dif = f.medido.diferencia; if (dif && Math.abs(dif.kg) > T) poner(f, { nivel: 3, que: 'Lo medido no coincide con los libros', cantidad: dif.kg, impacto: 'La diferencia es solo de lo que se midió', plazo: sin, responsable: 'Almacenes', accion: 'Recontar y documentar la causa', ver: 'conciliacion', tono: 'atencion' }, 'fisico');
      const malos = suyas(f.id).filter((y) => y.cuadre !== null && y.cuadre !== 0); if (malos.length) poner(f, { nivel: 3, que: `${malos.length} ${malos.length === 1 ? 'lote no cuadra' : 'lotes no cuadran'} con sus movimientos`, cantidad: limpio(suma(malos.map((y) => y.cuadre))), impacto: 'El saldo no se explica con lo registrado', plazo: sin, responsable: 'Administración del ERP', accion: 'Revisar el lote', ver: 'conciliacion', tono: 'alerta' }, 'cuadre');
      if (f.compra && dias !== null && dias > DIAS_EXCESO) poner(f, { nivel: 4, que: `Cubre ${dias} días al consumo registrado`, cantidad: f.utilizable, impacto: 'Inmoviliza dinero y lugar', plazo: sin, responsable: 'Gerencia y Compras', accion: 'Revisar antes de volver a comprar', ver: 'existencias', tono: 'atencion' }, 'exceso');
    }
    if (his?.pendiente && his.pendiente.total > T) poner({ id: his.id, nombre: his.nombre }, { nivel: 3, que: `${his.pendiente.turnos.length} ${his.pendiente.turnos.length === 1 ? 'turno no declaró' : 'turnos no declararon'} cuánto usó`, cantidad: his.pendiente.total, impacto: his.reparto && his.reparto.insuficiente > 0 ? 'Lo que falta declarar es más de lo que hay' : 'Salió del extraído o de la soya: se descuenta una sola vez', plazo: sin, responsable: 'Producción', accion: 'Declarar el consumo en su turno', ver: 'conciliacion', tono: 'atencion' }, 'declarar');
    for (const o of ab?.ordenes ?? []) if (o.espera && o.espera < v!.hoy && o.estado !== 'cerrada' && o.lineas.some((l) => l.recibido < l.pedido - T)) r.push({ id: `orden-${o.id}`, nivel: 2, material: '', producto: o.lineas.map((l) => l.texto).join(', ') || o.numero, que: `Orden ${o.numero} sin completar`, cantidad: null, impacto: `${o.proveedor} no completó lo pedido`, plazo: `Venció el ${dm(o.espera)}`, responsable: 'Compras', accion: 'Pedir fecha al proveedor', ver: 'compras', tono: 'alerta' });
    return r.sort((p, q) => p.nivel - q.nivel || (p.tono === q.tono ? 0 : p.tono === 'alerta' ? -1 : 1));
  }
  function accionDe(f: FilaMat): FilaMat['accion'] {
    const x = asuntos.find((y) => y.material === f.id); if (x) return { que: `${x.accion}: ${x.que.charAt(0).toLowerCase()}${x.que.slice(1)}`, quien: x.responsable, tono: x.tono };
    if (!f.compra) return { que: f.id === his?.id ? 'Seguir usándolo en la mezcla autorizada' : 'Definir su destino', quien: f.id === his?.id ? 'Producción' : 'Gerencia', tono: null };
    if (f.historico.tipo !== 'dias') return { que: f.historico.tipo === 'sin-consumo' ? 'Confirmar si se seguirá usando' : 'Registrar su consumo', quien: 'Producción', tono: null };
    return f.seguridad === null ? { que: 'Fijar stock de seguridad y plazo de entrega', quien: 'Gerencia y Compras', tono: null } : { que: 'Nada por ahora', quien: 'Compras', tono: null };
  }
}
/** El producto que pide la dirección, si existe. */
export const leerMaterial = (x: string | undefined, v: MaterialesVista): string => (x && v.filas.some((f) => f.id === x) ? x : '');
