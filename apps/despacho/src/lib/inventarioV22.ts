/** Inventario físico V2.2 · Lo que entrega la base y cómo se ordena en pantalla y en el acta. La diferencia la calcula la base: aquí no se recalcula. */
import { kg } from './almacenes.ts';
import { METODO_CORTO, leerKilos, nombreEnvase } from './almacenesV22.ts';
import { fechaHoraBo } from './fechas.ts';

export interface LugarContable { lote_id: string | null; sector_id: string | null; silo_id: string | null; producto_id: string | null; producto: string; presentacion: string; codigo: string; lugar: string }
export interface JornadaResumen { id: string; codigo: string; tipo: string; estado: EstadoJornada; corte: string; filas: number }
export type EstadoJornada = 'en_conteo' | 'en_conciliacion' | 'cerrada' | 'archivada' | 'anulada';
export interface PanelInventario { ve_libros: boolean; aprueba: boolean; yo: string; nombre: string | null; actual: string | null; corte_abierto: boolean; en_curso: { grupo: string; texto: string }[]; lugares: LugarContable[]; jornadas: JornadaResumen[] }
export interface LecturaConteo { por: string; en: string; metodo: string; respaldo: string; kg: number; completos: number | null; parciales: number[] | null }
export interface AjusteFisico { id: string; kg: number; unidades: number | null; causa: string; respaldo: string; estado: 'pendiente' | 'aprobada' | 'devuelta'; solicitado_por: string; pidio: string | null; resolvio: string | null; referencia: string | null; solicitado_en: string }
export interface CriterioFila { pct: number | null; kg: number | null; referencia: string }
/** El conteo de Producción › Silos que atiende la diferencia de un silo con varios lotes. */
export interface CasoSilo { estado: 'ok' | 'por_aprobar' | 'recontar' | 'aprobado' | 'reemplazado' | 'otra_operacion'; semana: string; medido_en: string; conto: string | null; aprobo: string | null; aprobado_en: string | null; motivo: string | null; sistema_kg?: number; contado_kg?: number; diferencia_kg?: number }
export interface FilaJornada { id: string; lote_id: string | null; sector_id: string | null; silo_id: string | null; producto_id: string; producto: string; presentacion: string; codigo: string; lugar: string; hallazgo: boolean; vueltas: number; contado: boolean; conte_yo: boolean;
  mia: { metodo: string; completos: number | null; parciales: number[] | null; kg: number; respaldo: string } | null;
  libros_kg?: number; libros_unidades?: number | null; comparable_kg?: number; comparable_u?: number | null; kg?: number | null; unidades?: number | null; metodo?: string | null; diferencia_kg?: number | null; diferencia_u?: number | null; tardio_kg?: number; tardio_n?: number; posterior_n?: number; estado?: string; independiente?: boolean; fuera_alcance?: string | null; criterio?: CriterioFila | null; varios_lotes?: boolean; caso_silo?: CasoSilo | null; libros_parciales?: number[]; resultado?: string; operacion_id?: string | null; lecturas?: LecturaConteo[] | null; ajuste?: AjusteFisico | null }
export interface Jornada { id: string; codigo: string; tipo: string; estado: EstadoJornada; corte: string; en_curso: string; abrio: string | null; motivo: string | null; ve_libros: boolean; filas: FilaJornada[]; fuera: { codigo: string; tipo: string; kg: number; en: string }[]; bitacora: { en: string; por: string | null; texto: string }[] }

export interface PanelCriterios { autoriza: boolean; productos: { id: string; nombre: string }[]; criterios: { id: string; producto: string | null; metodo: string | null; pct: number | null; kg: number | null; referencia: string; autorizo: string | null; autorizado_en: string; retiro: string | null; retirado_en: string | null }[] }
/** Vacío es «sin ese límite» (null); lo ilegible es undefined. */
export function leerCriterio(v: unknown): number | null | undefined { const t = String(v ?? '').trim(); return t ? leerKilos(t) ?? undefined : null; }

export const TIPO_JORNADA: Record<string, string> = { parcial: 'Parcial', general: 'General', ciclico: 'Cíclico' };
export const ESTADO_JORNADA: Record<EstadoJornada, string> = { en_conteo: 'En conteo', en_conciliacion: 'En conciliación', cerrada: 'Finalizada', archivada: 'Archivada con pendientes', anulada: 'Anulada' };
export const METODO_CONTADO: Record<string, string> = { ...METODO_CORTO, nominal: 'Conteo nominal', individual: 'Pesaje individual', volumetrico: 'Medición volumétrica' };
export const signoKg = (n: number) => `${n > 0.05 ? '+' : ''}${kg(Math.abs(n) < 0.05 ? 0 : n)}`;
export const resuelta = (f: FilaJornada) => f.estado === 'Aplicado' || f.estado === 'Conforme' || f.estado === 'Resuelto en Silos';
const suma = (f: FilaJornada[], c: (x: FilaJornada) => number | null | undefined) => Math.round(f.reduce((t, x) => t + Number(c(x) ?? 0), 0) * 10) / 10;

export interface ProductoContado { id: string; nombre: string; filas: FilaJornada[]; libros: number; fisico: number; diferencia: number; pendientes: number }
export function porProductoContado(filas: FilaJornada[], modo: 'todo' | 'granel' | 'envasado'): ProductoContado[] {
  const m = new Map<string, FilaJornada[]>();
  for (const f of filas) if (modo === 'todo' || (modo === 'granel') === (f.presentacion === 'granel')) m.set(f.producto_id ?? f.producto, [...(m.get(f.producto_id ?? f.producto) ?? []), f]);
  return [...m].map(([id, a]) => ({ id, nombre: a[0]!.producto, filas: a, libros: suma(a, (x) => x.comparable_kg), fisico: suma(a, (x) => x.kg), diferencia: suma(a, (x) => x.diferencia_kg), pendientes: a.filter((x) => !resuelta(x)).length }));
}
/** Con parciales los envases pueden no compensarse: pasar 5 kg de un saco abierto suma un envase en el destino y no resta ninguno en el origen. Mandan los kilos. */
const conParciales = (f: FilaJornada) => !!f.libros_parciales?.length || !!f.lecturas?.at(-1)?.parciales?.length;
/** Por qué se pide recontar, con el criterio autorizado que se aplicó. */
export function razonReconteo(f: FilaJornada): string {
  if (f.metodo === 'volumetrico') return 'La medición volumétrica siempre se recuenta.';
  if (!f.criterio) return 'Requiere revisión: no hay criterio de reconteo autorizado para este producto y método. La recuenta otra persona.';
  const c = [f.criterio.pct != null ? `${Number(f.criterio.pct).toLocaleString('es-BO')} %` : '', f.criterio.kg != null ? kg(Number(f.criterio.kg)) : ''].filter(Boolean).join(' o ');
  return `Supera el criterio de reconteo vigente · ${c} · ${f.criterio.referencia}`;
}
/** La resolución en Silos, en una línea. Sin caso todavía, dice dónde se registra. */
export function textoCasoSilo(c: CasoSilo | null | undefined): string {
  if (!c) return 'El silo tiene varios lotes: cuéntelo y regularice la diferencia en Producción › Silos. La resolución se consulta aquí.';
  const cifra = c.contado_kg != null ? ` · Contado ${kg(Number(c.contado_kg))} · ${signoKg(Number(c.diferencia_kg ?? 0))}` : '', base = `Silos · ${fechaHoraBo(c.medido_en)}${c.conto ? ` · Contó ${c.conto}` : ''}`;
  if (c.estado === 'aprobado') return `${base}${cifra} · Aprobó ${c.aprobo ?? 'Producción'}${c.aprobado_en ? ` el ${fechaHoraBo(c.aprobado_en)}` : ''}${c.motivo ? ` · ${c.motivo}` : ''}`;
  return `${base}${cifra} · ${{ ok: 'Dentro de la tolerancia de Silos, sin ajuste', por_aprobar: 'Ajuste por aprobar en Silos', recontar: 'Silos pidió recontar', reemplazado: 'Otro conteo del silo reemplazó a este y no corresponde a esta diferencia: cuente de nuevo para este caso', otra_operacion: 'Lo cerró otra operación de Silos y no resuelve esta diferencia: cuente de nuevo para este caso' }[c.estado]}`;
}
/** Lleva la fila que originó el caso: el conteo que se registre desde ahí queda vinculado a ella. */
export const enlaceSilo = (f: FilaJornada) => `/produccion/silos?caso=${f.id}#${f.caso_silo?.estado === 'por_aprobar' ? 'ajuste' : 'silo'}-${f.silo_id}`;
/** Diferencias opuestas del mismo producto: traban el ajuste individual. Solo se ofrece el traslado si es el mismo lote, entre dos sectores, por la misma cantidad. */
export function opuestas(filas: FilaJornada[]): { traslado: { de: FilaJornada; a: FilaJornada } | null } | null {
  const d = filas.filter((f) => !f.hallazgo && f.resultado === 'abierta' && !resuelta(f) && Math.abs(Number(f.diferencia_kg ?? 0)) > 0.05);
  if (!d.some((f) => Number(f.diferencia_kg) < 0) || !d.some((f) => Number(f.diferencia_kg) > 0)) return null;
  const [de, a] = [...d].sort((x, y) => Number(x.diferencia_kg) - Number(y.diferencia_kg));
  const ok = d.length === 2 && de && a && de.lote_id && de.lote_id === a.lote_id && de.presentacion === a.presentacion && de.sector_id && a.sector_id && de.sector_id !== a.sector_id && Math.abs(Number(de.diferencia_kg) + Number(a.diferencia_kg)) <= 0.05 && (Number(de.diferencia_u ?? 0) + Number(a.diferencia_u ?? 0) === 0 || conParciales(de) || conParciales(a));
  return { traslado: ok ? { de, a } : null };
}

export const COLUMNAS_ACTA = ['Producto', 'Lote', 'Ubicación', 'Presentación', 'Libros al corte (kg)', 'Tardíos (kg)', 'Físico (kg)', 'Diferencia (kg)', 'Método', 'Estado', 'Referencia', 'Respaldo'];
/** El acta: la foto del corte tal como quedó, los tardíos aparte y lo contado. Sin lectura queda vacío: no se escribe cero. */
export const filasActa = (j: Jornada): (string | number | null)[][] => j.filas.map((f) => { const u = f.lecturas?.at(-1); return [f.producto, f.codigo, f.lugar, nombreEnvase(f.presentacion), f.hallazgo ? null : Number(f.libros_kg ?? 0), Number(f.tardio_kg ?? 0), u ? Number(f.kg) : null, u ? Number(f.diferencia_kg) : null,
  u ? METODO_CONTADO[u.metodo] ?? u.metodo : '', f.estado ?? '', f.ajuste ? [f.ajuste.causa, f.ajuste.referencia].filter(Boolean).join(' · ') : f.resultado === 'trasladada' ? 'Traslado verificado' : f.caso_silo ? textoCasoSilo(f.caso_silo) : '', u?.respaldo ?? '']; });
export const notasActa = (j: Jornada): string[][] => [
  ...(j.en_curso ? [['Operaciones al abrir', '', j.en_curso]] : []),
  ...j.fuera.map((x) => ['Tardío fuera del alcance', fechaHoraBo(x.en), `${x.codigo} · ${x.tipo} · ${signoKg(Number(x.kg))}`]),
  ...j.filas.flatMap((f) => (f.lecturas ?? []).map((v, i) => [i ? 'Reconteo' : 'Lectura', fechaHoraBo(v.en), [f.codigo, f.lugar, v.por, METODO_CONTADO[v.metodo] ?? v.metodo, kg(v.kg), v.completos != null ? `${v.completos} completos` : '', v.parciales?.length ? `parciales ${v.parciales.map((p) => kg(p)).join('; ')}` : '', v.respaldo].filter(Boolean).join(' · ')])),
  ...j.bitacora.map((b) => ['Bitácora', fechaHoraBo(b.en), [b.por, b.texto].filter(Boolean).join(' · ')]),
];
