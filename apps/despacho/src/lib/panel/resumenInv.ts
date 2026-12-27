/**
 * Panel gerencial · Resumen de Inventarios y Calidad (01.03-A). Una sola instantánea con lo que muestran sus seis detalles, el Excel y el PDF: así ninguna cifra sale de otro universo.
 * Las fórmulas están en reglasInv.ts. Todo en kilos con sus decimales; la pantalla elige kilos o toneladas. No registra, libera, reserva, cuenta ni ajusta.
 * El servidor no la arma para quien cuenta a ciegas ni cuando no se sabe si hay un conteo abierto.
 */
import { fechaBo, fechaHoraBo } from '../fechas.ts';
import type { Compromiso } from '../existencias.ts';
import { nombrePresentacion } from '../lotes.ts';
import { familia, textoEvidencia, ubicaciones, type LoteStock, type Sector, type Ubicacion } from './almacen.ts';
import { ritmoHarina } from './capacidad.ts';
import type { CierrePendiente } from './cierres.ts';
import { saldosOcultos } from './inventario.ts';
import { num, suma, type Fuente } from './modelo.ts';
import { EVIDENCIA, PORCION, PRECEDENCIA, VIGENCIA_DIAS, brechas, cobertura, desfase, diferenciaDe, espacio, hasta, pendientesDe, porciones, rangoLibre, vigente, type Cobertura, type EstadoEvidencia, type Parte, type Pendientes, type Porcion } from './reglasInv.ts';
import type { DatosPanel } from './vistas.ts';
import type { EnCurso, SinMarcha } from './enCurso.ts';

/** Corte que fijó Gerencia para el inventario físico general. Es una fecha de referencia: esta pantalla no abre el conteo. */
export const CORTE_PREVISTO = '2026-12-28T15:00:00-04:00';

export type Grupo = 'materia_prima' | 'aditivo' | 'subproducto' | 'granel' | 'envasado' | 'otro';
export const GRUPO: Record<Grupo, string> = { materia_prima: 'Materia prima', aditivo: 'Ingredientes', subproducto: 'Subproductos y descartes', granel: 'Terminado a granel', envasado: 'Terminado envasado', otro: 'Sin clasificar' };
const GRUPOS = Object.keys(GRUPO) as Grupo[];
export const grupoDe = (l: Pick<LoteStock, 'clase' | 'presentacion'>): Grupo => { const f = familia(l); return f === 'terminado' ? (l.presentacion === 'granel' ? 'granel' : 'envasado') : f === 'en_proceso' ? 'otro' : f; };

export interface FilaGrupo { grupo: Grupo; nombre: string; kg: number; pct: number | null; lotes: number; /** Peso contado que sigue vigente. null: no hay. */ fisico: number | null; /** Kilos en libros de lo que se contó: la diferencia es solo sobre esto. */ base: number; diferencia: { kg: number; pct: number | null } | null; calidad: number; metodo: string; fecha: string | null }
export interface LoteVista { id: string; codigo: string; producto: string; kg: number; estado: string; restringido: boolean; vence: string | null }
export interface PosicionVista {
  id: string; codigo: string; nombre: string; sector: Sector; grupos: Grupo[]; virtual: boolean; sinUbicar: boolean; kg: number; productos: string; evidencia: EstadoEvidencia; prueba: string; verificada: boolean; fisico: number | null; diferencia: { kg: number; pct: number | null } | null; restringido: number;
  capacidad: number | null; accion: string; lotes: LoteVista[]; enlace: string | null;
}
export interface SiloVista { codigo: string; kg: number | null; nominal: number | null; /** null: nadie la comprobó. */ util: number | null; libre: number | null; exceso: number; pct: number | null; fisico: number | null; prueba: string; compatible: string | null; restringido: number; accion: string }
export interface PedidoVista {
  id: string; venta: string; cliente: string | null; producto: string; presentacion: string | null; fecha: string; vencida: boolean; enlace: string | null; /** Qué falta definir en el pedido. */ porValidar: string[];
  demanda: number; reserva: number; /** Sacos asignados sin reserva formal. */ asignado: number; envasar: number; espera: number; producir: number; conLiberado: number;
}
export interface ProductoVenta { producto: string; sacos: number; restringido: number; carga: number; reserva: number; asignado: number; condicionado: number; libre: { min: number; max: number }; enRiesgo: number }
export interface Escenario { ventas: number; kg: number; primera: string | null; vencidas: number; proxima: string | null }
export interface HorizonteVenta { dias: number; ventas: number; demanda: number; conLiberado: Escenario; condicionado: Escenario }
export interface Ventas { productos: ProductoVenta[]; total: Omit<ProductoVenta, 'producto'>; granel: { liberado: number; pendiente: number; asignado: number }; pedidos: PedidoVista[]; demanda: number; cubierto: number; brecha: { conLiberado: number; condicionado: number }; incompatible: { conLiberado: number; condicionado: number }; horizontes: HorizonteVenta[]; conLiberado: Escenario; condicionado: Escenario }
export type Paso = 'listo' | 'pendiente' | 'sin-comprobar' | 'no-aplica';
export const PASO: Record<Paso, string> = { listo: 'Listo', pendiente: 'Pendiente', 'sin-comprobar': 'Pendiente de confirmar', 'no-aplica': 'No aplica' };
export interface Comprobacion { quien: string; que: string; hoy: string; estado: Paso; enlace?: string }
export interface Respaldado { que: string; conformes: number | null; de: number | null; nota: string }
export interface AdicionVista { lote: string; id: string; en: string; kg: number; anulada: { en: string; kg: number } | null; vigente: number; que: string }
export interface VistaInv {
  leido: string; corte: string; /** Segundos entre la primera y la última lectura. */ desfase: number; fuentes: Fuente[]; pendientes: string[];
  total: number; lotes: number; negativos: number | null; grupos: FilaGrupo[]; aparte: { que: string; hoy: string }[]; posiciones: PosicionVista[]; cobertura: Cobertura; vigencia: number;
  terminado: { total: number; granel: number; envasado: number; liberado: number; pendiente: number; unidades: { presentacion: string; unidades: number; kg: number }[] };
  calidad: { total: number; terminado: number; matriz: { grupo: Grupo; nombre: string; porEstado: Partial<Record<Porcion, number>>; restringido: number }[]; lotes: (LoteVista & { donde: string; grupo: string; motivos: string[]; analisis: string; amparo: string })[]; bloqueos: { que: string; hoy: string; tono: 'bien' | 'atencion' | 'alerta'; nota: string }[]; adiciones: AdicionVista[] | null };
  silos: { lista: SiloVista[]; contable: number; nominal: number; libre: number; exceso: number; limite: string[]; curso: EnCurso | null; sinBase: SinMarcha | null; nominalHora: number | null; factor: number | null; maquinas: { nombre: string; nominal: number }[]; provisional: boolean } | null;
  ventas: Ventas | null; pasos: Pendientes | null; previsto: string | null; abierto: string | null; checklist: Comprobacion[]; respaldo: Respaldado[];
}

const DIA = 86_400_000, dentro = (e: string | null) => e === 'En análisis' || e === 'En producción';
const RESTRINGE = (p: Porcion) => p !== 'liberado';

function calidadDe(l: LoteStock, d: DatosPanel): Parte[] {
  const c = d.almacen?.calidad, an = c?.analisis; return porciones({ estado: l.estado, kg: l.kg, vence: l.vence }, { hoy: d.hoy, conAnalisis: an ? !!an.get(l.id)?.n : null, retenido: suma((c?.retenciones ?? []).filter((r) => r.lote_id === l.id).map((r) => Number(r.pendiente_kg))) });
}
const restringidoDe = (ps: Parte[]) => suma(ps.filter((p) => RESTRINGE(p.estado)).map((p) => p.kg));

/** Qué hacer con una ubicación, según lo que se sabe de ella. */
function accionDe(u: Ubicacion): string {
  if (!u.kg) return u.evidencia.valida ? 'Nada: se comprobó vacía' : 'Comprobar que esté vacía';
  if (u.codigo === 'Sin ubicación') return 'Anotar en qué nave está cada lote y contarlo';
  if (u.virtual) return 'Contar los big bags donde estén y anotarlos una sola vez';
  if (u.evidencia.valida) return 'Nada: la medición sigue vigente';
  return u.sector === 'naves' ? 'Contar por lote, clase y estado' : u.sector === 'harina' ? 'Medir el nivel y el espacio de descarga' : 'Medir y comparar con las recepciones y las salidas';
}
function posicionesDe(us: Ubicacion[], d: DatosPanel): PosicionVista[] {
  return us.map((u) => {
    const c = u.evidencia.valida ? u.evidencia.control : null, libros = c?.libros ?? u.kg, sin = u.codigo === 'Sin ubicación';
    return { id: u.id, codigo: u.codigo, nombre: u.nombre, sector: u.sector, grupos: [...new Set(u.lotes.map(grupoDe))], virtual: u.virtual, sinUbicar: sin, kg: u.kg, productos: u.productos.join(', '), evidencia: u.evidencia.estado, prueba: textoEvidencia(u), verificada: u.evidencia.valida, fisico: c ? c.kg : null, diferencia: diferenciaDe(c ? c.kg : null, libros), restringido: suma(u.lotes.map((l) => restringidoDe(calidadDe(l, d)))),
      capacidad: u.capacidad, accion: accionDe(u), enlace: u.sector === 'naves' ? null : '/produccion/silos', lotes: u.lotes.map((l): LoteVista => { const ps = calidadDe(l, d); return { id: l.id, codigo: l.codigo, producto: l.producto, kg: l.kg, estado: ps.map((p) => PORCION[p.estado]).join(' y '), restringido: restringidoDe(ps) > 0, vence: l.vence }; }) };
  });
}
/** Lo contado por grupo sale solo de ubicaciones donde todo es del mismo grupo: repartir un conteo entre productos sería inventarlo. */
function gruposDe(ls: LoteStock[], us: Ubicacion[], d: DatosPanel, total: number): FilaGrupo[] {
  return GRUPOS.flatMap((g): FilaGrupo[] => {
    const suyos = ls.filter((l) => grupoDe(l) === g); if (!suyos.length) return [];
    const con = us.filter((u) => u.lotes.length && u.evidencia.valida && u.lotes.every((l) => grupoDe(l) === g)), kg = suma(suyos.map((l) => l.kg)), fisico = con.length ? suma(con.map((u) => u.evidencia.control!.kg)) : null, base = suma(con.map((u) => u.evidencia.control!.libros ?? u.kg)), donde = us.filter((u) => u.lotes.some((l) => grupoDe(l) === g));
    return [{ grupo: g, nombre: GRUPO[g], kg, pct: total > 0 ? (kg / total) * 100 : null, lotes: suyos.length, fisico, base, diferencia: diferenciaDe(fisico, base), calidad: suma(suyos.map((l) => restringidoDe(calidadDe(l, d)))), metodo: con.length ? `${EVIDENCIA.medido}, ${con.length} de ${donde.length} ubicaciones` : 'Sin medición vigente', fecha: con.map((u) => u.evidencia.control!.en).sort()[0] ?? null }];
  });
}

/** Qué le falta definir a un pedido para saber si un saco sirve. Un producto que se vende por clases no se da por compatible con cualquiera. */
export function porValidar(c: Pick<Compromiso, 'producto_id' | 'presentacion'>, bases: Map<string, string>): string[] {
  return [...(!c.producto_id ? ['el producto'] : [...bases].some(([id, base]) => base === c.producto_id && id !== c.producto_id) ? ['la clase'] : []), ...(!c.presentacion ? ['la presentación'] : [])];
}
const escenario = (ps: PedidoVista[], f: (p: PedidoVista) => number, hoy: string): Escenario => { const xs = ps.filter((p) => f(p) > 0.05), fs = xs.map((p) => p.fecha).sort(); return { ventas: xs.length, kg: suma(xs.map(f)), primera: fs[0] ?? null, vencidas: xs.filter((p) => p.vencida).length, proxima: fs.find((x) => x >= hoy) ?? null }; };
export function ventasDe(d: DatosPanel): Ventas | null {
  const inv = d.inventario, ex = inv?.existencias, co = inv?.compromisos; if (!inv || !ex || !co) return null;
  const n = (v: unknown) => Number(v) || 0, base = (id: string) => inv.bases.get(id) ?? id, sacos = ex.filter((e) => e.presentacion !== 'granel'), granel = ex.filter((e) => e.presentacion === 'granel');
  const pedidos = co.map((c): PedidoVista => {
    const porReservar = n(c.por_reservar_kg), falta = n(c.faltante_kg), reserva = n(c.reservado_kg), aGranel = c.presentacion === 'granel', asignado = aGranel ? 0 : n(c.disponible_kg), envasar = aGranel ? 0 : Math.max(0, porReservar - n(c.disponible_kg) - falta), espera = n(c.por_liberar_kg), producir = n(c.por_producir_kg);
    return { id: c.linea_id ?? c.id, venta: c.venta, cliente: c.cliente, producto: c.producto, presentacion: c.presentacion && nombrePresentacion(c.presentacion), fecha: c.fecha, vencida: c.fecha < d.hoy, enlace: c.tipo === 'pedido' ? `/pedidos/${c.id}` : null, porValidar: porValidar(c, inv.bases), demanda: porReservar + reserva, reserva, asignado, envasar, espera, producir, conLiberado: espera + producir };
  }).filter((p) => p.demanda > 0.05).sort((a, b) => a.fecha.localeCompare(b.fecha) || a.venta.localeCompare(b.venta));
  const deBase = new Map(co.map((c) => [c.linea_id ?? c.id, c.producto_id ? base(c.producto_id) : '']));
  const armar = (es: typeof sacos, ps: PedidoVista[]): Omit<ProductoVenta, 'producto'> => {
    const s = (k: 'fisico_kg' | 'retenido_kg' | 'reservado_kg' | 'disponible_kg' | 'en_carga_kg' | 'sin_respaldo_kg') => suma(es.map((e) => n(e[k]))), firme = suma(ps.filter((p) => !p.porValidar.length).map((p) => p.asignado)), cond = suma(ps.filter((p) => p.porValidar.length).map((p) => p.asignado)), reserva = s('reservado_kg');
    // Lo que ya está en un camión se descontó del lote: no se vuelve a restar, solo se dice.
    return { sacos: s('fisico_kg') - s('en_carga_kg'), restringido: s('retenido_kg'), carga: s('en_carga_kg'), reserva, asignado: firme, condicionado: cond, libre: rangoLibre({ sacos: s('disponible_kg') + reserva, reservado: reserva, asignado: firme, condicionado: cond }), enRiesgo: s('sin_respaldo_kg') };
  };
  const productos = [...new Set(sacos.map((e) => base(e.producto_id)))].map((b): ProductoVenta => ({ producto: inv.nombres.get(b) ?? sacos.find((e) => base(e.producto_id) === b)!.producto, ...armar(sacos.filter((e) => base(e.producto_id) === b), pedidos.filter((p) => deBase.get(p.id) === b)) })).sort((a, b) => b.sacos - a.sacos), t = armar(sacos, pedidos);
  // El total es la suma de los productos: lo que sobra de uno no cubre lo que falta de otro.
  const total = { ...t, libre: { min: suma(productos.map((p) => p.libre.min)), max: suma(productos.map((p) => p.libre.max)) } };
  const demanda = suma(pedidos.map((p) => p.demanda)), cubierto = suma(pedidos.map((p) => p.reserva + p.asignado)), x = { demanda, sacos: cubierto, granel: suma(pedidos.map((p) => p.envasar)) + suma(co.filter((c) => c.presentacion === 'granel').map((c) => n(c.disponible_kg))), pendiente: suma(pedidos.map((p) => p.espera)) };
  return { productos, total, granel: { liberado: suma(granel.map((e) => n(e.disponible_kg) + n(e.reservado_kg))), pendiente: suma(granel.filter((e) => dentro(e.impedimento)).map((e) => n(e.retenido_kg))), asignado: x.granel }, pedidos, demanda, cubierto, brecha: brechas(x), incompatible: brechas({ ...x, incompatible: total.condicionado }), conLiberado: escenario(pedidos, (p) => p.conLiberado, d.hoy), condicionado: escenario(pedidos, (p) => p.producir, d.hoy),
    horizontes: [7, 15, 30].map((dias) => { const ps = pedidos.filter((p) => p.fecha <= hasta(d.hoy, dias)); return { dias, ventas: ps.length, demanda: suma(ps.map((p) => p.demanda)), conLiberado: escenario(ps, (p) => p.conLiberado, d.hoy), condicionado: escenario(ps, (p) => p.producir, d.hoy) }; }) };
}

function silosDe(d: DatosPanel, us: Ubicacion[], ps: PosicionVista[], m: { curso: EnCurso | null; sinBase: SinMarcha | null }): VistaInv['silos'] {
  const l = d.produccion?.lineas.find((x) => x.estimado), r = ritmoHarina(l), saldos = new Map((d.inventario?.silos?.silos ?? []).map((s) => [s.id, s])), harina = us.filter((u) => u.sector === 'harina');
  if (!harina.length) return null;
  const cuenta = new Map<string, number>(); for (const u of harina) for (const q of u.productos) cuenta.set(q, (cuenta.get(q) ?? 0) + 1);
  const principal = [...cuenta].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))[0]?.[0] ?? null;
  const lista = harina.map((u): SiloVista => {
    const s = saldos.get(u.id), p = ps.find((x) => x.id === u.id)!, comprobada = s?.capacidad_tipo === 'comprobada' ? num(s.capacidad_kg) : null, nominal = num(s?.capacidad_nominal_kg) ?? u.capacidad, e = espacio(u.kg, comprobada ?? nominal), otro = u.productos.find((q) => principal && q !== principal), detenido = suma(u.lotes.flatMap((x) => calidadDe(x, d)).filter((q) => ['retenido', 'rechazado', 'vencido', 'reproceso'].includes(q.estado)).map((q) => q.kg));
    return { codigo: u.codigo, kg: u.kg, nominal, util: comprobada, libre: e?.libre ?? null, exceso: e?.exceso ?? 0, pct: e?.pct ?? null, fisico: p.fisico, prueba: p.prueba, compatible: !e ? 'Sin capacidad cargada' : otro ? `Guarda ${otro.toLowerCase()}` : detenido > 0 ? 'Tiene harina detenida por Calidad' : null, restringido: p.restringido, accion: e && e.libre <= 0 ? 'No descargar aquí hasta medir el nivel' : p.accion };
  }).sort((a, b) => a.codigo.localeCompare(b.codigo, 'es', { numeric: true })), cuentan = lista.filter((x) => !x.compatible);
  return { lista, contable: suma(lista.map((x) => x.kg)), nominal: suma(lista.map((x) => x.util ?? x.nominal)), libre: suma(cuentan.map((x) => x.libre)), exceso: suma(lista.map((x) => x.exceso)), limite: lista.filter((x) => x.pct !== null && x.pct >= 99.95).map((x) => x.codigo), ...m, nominalHora: r.nominal, factor: r.ritmo && r.nominal ? r.ritmo / r.nominal : null, maquinas: (d.planta?.maquinas ?? []).filter((x) => x.linea_id === l?.linea_id).map(({ nombre, nominal }) => ({ nombre, nominal })), provisional: lista.some((x) => x.util === null) };
}

function calidad(d: DatosPanel, ls: LoteStock[], us: Ubicacion[]): VistaInv['calidad'] {
  const c = d.almacen?.calidad, donde = new Map(us.flatMap((u) => u.lotes.map((l) => [l.id, u.codigo] as const))), partes = ls.map((l) => ({ l, ps: calidadDe(l, d) })), nombre = new Map(ls.map((l) => [l.id, l]));
  const matriz = GRUPOS.filter((g) => ls.some((l) => grupoDe(l) === g)).map((g) => { const xs = partes.filter((x) => grupoDe(x.l) === g).flatMap((x) => x.ps), porEstado = Object.fromEntries(PRECEDENCIA.map((p) => [p, suma(xs.filter((q) => q.estado === p).map((q) => q.kg))]).filter(([, v]) => Number(v) > 0)) as Partial<Record<Porcion, number>>; return { grupo: g, nombre: GRUPO[g], porEstado, restringido: suma(xs.filter((q) => RESTRINGE(q.estado)).map((q) => q.kg)) }; });
  const lotes = partes.flatMap(({ l, ps }) => ps.filter((p) => RESTRINGE(p.estado)).map((p) => { const a = c?.analisis.get(l.id); return { id: l.id, codigo: l.codigo, producto: l.producto, kg: p.kg, estado: PORCION[p.estado], restringido: true, vence: l.vence, donde: donde.get(l.id) ?? 'Sin ubicación', grupo: GRUPO[grupoDe(l)], motivos: p.motivos.map((m) => PORCION[m]), analisis: !c ? 'No se pudo leer' : a?.ultimo ? `${a.n}, el último del ${fechaBo(a.ultimo)}` : 'Ninguno', amparo: p.kg < l.kg - 0.05 ? 'Una parte del lote' : 'Todo el lote' }; })).sort((a, b) => b.kg - a.kg);
  const b = c?.bloquea, q = c?.cuarentena, sin = { hoy: 'Control sin verificar', tono: 'atencion' as const };
  return {
    total: suma(matriz.map((m) => m.restringido)), terminado: suma(matriz.filter((m) => m.grupo === 'granel' || m.grupo === 'envasado').map((m) => m.restringido)), matriz, lotes,
    bloqueos: [
      { que: 'Cargar o usar un lote rechazado o en reproceso', hoy: 'El sistema bloquea', tono: 'bien', nota: 'El ERP no lo permite' },
      { que: 'Cargar a un camión un lote retenido, en análisis o vencido', ...(b == null ? sin : b ? { hoy: 'El sistema bloquea', tono: 'bien' as const } : { hoy: 'Solo avisa', tono: 'alerta' as const }), nota: b === false ? 'El camión se puede cargar igual: hay que separar el producto en planta' : b ? 'Hace falta que Calidad lo libere' : 'No se pudo leer la configuración' },
      { que: 'Usar materia prima o un ingrediente sin análisis', ...(q == null ? sin : q ? { hoy: 'El sistema bloquea', tono: 'bien' as const } : { hoy: 'Permitido por configuración', tono: 'atencion' as const }), nota: q === false ? 'Entra liberada al recibirla. Que el ERP lo permita no es un visto bueno de Calidad' : q ? 'Espera al laboratorio' : 'No se pudo leer la configuración' },
      { que: 'Envasar harina de un silo sin dictamen', hoy: 'Permitido por configuración', tono: 'atencion', nota: 'Los sacos nacen en análisis y Calidad los dictamina aparte' },
    ],
    adiciones: c ? c.tardias.map((t) => { const l = nombre.get(t.lote_id), v = vigente(t); return { lote: l?.codigo ?? 'Lote sin saldo', id: t.lote_id, en: t.en, kg: t.kg, anulada: t.anulada, vigente: v, que: v <= 0 ? 'Se anuló con su mismo registro: no es producto que haya entrado' : 'Calidad revisa si el análisis la cubre' }; }) : null,
  };
}

function checklistDe(d: DatosPanel, v: Pick<VistaInv, 'posiciones' | 'pasos' | 'calidad' | 'abierto'>): Comprobacion[] {
  const n = (x: number, uno: string, varios: string) => `${x} ${x === 1 ? uno : varios}`, c = d.almacen?.conteo, controles = d.inventario?.confiabilidad?.controles, casos = (clave: string) => controles?.find((x) => x.clave === clave)?.casos ?? null, p = v.pasos;
  const de = (quien: string, que: string, x: number | null, bien: string, mal: (x: number) => string, enlace?: string): Comprobacion => ({ quien, que, hoy: x === null ? 'No se pudo leer' : x ? mal(x) : bien, estado: x === null ? 'sin-comprobar' : x ? 'pendiente' : 'listo', enlace }), aMano = (quien: string, que: string, hoy: string): Comprobacion => ({ quien, que, hoy, estado: 'sin-comprobar' });
  const sinUbicar = d.almacen?.lotes ? v.posiciones.filter((x) => x.sinUbicar).reduce((s, x) => s + x.lotes.length, 0) : null, vacias = d.almacen?.lotes ? v.posiciones.filter((x) => x.kg <= 0 && !x.verificada).length : null, carga = (s: string) => (c?.cargas ? c.cargas.filter((x) => x.situacion === s).length : null);
  return [
    aMano('Coordinación', 'Zonas, segundo equipo y una sola hora de corte', 'El ERP no lo registra: confírmelo en persona'),
    aMano('Coordinación', 'Hojas sin saldos, numeradas', 'Quien cuenta no ve saldos ni el primer resultado'),
    de('Producción', 'Turnos abiertos', p && p.abiertos, 'Ninguno', (x) => `${n(x, 'abierto', 'abiertos')}: documentar por dónde va y el producto en proceso`, '/produccion/turnos'),
    de('Producción', 'Cierres vencidos', p && p.vencidos, 'Ninguno', (x) => n(x, 'vencido', 'vencidos'), '/produccion/turnos'),
    de('Producción', 'HIS-EXT por declarar', casos('consumo_sin_declarar'), 'Ninguno', (x) => `${n(x, 'turno', 'turnos')} sin declarar: es un registro que falta, no un saldo`, '/produccion/confiabilidad'),
    aMano('Producción', 'Producto en limpieza, molienda y tolvas', 'Solo se sabe si el turno lo anota'),
    de('Almacenes', 'Lotes con su ubicación', sinUbicar, 'Todos', (x) => n(x, 'lote sin ubicación', 'lotes sin ubicación'), '/lotes'),
    de('Almacenes', 'Ubicaciones con saldo cero', vacias, 'Todas comprobadas', (x) => `${n(x, 'ubicación', 'ubicaciones')} por comprobar: ¿están vacías?`, '/produccion/silos'),
    de('Despacho y Portería', 'Camiones cargados que siguen en planta', carga('cargado'), 'Ninguno', (x) => `${n(x, 'viaje', 'viajes')}: ya se descontó de los lotes, sepárelo y no lo cuente`, '/almacen'),
    de('Calidad', 'Producto pendiente o restringido, separado', v.calidad.lotes.length, 'Ninguno', (x) => `${n(x, 'lote', 'lotes')} por separar y contar aparte`, '/lotes'),
    aMano('Administración', 'Teléfonos y equipos sin registros por enviar', 'El ERP no sabe qué equipo tiene datos sin enviar: revise cada uno'),
    de('Administración', 'Posibles registros repetidos', casos('registro_duplicado'), 'Ninguno', (x) => `${n(x, 'caso', 'casos')} por revisar`, '/produccion/confiabilidad'),
    de('Administración', 'Ajustes de lote con respaldo', c?.ajustes ?? null, 'Ninguno pendiente', (x) => n(x, 'pendiente', 'pendientes'), '/lotes'),
    de('Gerencia', 'Documentos de producción por aprobar', p && p.acciones, 'Ninguno', (x) => `${n(x, 'documento', 'documentos')} por aprobar`, '/produccion/turnos'),
    aMano('Gerencia', 'Quién puede ver saldos durante el conteo', 'La protección fuera de este panel es parcial: decida cómo se opera'),
  ];
}

function respaldoDe(d: DatosPanel, ls: LoteStock[]): Respaldado[] {
  const c = d.almacen?.calidad, pt = ls.filter((l) => l.clase === 'terminado'), lib = pt.filter((l) => l.estado === 'liberado'), con = (l: LoteStock) => c?.analisis.get(l.id), sinDato = { conformes: null, de: null };
  return [
    { que: 'Con turno o lote de origen', conformes: pt.filter((l) => l.turno || l.deLote).length, de: pt.length, nota: 'Lotes terminados con saldo. Acredita ese vínculo, no la cadena completa' },
    { que: 'Cadena completa comprobada', ...sinDato, nota: 'Se revisa lote por lote en Trazabilidad: el ERP no la certifica' },
    c ? { que: 'Con algún análisis', conformes: lib.filter((l) => con(l)?.n).length, de: lib.length, nota: 'Lotes terminados liberados con saldo. Es historia: no dice que cubra lo de hoy' } : { que: 'Con algún análisis', ...sinDato, nota: 'No se pudieron leer los análisis' },
    c?.entradas ? { que: 'Con análisis posterior a la última entrada', conformes: lib.filter((l) => { const a = con(l)?.ultimo, e = c.entradas!.get(l.id) ?? l.creado; return !!a && Date.parse(a) >= Date.parse(e); }).length, de: lib.length, nota: 'Nadie agregó producto después de analizarlo, según los libros' } : { que: 'Con análisis posterior a la última entrada', ...sinDato, nota: 'No se pudieron leer las entradas' },
    { que: 'Con dictamen aplicable', ...sinDato, nota: 'El ERP no guarda qué cantidad ni qué versión del lote cubre un dictamen: lo confirma Calidad' },
  ];
}

/** null: no se puede mostrar o no se pudieron leer los lotes. */
export function vistaInv(d: DatosPanel, cierres: CierrePendiente[] | null, m: { curso: EnCurso | null; sinBase: SinMarcha | null }): VistaInv | null {
  const inv = d.inventario, a = d.almacen; if (!inv || saldosOcultos(inv) || !a?.lotes) return null;
  const ls = a.lotes.filter((l) => l.kg > 0), us = ubicaciones({ ...a, lotes: ls }, inv), posiciones = posicionesDe(us, d), total = suma(ls.map((l) => l.kg)), pt = ls.filter((l) => l.clase === 'terminado'), granel = suma(pt.filter((l) => l.presentacion === 'granel').map((l) => l.kg)), c = calidad(d, ls, us), corte = inv.silos?.calculado_en ?? inv.leido, abierto = a.conteo?.general?.find((x) => x.estado === 'abierto')?.corte ?? null;
  const unidades = new Map<string, { unidades: number; kg: number }>(); for (const l of pt) if (l.presentacion !== 'granel') { const x = unidades.get(l.presentacion) ?? { unidades: 0, kg: 0 }; unidades.set(l.presentacion, { unidades: x.unidades + (l.unidades ?? 0), kg: x.kg + l.kg }); }
  const cargas = a.conteo?.cargas, viajes = (s: string) => { const xs = cargas?.filter((x) => x.situacion === s); return !xs ? 'Sin dato' : xs.length ? `${xs.length} ${xs.length === 1 ? 'viaje' : 'viajes'}, ya descontado de los lotes` : 'Ninguno'; };
  const pendientes = [...d.fuentes.filter((f) => f.estado === 'error').map((f) => f.nombre), ...(!inv.confiabilidad ? ['Controles físicos'] : []), ...(a.movimientos === null ? ['Movimientos de silos'] : []), ...(a.medidas === null ? ['Conteo general'] : []), ...(!inv.existencias ? ['Existencias comerciales'] : []), ...(!inv.compromisos ? ['Pedidos'] : []), ...(a.calidad === null ? ['Calidad'] : []), ...(!cierres ? ['Turnos y cierres'] : [])];
  const v: VistaInv = {
    leido: d.leido, corte, desfase: desfase([d.leido, inv.silos?.calculado_en, inv.confiabilidad?.corte]), fuentes: d.fuentes, pendientes: [...new Set(pendientes)], total, lotes: ls.length, negativos: inv.confiabilidad?.controles.find((x) => x.clave === 'existencia_negativa')?.casos ?? null, grupos: gruposDe(ls, us, d, total), posiciones, cobertura: cobertura(us.map((u) => ({ kg: u.kg, cubierto: u.cubierto, verificada: u.evidencia.valida }))), vigencia: VIGENCIA_DIAS,
    aparte: [{ que: 'Cargado en camiones que siguen en planta', hoy: viajes('cargado') }, { que: 'En camino', hoy: viajes('transito') }, { que: 'Producto en limpieza, tolvas, molienda y enfriamiento', hoy: 'Sin registro de saldo' }, { que: 'Envases vacíos', hoy: 'Sin registro de saldo' }, { que: 'Repuestos e insumos', hoy: 'Sin registro de saldo' }],
    terminado: { total: suma(pt.map((l) => l.kg)), granel, envasado: suma(pt.map((l) => l.kg)) - granel, liberado: suma(pt.flatMap((l) => calidadDe(l, d)).filter((p) => p.estado === 'liberado').map((p) => p.kg)), pendiente: c.terminado, unidades: [...unidades].map(([p, x]) => ({ presentacion: nombrePresentacion(p), ...x })) },
    calidad: c, silos: silosDe(d, us, posiciones, m), ventas: ventasDe(d), pasos: cierres && pendientesDe(cierres), previsto: Date.parse(d.leido) < Date.parse(CORTE_PREVISTO) + DIA ? CORTE_PREVISTO : null, abierto, checklist: [], respaldo: respaldoDe(d, ls),
  };
  return { ...v, checklist: checklistDe(d, v) };
}
export const textoCorte = (iso: string) => `${fechaHoraBo(iso)}, hora de Bolivia`;
