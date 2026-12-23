/**
 * F6 · Necesidad de transporte por fecha (pruebas T05 y T06 del plan).
 * Los viajes se redondean por fecha y por grupo que puede compartir camión, nunca sobre el total del período.
 * Del grupo se descuenta solo la capacidad ya confirmada para ese mismo grupo.
 */
import type { FilaPrograma } from './programa.ts';
import { TONELADAS_POR_CAMION } from './pedidos.ts';

/** Lo mínimo de un envío para calcular sus viajes. */
export interface EnvioTransporte {
  id: string;
  fecha: string;
  destino: string;
  cliente: string;
  producto: string;
  /** El camión sale hacia un transbordo: otro camión sigue al destino final. */
  transbordo: boolean;
  /** Toneladas comerciales que todavía no salieron de fábrica. */
  pendiente: number;
  /** Toneladas comerciales que todavía no tomó el camión del segundo tramo. */
  pendienteTramo2: number;
  /** Capacidad ya confirmada y sin salir, en toneladas. */
  capacidad: number;
  capacidadTramo2: number;
  /** Camiones confirmados y sin salir de fábrica. De ellos, los que cuentan con la capacidad de referencia porque la suya no consta. */
  confirmados?: number;
  sinPlaca?: number;
  estimados?: number;
}

export interface GrupoTransporte {
  clave: string;
  fecha: string;
  destino: string;
  cliente: string;
  producto: string;
  transbordo: boolean;
  envios: number;
  pendiente: number;
  /** Viajes mínimos para lo pendiente del grupo. */
  viajes: number;
  /** Pendiente que ya tiene transporte confirmado de su propio grupo. */
  cubierto: number;
  /** Viajes que falta contratar. */
  faltan: number;
  /** Toneladas pendientes sin camión confirmado. */
  capacidadFaltante: number;
  confirmados: number;
  /** Confirmados por el transportista que todavía no dieron placa. */
  sinPlaca: number;
  /** Con placa, pero sin capacidad registrada. */
  estimados: number;
  /** Segundo tramo: recursos aparte, sobre las mismas toneladas comerciales. */
  viajesTramo2: number;
  faltanTramo2: number;
}

const redondo = (n: number) => Math.round(n * 100) / 100;
/** Viajes para esas toneladas, sin un camión de más por redondeo. */
export const viajesPara = (toneladas: number, capacidad = TONELADAS_POR_CAMION) => toneladas > 1e-6 ? Math.ceil(toneladas / capacidad - 1e-9) : 0;

/** Comparten camión solo los envíos de la misma fecha, cliente, destino, producto y recorrido. */
export const claveCompatible = (e: Pick<EnvioTransporte, 'fecha' | 'destino' | 'cliente' | 'producto' | 'transbordo'>) =>
  JSON.stringify([e.fecha, e.destino, e.cliente, e.producto, e.transbordo]);

export function necesidadTransporte(envios: EnvioTransporte[], capacidad = TONELADAS_POR_CAMION): GrupoTransporte[] {
  const grupos = new Map<string, EnvioTransporte[]>();
  for (const e of envios) {
    if (e.pendiente <= 0 && e.pendienteTramo2 <= 0) continue;
    const k = claveCompatible(e);
    grupos.set(k, [...(grupos.get(k) ?? []), e]);
  }
  const suma = (l: EnvioTransporte[], f: (e: EnvioTransporte) => number) => redondo(l.reduce((t, e) => t + Math.max(0, f(e)), 0));
  return [...grupos].map(([clave, l]) => {
    const { fecha, destino, cliente, producto, transbordo } = l[0]!;
    const pendiente = suma(l, (e) => e.pendiente);
    const confirmada = suma(l, (e) => e.capacidad);
    const pendiente2 = transbordo ? suma(l, (e) => e.pendienteTramo2) : 0;
    const confirmada2 = suma(l, (e) => e.capacidadTramo2);
    return {
      clave, fecha, destino, cliente, producto, transbordo, envios: l.length, pendiente,
      viajes: viajesPara(pendiente, capacidad),
      cubierto: Math.min(pendiente, confirmada),
      faltan: viajesPara(redondo(pendiente - confirmada), capacidad),
      capacidadFaltante: redondo(Math.max(0, pendiente - confirmada)),
      confirmados: suma(l, (e) => e.confirmados ?? 0), sinPlaca: suma(l, (e) => e.sinPlaca ?? 0), estimados: suma(l, (e) => e.estimados ?? 0),
      viajesTramo2: viajesPara(pendiente2, capacidad),
      faltanTramo2: viajesPara(redondo(pendiente2 - confirmada2), capacidad),
    };
  }).sort((a, b) => a.fecha.localeCompare(b.fecha) || a.destino.localeCompare(b.destino, 'es') || a.cliente.localeCompare(b.cliente, 'es') || a.producto.localeCompare(b.producto, 'es'));
}

export interface ResumenTransporte { confirmados: number; referencia: number; capacidadFaltante: number; pendiente: number; viajes: number; faltan: number; faltanTramo2: number; equivalentes: number }
export function resumenTransporte(grupos: GrupoTransporte[], capacidad = TONELADAS_POR_CAMION): ResumenTransporte {
  const s = (f: (g: GrupoTransporte) => number) => grupos.reduce((t, g) => t + f(g), 0);
  const pendiente = redondo(s((g) => g.pendiente));
  return { confirmados: s((g) => g.confirmados), referencia: s((g) => g.sinPlaca + g.estimados), capacidadFaltante: redondo(s((g) => g.capacidadFaltante)), pendiente, viajes: s((g) => g.viajes), faltan: s((g) => g.faltan), faltanTramo2: s((g) => g.faltanTramo2), equivalentes: viajesPara(pendiente, capacidad) };
}

/** Cobertura: toneladas pendientes con transporte confirmado de su grupo sobre las pendientes del horizonte. Null si no hay nada pendiente. */
export function cobertura(grupos: GrupoTransporte[], hastaFecha: string): { cubierto: number; pendiente: number; pct: number } | null {
  const l = grupos.filter((g) => g.fecha <= hastaFecha);
  const pendiente = redondo(l.reduce((t, g) => t + g.pendiente, 0));
  if (pendiente <= 0) return null;
  const cubierto = redondo(l.reduce((t, g) => t + g.cubierto, 0));
  return { cubierto, pendiente, pct: Math.floor((cubierto / pendiente) * 100) };
}

/** Cómo se dice que un camión confirmado cuenta con una capacidad que no consta. Vacío si todas constan. */
export function textoReferencia(g: Pick<GrupoTransporte, 'sinPlaca' | 'estimados'>): string {
  return [g.sinPlaca > 0 && `${g.sinPlaca} sin placa`, g.estimados > 0 && `${g.estimados} con capacidad estimada`].filter(Boolean).join(' · ');
}

/** Camión asignado a la misión de un envío. */
export interface CamionTransporte {
  etapa: string;
  tramo: number;
  ausencia_causa: string | null;
  toneladas_cargadas: number | null;
  toneladas_declaradas: number | null;
  vehiculo: { capacidad_tn: number | null } | null;
}
const SIN_SALIR = ['programado', 'cargado'];

/** Pendiente y capacidad confirmada de un envío, a partir del programa y de sus camiones. */
export function envioTransporte(f: FilaPrograma, camiones: CamionTransporte[], capacidad = TONELADAS_POR_CAMION): EnvioTransporte {
  const tramo = (n: 1 | 2, confirmados: number) => {
    const vivos = camiones.filter((c) => (c.tramo === 1 ? 1 : 2) === n && c.etapa !== 'cancelado' && !c.ausencia_causa);
    const ausentes = camiones.filter((c) => (c.tramo === 1 ? 1 : 2) === n && c.ausencia_causa).length;
    const salieron = vivos.filter((c) => !SIN_SALIR.includes(c.etapa));
    const cap = (c: CamionTransporte) => Number(c.vehiculo?.capacidad_tn) || capacidad;
    // Lo que llevó: su peso o, si falta, su parte prevista del envío.
    const llevo = (c: CamionTransporte) => Number(n === 1 ? c.toneladas_cargadas : c.toneladas_declaradas) || Number(f.toneladas) / Math.max(1, f.camiones_necesarios);
    // Confirmados por el transportista que todavía no tienen placa.
    const sinPlaca = Math.max(0, confirmados - vivos.length - ausentes);
    const porSalir = vivos.filter((c) => SIN_SALIR.includes(c.etapa));
    return {
      confirmados: porSalir.length + sinPlaca, sinPlaca, estimados: porSalir.filter((c) => !Number(c.vehiculo?.capacidad_tn)).length,
      pendiente: redondo(Math.max(0, Number(f.toneladas) - salieron.reduce((t, c) => t + llevo(c), 0))),
      capacidad: porSalir.reduce((t, c) => t + cap(c), 0) + sinPlaca * capacidad,
    };
  };
  const t1 = tramo(1, f.camiones_confirmados), t2 = tramo(2, f.t2_confirmados ?? 0);
  return {
    id: f.envio_id, fecha: f.fecha_carga ?? f.entrega_vigente, destino: f.destino, cliente: f.cliente, producto: f.producto, transbordo: !!f.transbordo,
    pendiente: t1.pendiente, capacidad: t1.capacidad, pendienteTramo2: f.transbordo ? t2.pendiente : 0, capacidadTramo2: t2.capacidad,
    confirmados: t1.confirmados, sinPlaca: t1.sinPlaca, estimados: t1.estimados,
  };
}
