/**
 * Kardex de Almacenes V2.2, puro y sin base de datos. Pantalla, Excel y PDF usan este mismo cálculo.
 * Las líneas de un mismo documento van juntas: cada lado se ve en el detalle y el saldo solo cambia por el neto.
 * Filtrar por lote, lugar o presentación cambia el alcance y también su saldo inicial; resaltar no quita ningún movimiento.
 */
import { kg } from './almacenes.ts';
import { METODO_CORTO, llano } from './almacenesV22.ts';
import { fechaBo, fechaHoraBo } from './fechas.ts';
import type { EstadoJornada } from './inventarioV22.ts';

export interface PuntoKardex { lote_id: string; codigo: string; presentacion: string; sector_id: string | null; silo_id: string | null; kg: number; unidades: number | null }
export interface LineaKardexV22 extends PuntoKardex {
  id: string; en: string; registrado: string; tipo: string; motivo_tipo: string | null; motivo: string | null; operacion_id: string | null; operacion: string | null; metodo: string | null; op_documento: string | null;
  por: string | null; aprobo: string | null; asignacion_id: string | null; nota_id: string | null; evento_id: string | null; turno_id: string | null; estimada: boolean | null; envasado_id: string | null; camion: string | null; nota: string | null; silo_env: string | null;
}
export interface DatosKardex {
  producto_id: string; producto: string; desde: string; hasta: string; ocultos: number; entrega_kg: number; apertura: PuntoKardex[]; lineas: LineaKardexV22[]; sectores: Record<string, string>; silos: Record<string, string>;
  diferencias: { lote_id: string; codigo: string; presentacion: string; kg: number }[]; libros_kg: number; movimientos_kg: number; acta: { id: string; codigo: string; estado: EstadoJornada; corte: string } | null;
}
export const MODOS_KARDEX = ['Consolidado', 'A granel', 'Envasado'] as const;
export interface FiltrosV22 { modo: 0 | 1 | 2; lote: string; lugar: string; operacion: string; documento: string; op: string }
export const SIN_FILTROS: FiltrosV22 = { modo: 0, lote: '', lugar: '', operacion: '', documento: '', op: '' };
const r1 = (n: number) => Math.round(n * 10) / 10;
export const formaK = (p: { presentacion: string }): 1 | 2 => (p.presentacion === 'granel' ? 1 : 2);
export const lugarK = (p: PuntoKardex) => (p.silo_id ? `silo:${p.silo_id}` : p.sector_id ? `sector:${p.sector_id}` : 'sin');
export const nombreLugarK = (d: DatosKardex, clave: string) => clave === 'sin' ? 'Ubicación por confirmar' : clave.startsWith('silo:') ? `Silo ${d.silos[clave.slice(5)] ?? ''}`.trim() : d.sectores[clave.slice(7)] ?? 'Sector';

const TIPO: Record<string, string> = { produccion: 'Producción', inventario_inicial: 'Inventario inicial', ajuste: 'Ajuste', carga: 'Carga', devolucion: 'Descarga', recepcion: 'Recepción en planta', anulacion: 'Recepción anulada', consumo: 'Consumo en planta',
  anulacion_consumo: 'Consumo anulado', anulacion_envasado: 'Envasado anulado', rechazo: 'Rechazado', separacion: 'Separado por Calidad', correccion: 'Corrección', traslado: 'Transferencia' };
const OPER: Record<string, string> = { transferencia: 'Transferencia', embodegamiento: 'Recepción de producción', ingreso: 'Devolución', reenvasado: 'Reenvasado', salida: 'Salida especial', origen: 'Confirmar ubicación' };
const PREFIJO: Record<string, string> = { transferencia: 'TR', embodegamiento: 'RP', ingreso: 'DV', reenvasado: 'RE', salida: 'SE', origen: 'OR' };
export const refOperacion = (tipo: string, id: string) => `${PREFIJO[tipo] ?? 'OP'}-${corto(id)}`;
const corto = (id: string) => id.slice(0, 6).toUpperCase();
/** A qué documento pertenece una línea. La identidad manda: dos líneas van juntas solo si comparten el documento real. */
export function documentoK(l: LineaKardexV22): { clave: string; tipo: string; ref: string } {
  if (l.envasado_id) return { clave: `env:${l.envasado_id}:${l.tipo.startsWith('anulacion')}`, tipo: l.tipo.startsWith('anulacion') ? 'Envasado anulado' : 'Envasado', ref: `ENV-${corto(l.envasado_id)}` };
  if (l.asignacion_id) return { clave: `cam:${l.asignacion_id}:${l.tipo}`, tipo: TIPO[l.tipo] ?? l.tipo, ref: l.camion ?? `CAM-${corto(l.asignacion_id)}` };
  if (l.nota_id) return { clave: `nota:${l.nota_id}:${l.tipo}`, tipo: TIPO[l.tipo] ?? l.tipo, ref: l.nota ?? `VL-${corto(l.nota_id)}` };
  if (l.operacion_id && l.operacion) return { clave: `op:${l.operacion_id}`, tipo: OPER[l.operacion] ?? 'Operación', ref: refOperacion(l.operacion, l.operacion_id) };
  const acta = /^(JIF-\d+)/.exec(l.motivo ?? '')?.[1];
  if (acta) return { clave: `mov:${l.id}`, tipo: /traslado/i.test(l.motivo ?? '') ? 'Transferencia' : 'Ajuste físico', ref: acta };
  if (l.evento_id) return { clave: `ev:${l.evento_id}:${l.tipo}`, tipo: TIPO[l.tipo] ?? l.tipo, ref: `PR-${corto(l.evento_id)}` };
  return { clave: `mov:${l.id}`, tipo: TIPO[l.tipo] ?? l.tipo, ref: `MOV-${corto(l.id)}` };
}
export const metodoK = (l: LineaKardexV22) => l.metodo ? METODO_CORTO[l.metodo] ?? l.metodo : l.estimada ? 'Producción estimada' : 'Sin método registrado';
/** Pantalla que guarda el documento original. */
export function origenK(l: LineaKardexV22, acta: string): { texto: string; href: string } {
  if (l.asignacion_id || l.nota_id) return { texto: 'Preparación y carga', href: `/almacen?ver=historial&doc=${encodeURIComponent(l.camion ?? l.nota ?? '')}` };
  if (acta.startsWith('JIF-')) return { texto: 'Inventario físico', href: '/almacen/inventario?ver=historial' };
  if (l.operacion_id) return { texto: 'Operaciones internas', href: `/almacen/movimientos?op=historial&doc=${encodeURIComponent(documentoK(l).ref)}` };
  if (l.evento_id) return { texto: 'Parte diario de Producción', href: `/produccion/parte?fecha=${fechaBo(l.en).split('/').reverse().join('-')}` };
  if (l.envasado_id) return { texto: 'Envasado de Producción', href: `/produccion/envasado${l.silo_id ? `?silo=${l.silo_id}` : ''}` };
  return { texto: 'Ficha del lote', href: `/lotes/${l.lote_id}` };
}

export interface EntradaK { clave: string; tipo: string; ref: string; etiqueta: string; en: string; lineas: LineaKardexV22[]; lotes: string; q: number; saldo: number; resaltada: boolean; detalle: string }
export interface KardexArmado {
  inicial: number; entradas: EntradaK[]; ingresos: number; egresos: number; final: number; diferencia: number; coincidencias: number; negativa: EntradaK | null; hay: boolean; sinDato: number;
  modos: number[]; lotes: string[]; lugares: string[]; tipos: string[];
}
const signo = (n: number) => `${n > 0 ? '+' : n < 0 ? '−' : ''}${kg(Math.abs(n))}`;
export { signo as signoK };
const unicos = (a: string[]) => [...new Set(a)];

export function armarKardex(d: DatosKardex, f: FiltrosV22): KardexArmado {
  const enModo = (p: PuntoKardex) => !f.modo || formaK(p) === f.modo, dentro = (p: PuntoKardex) => enModo(p) && (!f.lote || p.codigo === f.lote) && (!f.lugar || lugarK(p) === f.lugar);
  const todo: PuntoKardex[] = [...d.apertura, ...d.lineas], grupos = new Map<string, LineaKardexV22[]>(), n = (x: number | string) => Number(x);
  for (const l of d.lineas) { const k = documentoK(l).clave, g = grupos.get(k); if (g) g.push(l); else grupos.set(k, [l]); }
  const inicial = r1(d.apertura.filter(dentro).reduce((t, p) => t + n(p.kg), 0)), marca = llano(f.documento.trim()), resalta = !!(marca || f.operacion || f.op), entradas: EntradaK[] = [];
  let saldo = inicial, ingresos = 0, egresos = 0, coincidencias = 0;
  for (const [clave, g] of grupos) {
    // Dentro de un documento, primero de dónde salió y luego a dónde llegó.
    const lineas = [...g].sort((x, y) => Math.sign(n(x.kg)) - Math.sign(n(y.kg))), a = lineas.filter(dentro);
    if (!a.length) continue;
    const q = r1(a.reduce((t, l) => t + n(l.kg), 0)), e = a[0]!, doc = documentoK(e);
    const resaltada = resalta && (!f.operacion || f.operacion === doc.tipo) && (!f.op || lineas.some((l) => l.operacion_id === f.op)) && llano(`${doc.ref} ${e.op_documento ?? ''}`).includes(marca);
    if (resaltada) coincidencias++;
    saldo = r1(saldo + q); ingresos = r1(ingresos + Math.max(q, 0)); egresos = r1(egresos + Math.max(-q, 0));
    entradas.push({ clave, tipo: doc.tipo, ref: doc.ref, en: e.en, lineas, q, saldo, resaltada, lotes: unicos(a.map((l) => l.codigo)).join(' → '),
      etiqueta: doc.tipo + (q === 0 ? ` · ${kg(a.reduce((t, l) => t + Math.max(0, n(l.kg)), 0))} sin cambio neto` : ''),
      detalle: lineas.map((l) => `${l.codigo} · ${nombreLugarK(d, lugarK(l))} · ${signo(n(l.kg))}`).join(' / ') });
  }
  const difs = d.diferencias.filter((x) => (!f.modo || formaK(x) === f.modo) && (!f.lote || x.codigo === f.lote) && (!f.lugar || todo.some((p) => p.lote_id === x.lote_id && lugarK(p) === f.lugar)));
  const enAlcance = todo.filter(enModo);
  return { inicial, entradas, ingresos, egresos, final: saldo, diferencia: r1(-difs.reduce((t, x) => t + n(x.kg), 0)), coincidencias, negativa: entradas.find((e) => e.saldo < -0.05) ?? null, hay: todo.some(dentro),
    sinDato: d.lineas.filter((l) => dentro(l) && (!l.por || l.estimada || /estim|visual/i.test(l.metodo ?? ''))).length,
    modos: unicos(todo.map((p) => String(formaK(p)))).map(Number), lotes: unicos(enAlcance.map((p) => p.codigo)).sort((a, b) => a.localeCompare(b, 'es', { numeric: true })), lugares: unicos(enAlcance.map(lugarK)),
    tipos: unicos(d.lineas.map((l) => documentoK(l).tipo)).sort((a, b) => a.localeCompare(b, 'es')) };
}
export const alcanceK = (d: DatosKardex, f: FiltrosV22) => `${MODOS_KARDEX[f.modo]} · ${f.lote || 'Todos los lotes'} · ${f.lugar ? nombreLugarK(d, f.lugar) : 'Todo el almacén'}`;

// ─── Período y dirección ──────────────────────────────────────────────────────────────────────────────────────────
export const PERIODOS = ['Últimos 2 días', 'Hoy', 'Ayer', 'Esta semana', 'Este mes'] as const;
const mas = (d: string, n: number) => { const x = new Date(`${d}T12:00:00Z`); x.setUTCDate(x.getUTCDate() + n); return x.toISOString().slice(0, 10); };
export function rangoK(p: string, hoy: string): [string, string] | null {
  switch (p) {
    case 'Hoy': return [hoy, hoy];
    case 'Ayer': return [mas(hoy, -1), mas(hoy, -1)];
    case 'Esta semana': return [mas(hoy, -((new Date(`${hoy}T12:00:00Z`).getUTCDay() + 6) % 7)), hoy];
    case 'Este mes': return [`${hoy.slice(0, 8)}01`, hoy];
    case 'Últimos 2 días': return [mas(hoy, -1), hoy];
    default: return null;
  }
}
export const periodoDe = (desde: string, hasta: string, hoy: string) => PERIODOS.find((p) => { const r = rangoK(p, hoy)!; return r[0] === desde && r[1] === hasta; }) ?? 'Personalizado';
const FECHA = /^\d{4}-\d{2}-\d{2}$/;
export interface PeticionK { producto: string; desde: string; hasta: string; f: FiltrosV22; de: string }
/** Lee la dirección. Un dato que no se entiende se ignora: nunca se consulta algo distinto sin mostrarlo. */
export function leerPeticionK(p: Record<string, string | undefined>, hoy: string): PeticionK {
  const [d0, h0] = rangoK('Últimos 2 días', hoy)!, bien = (x?: string) => (x && FECHA.test(x) && !Number.isNaN(Date.parse(x)) ? x : null);
  let hasta = bien(p.hasta) ?? h0, desde = bien(p.desde) ?? (hasta < d0 ? hasta : d0);
  if (hasta > hoy) hasta = hoy;
  if (desde > hasta) desde = hasta;
  const m = Number(p.modo), lugar = p.lugar ?? '';
  return { producto: /^[0-9a-f-]{36}$/i.test(p.producto ?? '') ? p.producto! : '', desde, hasta, de: p.de ?? '',
    f: { modo: m === 1 || m === 2 ? m : 0, lote: (p.lote ?? '').slice(0, 60), lugar: /^(silo|sector):[0-9a-f-]{36}$/i.test(lugar) ? lugar : lugar ? 'sin' : '', operacion: (p.tipo ?? '').slice(0, 40), documento: (p.documento ?? '').slice(0, 60), op: /^[0-9a-f-]{36}$/i.test(p.operacion ?? '') ? p.operacion! : '' } };
}
export function consultaK(q: PeticionK): string {
  const u = new URLSearchParams({ producto: q.producto, desde: q.desde, hasta: q.hasta }), pon = (k: string, v: string) => { if (v) u.set(k, v); };
  pon('modo', q.f.modo ? String(q.f.modo) : ''); pon('lote', q.f.lote); pon('lugar', q.f.lugar); pon('tipo', q.f.operacion); pon('documento', q.f.documento); pon('operacion', q.f.op); pon('de', q.de);
  return u.toString();
}

// ─── Excel y PDF ──────────────────────────────────────────────────────────────────────────────────────────────────
export const COLUMNAS_K = ['Hora Bolivia', 'Movimiento', 'Documento', 'Lotes', 'Ingresos (kg)', 'Egresos (kg)', 'Saldo (kg)', 'Método', 'Responsable', 'Detalle'];
export function filasK(k: KardexArmado): (string | number)[][] {
  return [['', 'Saldo inicial', '', '', '', '', k.inicial, '', '', ''],
    ...k.entradas.map((e) => [fechaHoraBo(e.en), e.etiqueta, e.ref, e.lotes, Math.max(0, e.q), Math.max(0, -e.q), e.saldo, unicos(e.lineas.map(metodoK)).join(' / '), unicos(e.lineas.map((l) => l.por ?? 'Sin dato')).join(' / '), [e.detalle, ...unicos(e.lineas.map((l) => l.motivo ?? ''))].filter(Boolean).join(' · ')]),
    ['', 'Totales y saldo final', '', '', k.ingresos, k.egresos, k.final, '', '', '']];
}
export function notasK(d: DatosKardex, q: PeticionK, k: KardexArmado): string[] {
  return [`${d.producto} · ${alcanceK(d, q.f)} · ${fechaBo(`${q.desde}T12:00:00Z`)} al ${fechaBo(`${q.hasta}T12:00:00Z`)} · hora de Bolivia`,
    `Existencias al corte ${kg(k.final - k.diferencia)} · Diferencia con el Kardex ${kg(k.diferencia)} · Excluye entregas pendientes y camiones en patio`,
    ...(q.f.operacion || q.f.documento || q.f.op ? ['El resaltado de la pantalla no quita movimientos: aquí están todos los del período.'] : []), ...(d.ocultos ? [`${d.ocultos} ${d.ocultos === 1 ? 'lote' : 'lotes'} en conteo no se ${d.ocultos === 1 ? 'incluye' : 'incluyen'}.`] : [])];
}
