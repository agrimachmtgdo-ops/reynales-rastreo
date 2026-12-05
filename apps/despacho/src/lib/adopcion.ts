/**
 * Tablero de adopción del piloto (Versión 2.0 · Fase 0 · 0.4): ¿el equipo y los transportistas
 * usan el sistema en cada viaje? Cinco indicadores por semana (lunes a domingo, hora de Bolivia).
 * Funciones puras: los datos los arma adopcionServidor.
 */

export type IdAdopcion = 'viajes' | 'gps' | 'ticket' | 'prueba' | 'documentos';
export type EstadoAdopcion = 'cumple' | 'atencion' | 'no_cumple' | 'pocos_datos';

export interface MetasAdopcion {
  viajes_pct: number; gps_pct: number; ticket_pct: number; prueba_pct: number; documentos_pct: number;
  /** Señal mínima de un viaje para contar como «GPS útil» (la meta «Señal GPS» de Indicadores y metas). */
  senal_viaje_pct: number;
}
export const METAS_ADOPCION_INICIALES: MetasAdopcion = { viajes_pct: 100, gps_pct: 90, ticket_pct: 95, prueba_pct: 90, documentos_pct: 100, senal_viaje_pct: 80 };

/** Con menos casos que esto en la semana, el indicador queda «pocos datos», sin color. */
export const MINIMO_ADOPCION = 5;
/** A menos de estos puntos de la meta: ámbar. */
export const MARGEN_ATENCION = 10;

export interface CamionAdopcion {
  id: string; mision_id: string; mision: string; tramo: number; ultimo: number;
  transportista_id: string; transportista: string; placa: string | null; chofer: string | null; telefono: string | null;
  etapa: string; salida: string; fin: string | null;
  minutos_viaje: number; minutos_sin_senal: number;
  con_ticket: boolean; con_prueba: boolean; prueba_con_foto: boolean;
}
export interface EnvioAdopcion {
  id: string; pedido: string; cliente: string; numero: number; fecha_carga: string; toneladas: number;
  mision_id: string | null; mision: string | null;
}
export interface MisionDocAdopcion { id: string; codigo: string; salida: string; exige: boolean; completo: boolean; faltaban: string[] }
export interface DatosAdopcion { camiones: CamionAdopcion[]; envios: EnvioAdopcion[]; misiones: MisionDocAdopcion[] }

export const DEFINICION_ADOPCION: Record<IdAdopcion, { nombre: string; cumple: string; meta: keyof MetasAdopcion; unidad: string }> = {
  viajes: { nombre: 'Viajes por el sistema', cumple: 'Envío del programa con fecha de carga en la semana que tiene misión creada.', meta: 'viajes_pct', unidad: 'envíos' },
  gps: { nombre: 'GPS útil', cumple: 'Viaje con señal en al menos la meta de «Señal GPS» del recorrido (un corte de más de 15 min cuenta sin señal). Cuenta todos los camiones que salieron: de fábrica o del transbordo.', meta: 'gps_pct', unidad: 'viajes' },
  ticket: { nombre: 'Ticket de balanza', cumple: 'Camión del tramo 1 que salió con número de ticket y peso de balanza, no con peso «previsto».', meta: 'ticket_pct', unidad: 'camiones' },
  prueba: { nombre: 'Prueba de entrega', cumple: 'Camión entregado al cliente con prueba de entrega: quién recibió, kilos y foto de la guía.', meta: 'prueba_pct', unidad: 'entregas' },
  documentos: { nombre: 'Documentos al salir', cumple: 'Misión con todos los documentos de salida que exige su cliente subidos antes de que saliera el camión.', meta: 'documentos_pct', unidad: 'misiones' },
};
export const ORDEN_ADOPCION: IdAdopcion[] = ['viajes', 'gps', 'ticket', 'prueba', 'documentos'];

const num = (v: unknown, d: number) => (v === null || v === undefined || v === '' || !Number.isFinite(Number(v)) ? d : Number(v));
export function leerMetasAdopcion(v: unknown): MetasAdopcion {
  const o = (v && typeof v === 'object' ? v : {}) as Record<string, unknown>;
  const m = METAS_ADOPCION_INICIALES;
  return {
    viajes_pct: num(o.viajes_pct, m.viajes_pct), gps_pct: num(o.gps_pct, m.gps_pct), ticket_pct: num(o.ticket_pct, m.ticket_pct),
    prueba_pct: num(o.prueba_pct, m.prueba_pct), documentos_pct: num(o.documentos_pct, m.documentos_pct), senal_viaje_pct: num(o.senal_viaje_pct, m.senal_viaje_pct),
  };
}

// ---------------------------------------------------------------------------
// Semanas (lunes a domingo, hora de Bolivia UTC-4)
// ---------------------------------------------------------------------------
const DIA = 86_400_000;
const sumar = (f: string, dias: number) => new Date(Date.parse(`${f}T00:00:00Z`) + dias * DIA).toISOString().slice(0, 10);
export const fechaBolivia = (iso: string) => new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 10);
/** Lunes de la semana de una fecha AAAA-MM-DD. */
export function lunesDe(f: string): string {
  const dow = new Date(`${f}T00:00:00Z`).getUTCDay(); // 0 = domingo
  return sumar(f, -((dow + 6) % 7));
}
export const domingoDe = (lunes: string) => sumar(lunes, 6);
/** Los n lunes que terminan en `lunes` (el más antiguo primero). */
export const semanasHasta = (lunes: string, n: number) => Array.from({ length: n }, (_, i) => sumar(lunes, -7 * (n - 1 - i)));
export const semanaAnterior = (lunes: string) => sumar(lunes, -7);
export const semanaSiguiente = (lunes: string) => sumar(lunes, 7);
const enSemana = (fecha: string, lunes: string) => fecha >= lunes && fecha <= domingoDe(lunes);

// ---------------------------------------------------------------------------
// Reglas por caso
// ---------------------------------------------------------------------------
export const senalDe = (c: CamionAdopcion) => (c.minutos_viaje > 0 ? Math.max(0, 1 - Math.min(c.minutos_sin_senal, c.minutos_viaje) / c.minutos_viaje) : null);
export const gpsUtil = (c: CamionAdopcion, m: MetasAdopcion) => { const s = senalDe(c); return s === null ? null : s * 100 >= m.senal_viaje_pct; };
/** Los camiones del último tramo que ya entregaron son los que deben tener prueba de entrega. */
export const debePrueba = (c: CamionAdopcion) => c.tramo >= c.ultimo && c.etapa === 'entregado';
export const pruebaCompleta = (c: CamionAdopcion) => c.con_prueba && c.prueba_con_foto;

export function estadoDe(cumplen: number, total: number, metaPct: number): EstadoAdopcion {
  if (total < MINIMO_ADOPCION) return 'pocos_datos';
  const p = (cumplen / total) * 100;
  if (p >= metaPct) return 'cumple';
  return p >= metaPct - MARGEN_ATENCION ? 'atencion' : 'no_cumple';
}

export interface ResultadoAdopcion { id: IdAdopcion; cumplen: number; total: number; pct: number | null; meta: number; estado: EstadoAdopcion }

/** Los datos de una semana. */
export function deLaSemana(d: DatosAdopcion, lunes: string): DatosAdopcion {
  return {
    camiones: d.camiones.filter((c) => enSemana(fechaBolivia(c.salida), lunes)),
    envios: d.envios.filter((e) => enSemana(e.fecha_carga, lunes)),
    misiones: d.misiones.filter((m) => enSemana(fechaBolivia(m.salida), lunes)),
  };
}

/** Cumplen y total de cada indicador (sin filtrar por semana). */
export function conteos(d: DatosAdopcion, m: MetasAdopcion): Record<IdAdopcion, { cumplen: number; total: number }> {
  const gps = d.camiones.map((c) => gpsUtil(c, m)).filter((x): x is boolean => x !== null);
  const t1 = d.camiones.filter((c) => c.tramo === 1);
  const entregas = d.camiones.filter(debePrueba);
  const docs = d.misiones.filter((x) => x.exige);
  return {
    viajes: { cumplen: d.envios.filter((e) => e.mision_id).length, total: d.envios.length },
    gps: { cumplen: gps.filter(Boolean).length, total: gps.length },
    ticket: { cumplen: t1.filter((c) => c.con_ticket).length, total: t1.length },
    prueba: { cumplen: entregas.filter(pruebaCompleta).length, total: entregas.length },
    documentos: { cumplen: docs.filter((x) => x.completo).length, total: docs.length },
  };
}

export function indicadores(d: DatosAdopcion, m: MetasAdopcion): ResultadoAdopcion[] {
  const c = conteos(d, m);
  return ORDEN_ADOPCION.map((id) => {
    const { cumplen, total } = c[id];
    const meta = m[DEFINICION_ADOPCION[id].meta];
    return { id, cumplen, total, pct: total ? cumplen / total : null, meta, estado: estadoDe(cumplen, total, meta) };
  });
}

/** Tendencia: % de cada indicador por semana (null sin casos). */
export function tendencia(d: DatosAdopcion, m: MetasAdopcion, lunes: string[]) {
  return lunes.map((l) => ({ lunes: l, indicadores: indicadores(deLaSemana(d, l), m) }));
}

export interface FilaTransportista {
  transportista_id: string; transportista: string; viajes: number;
  gps: { cumplen: number; total: number }; ticket: { cumplen: number; total: number }; prueba: { cumplen: number; total: number };
}

/** Lo que depende del transportista y su chofer: GPS útil y prueba de entrega (y el ticket, como dato). */
export function porTransportista(camiones: CamionAdopcion[], m: MetasAdopcion): FilaTransportista[] {
  const filas = new Map<string, FilaTransportista>();
  for (const c of camiones) {
    const f = filas.get(c.transportista_id) ?? {
      transportista_id: c.transportista_id, transportista: c.transportista, viajes: 0,
      gps: { cumplen: 0, total: 0 }, ticket: { cumplen: 0, total: 0 }, prueba: { cumplen: 0, total: 0 },
    };
    f.viajes++;
    const g = gpsUtil(c, m);
    if (g !== null) { f.gps.total++; if (g) f.gps.cumplen++; }
    if (c.tramo === 1) { f.ticket.total++; if (c.con_ticket) f.ticket.cumplen++; }
    if (debePrueba(c)) { f.prueba.total++; if (pruebaCompleta(c)) f.prueba.cumplen++; }
    filas.set(c.transportista_id, f);
  }
  // Primero los que más fallan (más casos sin cumplir).
  const fallas = (f: FilaTransportista) => f.gps.total - f.gps.cumplen + f.prueba.total - f.prueba.cumplen;
  return [...filas.values()].sort((a, b) => fallas(b) - fallas(a) || a.transportista.localeCompare(b.transportista));
}

export interface CasoAdopcion {
  indicador: IdAdopcion;
  /** Fecha de Bolivia (salida o fecha de carga). */
  fecha: string;
  mision_id: string | null; mision: string | null;
  transportista: string | null; placa: string | null; chofer: string | null; telefono: string | null;
  motivo: string;
}

const pctTexto = (p: number) => `${Math.round(p * 100)} %`;

/** Los casos que no cumplieron, para revisar el lunes. */
export function casos(d: DatosAdopcion, m: MetasAdopcion): CasoAdopcion[] {
  const lista: CasoAdopcion[] = [];
  const camion = (c: CamionAdopcion) => ({
    fecha: fechaBolivia(c.salida), mision_id: c.mision_id, mision: c.mision, transportista: c.transportista, placa: c.placa, chofer: c.chofer, telefono: c.telefono,
  });
  for (const e of d.envios) {
    if (!e.mision_id) lista.push({ indicador: 'viajes', fecha: e.fecha_carga, mision_id: null, mision: null, transportista: null, placa: null, chofer: null, telefono: null,
      motivo: `${e.pedido} · envío ${e.numero} de ${e.cliente} (${e.toneladas.toLocaleString('es-BO')} t) sin misión creada` });
  }
  for (const c of d.camiones) {
    const s = senalDe(c);
    if (s !== null && s * 100 < m.senal_viaje_pct) {
      lista.push({ indicador: 'gps', ...camion(c), motivo: `Señal en ${pctTexto(s)} del viaje${c.fin ? '' : ' (aún en viaje)'}` });
    }
    if (c.tramo === 1 && !c.con_ticket) lista.push({ indicador: 'ticket', ...camion(c), motivo: 'Salió sin ticket de balanza (peso previsto)' });
    if (debePrueba(c) && !pruebaCompleta(c)) {
      lista.push({ indicador: 'prueba', ...camion(c), motivo: c.con_prueba ? 'Prueba de entrega sin foto de la guía' : 'Entregado sin prueba de entrega' });
    }
  }
  for (const x of d.misiones) {
    if (x.exige && !x.completo) lista.push({ indicador: 'documentos', fecha: fechaBolivia(x.salida), mision_id: x.id, mision: x.codigo, transportista: null, placa: null, chofer: null, telefono: null,
      motivo: `Al salir faltaba: ${x.faltaban.join(', ')}` });
  }
  const orden = (i: IdAdopcion) => ORDEN_ADOPCION.indexOf(i);
  return lista.sort((a, b) => orden(a.indicador) - orden(b.indicador) || a.fecha.localeCompare(b.fecha));
}

export const TEXTO_ESTADO_ADOPCION: Record<EstadoAdopcion, string> = { cumple: 'Cumple', atencion: 'Atención', no_cumple: 'No cumple', pocos_datos: 'Pocos datos' };
