/**
 * Turno en planta (observaciones de Ronald, dic-2026): lógica sin pantalla del registro del turno y de su cierre.
 * Humedad por punto (entrada / salida de extrusora), motivos por línea y por uso, paradas antes de la apertura,
 * límite del horómetro (horas desde la apertura real), producción estimada en vivo y el aviso completo de lo registrado.
 */

/** Bolivia no cambia de hora: UTC−4. */
const OFFSET_MS = -4 * 3_600_000;
const DIA_MS = 86_400_000;

const nf = (n: number, d = 0) => Number(n).toLocaleString('es-BO', { minimumFractionDigits: 0, maximumFractionDigits: d });
const kg = (n: number) => `${nf(Math.round(Number(n) * 10) / 10, 1)} kg`;

/** «21:42» en La Paz. */
export function horaLaPaz(iso: string | number | null | undefined): string {
  if (iso == null || iso === '') return '';
  const ms = typeof iso === 'number' ? iso : Date.parse(iso);
  if (Number.isNaN(ms)) return '';
  const d = new Date(ms + OFFSET_MS);
  return `${String(d.getUTCHours()).padStart(2, '0')}:${String(d.getUTCMinutes()).padStart(2, '0')}`;
}

// ---------------------------------------------------------------------------
// Duración del turno (duracion_turno en la base)
// ---------------------------------------------------------------------------

/** Lo que devuelve duracion_turno: horas desde la apertura real (o la marcha anotada) hasta ahora o el cierre. */
export interface DuracionTurno {
  desde: string; hasta: string; origen: 'apertura' | 'marcha' | 'plantilla'; horas: number; minutos: number; en_curso: boolean;
  abierto_en: string | null; cerrado_en: string | null; inicio_horario: string | null; fin_horario: string | null;
  abierto_tarde_min: number | null; apertura_fuera_horario: boolean;
}

/** Tolerancia del horómetro frente al tiempo del turno (control «horometro_dentro_turno», 30 min por defecto). */
export const TOLERANCIA_HOROMETRO_MIN = 30;

/** Horas máximas que puede marcar un horómetro: desde la apertura (o la marcha) hasta ahora, más la tolerancia. */
export function maxHorasHorometro(desdeIso: string, hastaMs: number, toleranciaMin = TOLERANCIA_HOROMETRO_MIN): number {
  const h = Math.max(0, (hastaMs - Date.parse(desdeIso)) / 3_600_000);
  return Math.round((h + toleranciaMin / 60) * 100) / 100;
}

/** ¿Las horas de marcha del horómetro son imposibles para el tiempo que lleva el turno? */
export const horometroImposible = (marchaH: number | null | undefined, maxH: number | null | undefined) =>
  marchaH != null && maxH != null && marchaH > maxH + 1e-9;

/** «21 min», «1 h 05 min» */
export function duracionTexto(min: number): string {
  const m = Math.max(0, Math.round(min));
  if (m < 60) return `${m} min`;
  return `${Math.floor(m / 60)} h${m % 60 ? ` ${String(m % 60).padStart(2, '0')} min` : ''}`;
}

/** «Abierto a las 21:42», con la marca si quedó fuera del horario de la plantilla (no cambia el nombre del turno). */
export function textoApertura(d: Pick<DuracionTurno, 'abierto_en' | 'apertura_fuera_horario' | 'inicio_horario' | 'fin_horario'>): { texto: string; fuera: boolean } {
  const h = horaLaPaz(d.abierto_en);
  if (!h) return { texto: '', fuera: false };
  if (!d.apertura_fuera_horario) return { texto: `Abierto a las ${h}`, fuera: false };
  return { texto: `Abierto a las ${h}, fuera del horario ${horaLaPaz(d.inicio_horario)} a ${horaLaPaz(d.fin_horario)}`, fuera: true };
}

// ---------------------------------------------------------------------------
// Humedad
// ---------------------------------------------------------------------------

export interface EtapaHumedad {
  id: string; nombre: string;
  humedad_entrada?: boolean | null; humedad_salida?: boolean | null;
  humedad_min?: number | null; humedad_max?: number | null;
}
export type PuntoHumedad = 'entrada' | 'salida';
export interface Punto { punto: PuntoHumedad; etapa: EtapaHumedad; titulo: string; material: string; min: number; max: number }

/** Rango esperado si la etapa no tiene uno cargado (Catálogos → Planta → Etapas): entrada 9 a 14 %, salida 5 a 10 %. */
export const RANGO_HUMEDAD_DEFECTO: Record<PuntoHumedad, { min: number; max: number }> = {
  entrada: { min: 9, max: 14 },
  salida: { min: 5, max: 10 },
};

/**
 * Los dos botones de humedad: cada uno va a la etapa que el balance usa para ese punto (humedad_entrada / humedad_salida).
 * En una línea estimada (harina) se llaman «Entrada a extrusora» (grano molido) y «Salida de extrusora» (harina).
 * Sin etapas marcadas no hay puntos: se elige la etapa a mano.
 */
export function puntosHumedad(etapas: EtapaHumedad[], harina: boolean): Punto[] {
  const entrada = etapas.find((e) => e.humedad_entrada);
  const salida = [...etapas].reverse().find((e) => e.humedad_salida);
  const out: Punto[] = [];
  const rango = (e: EtapaHumedad, p: PuntoHumedad) => ({
    min: e.humedad_min != null ? Number(e.humedad_min) : RANGO_HUMEDAD_DEFECTO[p].min,
    max: e.humedad_max != null ? Number(e.humedad_max) : RANGO_HUMEDAD_DEFECTO[p].max,
  });
  if (entrada) out.push({ punto: 'entrada', etapa: entrada, titulo: harina ? 'Entrada a extrusora' : `Entrada · ${entrada.nombre}`,
    material: harina ? 'grano molido' : 'materia prima', ...rango(entrada, 'entrada') });
  if (salida) out.push({ punto: 'salida', etapa: salida, titulo: harina ? 'Salida de extrusora' : `Salida · ${salida.nombre}`,
    material: harina ? 'harina' : 'producto', ...rango(salida, 'salida') });
  return out;
}

/** Aviso (no bloquea) si la humedad sale del rango esperado del punto. */
export function avisoRangoHumedad(valor: number | null | undefined, p: Pick<Punto, 'min' | 'max' | 'material'> | null | undefined): string | null {
  if (valor == null || !p || Number.isNaN(valor)) return null;
  if (valor >= p.min && valor <= p.max) return null;
  return `${nf(valor, 1)} % está fuera del rango esperado para ${p.material} (${nf(p.min, 1)} a ${nf(p.max, 1)} %). Revise la medición; puede registrarla igual.`;
}

// ---------------------------------------------------------------------------
// Motivos por línea y por uso
// ---------------------------------------------------------------------------

/** ¿El motivo vale para la línea? (motivos_planta.lineas vacío = todas las líneas) */
export const motivoDeLinea = (m: { lineas?: string[] | null }, lineaId: string) => !m.lineas || m.lineas.length === 0 || m.lineas.includes(lineaId);

/** Los motivos más usados van como botones (hasta `n`); el resto, en una lista. Sin uso, sigue el orden del catálogo. */
export function motivosPorUso<T extends { id: string }>(motivos: T[], usos: Record<string, number>, n = 5): { frecuentes: T[]; resto: T[] } {
  const orden = new Map(motivos.map((m, i) => [m.id, i]));
  const conUso = motivos.filter((m) => (usos[m.id] ?? 0) > 0)
    .sort((a, b) => (usos[b.id] ?? 0) - (usos[a.id] ?? 0) || orden.get(a.id)! - orden.get(b.id)!);
  const frecuentes = (conUso.length ? [...conUso, ...motivos.filter((m) => !(usos[m.id] ?? 0))] : motivos).slice(0, n);
  const ids = new Set(frecuentes.map((m) => m.id));
  return { frecuentes, resto: motivos.filter((m) => !ids.has(m.id)) };
}

/** Grupo de la merma (sale del motivo): pérdida, aprovechado o reproceso. */
export type GrupoMerma = 'descarte' | 'aprovechado' | 'reproceso';

/** Texto corto de a dónde va la merma (diseño «Formularios»). */
export function destinoCorto(grupo: GrupoMerma, silo: string | null | undefined): string {
  if (grupo === 'reproceso') return 'Se reprocesa: no es pérdida';
  if (grupo === 'aprovechado') return silo ? `Se aprovecha en ${silo}` : 'Se aprovecha';
  return silo ? `Cuenta como pérdida · entra a ${silo}` : 'Cuenta como pérdida · no entra a silo';
}

// ---------------------------------------------------------------------------
// Paradas antes de la apertura
// ---------------------------------------------------------------------------

/** Instante (ms) de la hora «HH:MM» de La Paz más reciente que no pasa de ahora (+1 min). */
export function instanteHora(hhmm: string, ahoraMs: number): number | null {
  const m = /^(\d{1,2}):(\d{2})$/.exec(hhmm);
  if (!m) return null;
  const min = Number(m[1]) * 60 + Number(m[2]);
  const local = ahoraMs + OFFSET_MS;
  const base = Math.floor(local / DIA_MS) * DIA_MS + min * 60_000 - OFFSET_MS;
  return base > ahoraMs + 60_000 ? base - DIA_MS : base;
}

export interface AvisoParada { estado: 'ok' | 'recorta' | 'rechaza'; texto: string | null; minutos: number | null }

/**
 * Parada contra la apertura del turno: si empieza antes, se cuenta desde la apertura (la base la recorta);
 * si también termina antes, no es de este turno (la base la rechaza). Igual que el control «paradas_desde_apertura».
 */
export function avisoParadaApertura(inicio: string, fin: string, desdeIso: string | null | undefined, ahoraMs: number): AvisoParada {
  const i = instanteHora(inicio, ahoraMs);
  if (i == null || !desdeIso) return { estado: 'ok', texto: null, minutos: null };
  let f = fin ? instanteHora(fin, ahoraMs) : null;
  if (f != null && f < i) f += DIA_MS;
  if (f != null && f > ahoraMs + 60_000) f -= DIA_MS;
  const desde = Math.floor(Date.parse(desdeIso) / 60_000) * 60_000;
  const minutos = (a: number, b: number) => Math.max(0, Math.round((b - a) / 60_000));
  if (i >= desde) return { estado: 'ok', texto: null, minutos: f != null ? minutos(i, f) : null };
  const apertura = horaLaPaz(desdeIso);
  if (f != null && f <= desde) {
    return { estado: 'rechaza', minutos: null,
      texto: `Esa parada terminó antes de que se abriera el turno (${apertura}): no corresponde a este turno.` };
  }
  return { estado: 'recorta', minutos: f != null ? minutos(desde, f) : null,
    texto: `Empieza antes de la apertura (${apertura}): se cuenta desde las ${apertura}${f != null ? `, ${minutos(desde, f)} min dentro del turno` : ''}.` };
}

// ---------------------------------------------------------------------------
// Cierre: estimado y energía en vivo
// ---------------------------------------------------------------------------

export interface ExtrusoraVivo { capacidad_kg_h: number; marcha_h: number; potencia_kw?: number | null }

/** Harina estimada al silo: Σ horas de marcha × capacidad × factor de la línea. */
export const estimadoVivo = (ext: ExtrusoraVivo[], factor: number) =>
  Math.round(ext.reduce((s, e) => s + Math.max(0, e.marcha_h) * Number(e.capacidad_kg_h) * Number(factor), 0) * 10) / 10;

/** Energía: Σ potencia × horas de marcha × factor de carga. */
export const energiaVivo = (ext: ExtrusoraVivo[], factorCarga: number) =>
  Math.round(ext.reduce((s, e) => s + Math.max(0, e.marcha_h) * Number(e.potencia_kw ?? 0) * Number(factorCarga), 0));

// ---------------------------------------------------------------------------
// Aviso completo de lo registrado
// ---------------------------------------------------------------------------

export interface DatosAviso {
  tipo: string; kg?: number | null; valor?: number | null; minutos?: number | null; clase?: string | null;
  motivo?: string | null; etapa?: string | null; equipo?: string | null; silo?: string | null; lote?: string | null;
  linea?: string | null; destino?: string | null;
  /** Parada: horas registradas (ya recortadas por la base) y la hora pedida, si era antes de la apertura. */
  inicio?: string | null; fin?: string | null; inicioPedido?: string | null;
  /** Humedad: punto y material. */
  punto?: string | null;
}

/** «Merma de 40 kg (Barrido sucio) registrada en DES-01, lote DS-261213-01.» */
export function avisoRegistro(d: DatosAviso): string {
  const entre = (xs: (string | null | undefined)[]) => { const v = xs.filter(Boolean); return v.length ? ` (${v.join(', ')})` : ''; };
  const donde = d.silo ? ` en ${d.silo}${d.lote ? `, lote ${d.lote}` : ''}` : d.lote ? `, lote ${d.lote}` : '';
  switch (d.tipo) {
    case 'merma': {
      const extra = d.destino === 'reproceso' ? ': se reprocesa, no es pérdida' : '';
      return `Merma de ${kg(Number(d.kg))}${entre([d.motivo, d.etapa])} registrada${donde}${d.linea && !d.silo ? ` en ${d.linea}` : ''}${extra}.`;
    }
    case 'parada': {
      const cuando = d.fin ? `de ${d.inicio} a ${d.fin}` : `desde las ${d.inicio}`;
      const base = `Parada ${cuando}${entre([d.minutos != null && d.fin ? `${d.minutos} min` : null, d.motivo, d.equipo])} registrada${d.linea ? ` en ${d.linea}` : ''}`;
      const recorte = d.inicioPedido && d.inicioPedido !== d.inicio ? ` Empezaba a las ${d.inicioPedido}, antes de la apertura: se cuenta desde las ${d.inicio}.` : '';
      return `${base}${d.fin ? '.' : ': la línea queda parada hasta que la termine.'}${recorte}`;
    }
    case 'humedad':
      return `Humedad de ${nf(Number(d.valor), 1)} %${entre([d.punto, d.etapa])} registrada${d.linea ? ` en ${d.linea}` : ''}.`;
    case 'consumo':
      return `${d.clase === 'aditivo' ? 'Aditivo' : 'Consumo'} de ${kg(Number(d.kg))} registrado${d.silo ? ` del silo ${d.silo}` : ''}${d.lote ? `, lote ${d.lote}` : ''}.`;
    case 'energia':
      return `Lectura de energía de ${nf(Number(d.valor), 1)} kWh registrada${d.equipo ? ` (${d.equipo})` : ''}.`;
    case 'nota':
      return `Nota registrada${d.linea ? ` en ${d.linea}` : ''}.`;
    default:
      return 'Registrado.';
  }
}
