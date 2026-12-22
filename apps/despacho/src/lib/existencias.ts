/** F5 · Existencias por estado y reservas. Funciones puras; el cálculo vive en la base (20280508000100). */
import { PRESENTACIONES } from './lotes.ts';

export interface Existencia {
  lote_id: string; codigo: string; producto_id: string; producto: string; presentacion: string; kg_unidad: number | null; nave: string | null; vence: string | null;
  impedimento: string | null; fisico_kg: number; retenido_kg: number; reservado_kg: number; disponible_kg: number; en_carga_kg: number; sin_respaldo_kg: number;
}
export interface Retencion {
  id: string; lote_id: string; lote: string; producto: string; presentacion: string; origen: 'calidad' | 'devolucion'; kg: number; pendiente_kg: number; motivo: string;
  nota: string | null; por_aprobar: boolean; registro: string | null; registrado_en: string; puede: boolean;
}
export interface Compromiso {
  tipo: 'pedido' | 'nota'; id: string; linea_id: string | null; venta: string; cliente: string | null; producto_id: string | null; producto: string; presentacion: string | null;
  fecha: string; prioridad: string; tope_kg: number; cargado_kg: number; reservado_kg: number; por_reservar_kg: number; disponible_kg: number; faltante_kg: number; retenido_kg: number; puede: boolean;
}
export interface Reserva {
  id: string; numero: number; venta: string; cliente: string | null; pedido_id: string | null; nota_id: string | null; envio: number | null; planta: string | null; lote_id: string; lote: string;
  producto: string; presentacion: string; kg: number; consumido_kg: number; liberado_kg: number; pendiente_kg: number; estado: 'activa' | 'consumida' | 'liberada'; motivo: string | null;
  sin_respaldo: boolean; registro: string | null; registrado_en: string; puede: boolean;
}
export interface Vinculo { caso: string; referencia: string; mision_id: string | null; lote_id: string | null; detalle: string; kg: number | null; fecha: string }
export interface DetalleLote {
  estado: { impedimento: string | null; saldo_kg: number; en_carga_kg: number; retenido_kg: number; reservado_kg: number; disponible_kg: number; sin_respaldo_kg: number } | null;
  cuadre: { tipo: string; kg: number }[];
  ventas: { lote: string; nota: string; cliente: string | null; fecha: string; placa: string | null; kg: number; sacos: number; estado: string; devuelta: boolean }[];
  devoluciones: { lote: string; nota: string; fecha: string; kg: number; pendiente_kg: number }[];
  historial: { accion: string; kg: number; motivo: string | null; creado_en: string; usuario: string | null; venta: string | null }[];
}

export const kgTexto = (n: number) => `${(Math.round(Number(n) * 10) / 10).toLocaleString('es-BO', { maximumFractionDigits: 1 })} kg`;
const kgUnidad = (p: string | null) => PRESENTACIONES.find((x) => x.id === p)?.kg ?? null;
/** «1.200 sacos», «12 big bags» o «8.000 kg» si es granel o la presentación no está definida. */
export function cantidad(presentacion: string | null, kg: number): string {
  const u = kgUnidad(presentacion);
  if (!u) return kgTexto(kg);
  const n = Math.round(Number(kg) / u);
  const big = presentacion === 'big_bag_1200';
  return `${n.toLocaleString('es-BO')} ${big ? (n === 1 ? 'big bag' : 'big bags') : n === 1 ? 'saco' : 'sacos'}`;
}
/** Cantidad para escribir en el formulario (sacos o big bags enteros; kg si es granel). */
export const enUnidades = (presentacion: string | null, kg: number) => { const u = kgUnidad(presentacion); return u ? Math.floor(Number(kg) / u) : Number(kg); };
export const nombreUnidad = (presentacion: string | null) => (!kgUnidad(presentacion) ? 'kg' : presentacion === 'big_bag_1200' ? 'big bags' : 'sacos');

export const CAMPOS = ['fisico_kg', 'retenido_kg', 'reservado_kg', 'disponible_kg', 'en_carga_kg'] as const;
export type Totales = Record<(typeof CAMPOS)[number], number>;
export interface GrupoExistencia { clave: string; producto: string; presentacion: string; lotes: Existencia[]; total: Totales }

/** Un grupo por producto y presentación, en el orden recibido (vence antes, primero). */
export function agrupar(filas: Existencia[]): GrupoExistencia[] {
  const m = new Map<string, GrupoExistencia>();
  for (const f of filas) {
    const clave = `${f.producto_id}|${f.presentacion}`;
    let g = m.get(clave);
    if (!g) m.set(clave, g = { clave, producto: f.producto, presentacion: f.presentacion, lotes: [], total: { fisico_kg: 0, retenido_kg: 0, reservado_kg: 0, disponible_kg: 0, en_carga_kg: 0 } });
    g.lotes.push(f);
    for (const c of CAMPOS) g.total[c] += Number(f[c]);
  }
  return [...m.values()];
}

const llano = (t: string) => t.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();
export const contiene = (q: string | undefined, ...textos: (string | null | undefined)[]) => !q?.trim() || textos.some((t) => t && llano(t).includes(llano(q.trim())));

/** Lotes que se pueden elegir para una venta: mismo producto (o variante) y presentación, con algo disponible. */
export function lotesPara(c: Pick<Compromiso, 'producto_id' | 'presentacion'>, filas: Existencia[], base: Map<string, string | null>): Existencia[] {
  return filas.filter((f) => f.disponible_kg > 0 && c.producto_id && (f.producto_id === c.producto_id || base.get(f.producto_id) === c.producto_id) && (!c.presentacion || f.presentacion === c.presentacion));
}

export const CASOS: Record<string, string> = {
  lote_a_mano: 'Lote sin vincular', sin_lote: 'Salida sin lotes', carga_cancelada: 'Carga por devolver', saldo: 'Saldo por revisar',
  sin_respaldo: 'Reserva sin respaldo', carga_sobre_reserva: 'Cargó lo reservado', carga_sobre_retenido: 'Cargó lo retenido',
};
export const ACCIONES: Record<string, string> = {
  reservada: 'Reservado', consumida: 'Cargado de su reserva', devuelta: 'Volvió a su reserva', liberada: 'Reserva liberada', retenida: 'Retenido', aprobada: 'Liberado por Calidad',
  baja: 'Dado de baja', carga_sobre_reserva: 'Cargado sobre lo reservado', carga_sobre_retenido: 'Cargado sobre lo retenido',
};

/** Resultado de reservar, para el aviso en pantalla. */
export function textoReserva(r: { presentacion: string; reservado_kg: number; faltante_kg: number; lotes: { lote: string }[] }): string {
  if (Number(r.reservado_kg) <= 0) return `No hay producto liberado disponible. Faltan ${cantidad(r.presentacion, r.faltante_kg)}.`;
  const de = ` de ${r.lotes.map((l) => l.lote).join(', ')}`;
  return `Se reservaron ${cantidad(r.presentacion, r.reservado_kg)}${de}.${Number(r.faltante_kg) > 0 ? ` Faltan ${cantidad(r.presentacion, r.faltante_kg)}.` : ''}`;
}
