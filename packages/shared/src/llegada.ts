/**
 * C6 · Hora estimada de llegada, la misma en el panel (ficha de la misión, tablero en vivo, lista de
 * misiones, transbordo) y en la app del chofer. Antes vivía en apps/despacho/src/lib/tipos.ts; se movió
 * aquí sin cambiar el cálculo (pruebas en apps/despacho/pruebas/llegadaCompartida.test.ts).
 *
 * Este archivo no importa nada: así lo usan tal cual Next, Expo y las pruebas con `node --test`.
 */

/** Velocidad promedio de referencia para estimar la llegada (km/h, carretera con camión cargado). */
export const VELOCIDAD_PROMEDIO_KMH = 45;
/** La carretera es más larga que la línea recta: corrección aproximada. */
export const FACTOR_CARRETERA = 1.25;
/** Una señal más vieja que esto no sirve para estimar: se muestra «Sin estimación» (igual que «Sin señal» del tablero). */
export const SENAL_RECIENTE_MIN = 30;

/** Distancia en km entre dos puntos [lat, lon] (fórmula del haversine). */
export function distanciaKm(a: [number, number], b: [number, number]): number {
  const rad = Math.PI / 180;
  const dLat = (b[0] - a[0]) * rad;
  const dLon = (b[1] - a[1]) * rad;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a[0] * rad) * Math.cos(b[0] * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.sqrt(h));
}

/** Kilómetros recorridos sumando el recorrido GPS (ya simplificado). */
export function kmRecorridos(puntos: [number, number][]): number {
  let total = 0;
  for (let i = 1; i < puntos.length; i++) total += distanciaKm(puntos[i - 1]!, puntos[i]!);
  return total;
}

/** Km restantes por carretera (aprox.) y hora estimada de llegada desde la última posición. */
export function estimarLlegada(
  posicion: [number, number] | null,
  destino: [number, number] | null,
  desde: string | null,
): { kmRestantes: number; llegada: string } | null {
  if (!posicion || !destino || !desde) return null;
  const kmRestantes = distanciaKm(posicion, destino) * FACTOR_CARRETERA;
  const horas = kmRestantes / VELOCIDAD_PROMEDIO_KMH;
  const base = new Date(desde).getTime();
  return { kmRestantes, llegada: new Date(base + horas * 3600_000).toISOString() };
}

/**
 * Entrega 6: velocidad real de los viajes anteriores al mismo destino y espera habitual en
 * frontera (public.parametros_eta). Con menos de 3 viajes se usan velocidades fijas.
 */
export interface ParametrosEta {
  base: 'viajes' | 'fijo';
  viajes: number;
  vel_rapida: number;
  vel_lenta: number;
  frontera_viajes: number;
  frontera_p50_min: number | null;
  frontera_p80_min: number | null;
}
export const ETA_FIJA: ParametrosEta = {
  base: 'fijo', viajes: 0, vel_rapida: 55, vel_lenta: 35, frontera_viajes: 0, frontera_p50_min: null, frontera_p80_min: null,
};

/**
 * Rango de llegada desde la última señal: km por carretera a la velocidad rápida y a la lenta,
 * más la espera en frontera si el camión aún no cruzó («antes»: mediana a 80 %; «en_frontera»: 0 a 80 %).
 * conFrontera es false si faltaba sumar la frontera y no hay viajes para estimarla.
 */
export function rangoEta(
  kmRestantes: number, desde: string, p: ParametrosEta, frontera: 'antes' | 'en_frontera' | null,
): { desde: string; hasta: string; conFrontera: boolean } {
  const base = new Date(desde).getTime();
  const hayFrontera = frontera !== null && p.frontera_p50_min !== null && p.frontera_p80_min !== null;
  const extraMin = hayFrontera ? (frontera === 'antes' ? p.frontera_p50_min! : 0) : 0;
  const extraMax = hayFrontera ? p.frontera_p80_min! : 0;
  return {
    desde: new Date(base + (kmRestantes / p.vel_rapida + extraMin / 60) * 3600_000).toISOString(),
    hasta: new Date(base + (kmRestantes / p.vel_lenta + extraMax / 60) * 3600_000).toISOString(),
    conFrontera: frontera === null || hayFrontera,
  };
}

/** Qué falta de frontera según la etapa (null si no cruza o ya cruzó). */
export function fronteraPendiente(pais: string | null | undefined, etapa: string): 'antes' | 'en_frontera' | null {
  if (!pais || pais === 'BO') return null;
  if (etapa === 'cargado' || etapa === 'en_ruta') return 'antes';
  return etapa === 'en_frontera' ? 'en_frontera' : null;
}

/** Hora estimada de llegada con los km que faltan por la ruta aprobada (M2). */
export function llegadaPorRuta(kmRestantes: number, desde: string | null): { kmRestantes: number; llegada: string } | null {
  if (!desde) return null;
  const horas = kmRestantes / VELOCIDAD_PROMEDIO_KMH;
  return { kmRestantes, llegada: new Date(new Date(desde).getTime() + horas * 3600_000).toISOString() };
}

/** Etapas en que el camión va de viaje (hay llegada que estimar). */
export const ETAPAS_EN_VIAJE = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'] as const;

/** Lo que hace falta para estimar la llegada de un camión (todo viene de datos que cada pantalla ya tiene). */
export interface DatosLlegada {
  etapa: string;
  /** El camión termina en el transbordo (tramo intermedio), no en el destino final. */
  intermedio: boolean;
  posicion: [number, number] | null;
  destino: [number, number] | null;
  ultimaSenal: string | null;
  /** Km que faltan por la ruta aprobada (null o undefined si no hay ruta o no se pudo medir). */
  restanteKmRuta?: number | null;
  /**
   * Línea recta ×1,25 al destino ya calculada en la base (llegada_estimada_datos.linea_km). Se usa
   * cuando no hay posición: el operador de transbordo no recibe las coordenadas de otra transportista.
   */
  lineaKm?: number | null;
  destinoPais?: string | null;
  /** Velocidades del destino (public.parametros_eta); sin ellas, las fijas. */
  parametros?: ParametrosEta | null;
  /** Detenido en un bloqueo registrado por despacho. */
  bloqueado?: boolean;
}

export type Llegada =
  | { estado: 'sin_estimacion'; motivo: 'no_en_viaje' | 'sin_senal' | 'sin_datos' }
  | { estado: 'bloqueo'; kmRestantes: number; porRuta: boolean }
  | {
      estado: 'rango'; kmRestantes: number; porRuta: boolean; desde: string; hasta: string; conFrontera: boolean;
      parametros: ParametrosEta; frontera: 'antes' | 'en_frontera' | null;
    };

/**
 * El cálculo de la ficha de la misión (misiones/[id], antes líneas 740-790), en un solo lugar:
 * con ruta aprobada, los km que faltan por la ruta (también hasta el transbordo); sin ella, la línea recta ×1,25
 * al destino final (un tramo intermedio sin ruta no se estima, porque el lugar del transbordo varía). El rango
 * usa la velocidad real del destino y su frontera; hasta el transbordo, velocidades fijas y sin frontera.
 * C6: sin señal en los últimos 30 minutos, «Sin estimación».
 */
export function calcularLlegada(d: DatosLlegada, ahora = Date.now(), senalRecienteMin = SENAL_RECIENTE_MIN): Llegada {
  const enViaje = (ETAPAS_EN_VIAJE as readonly string[]).includes(d.etapa);
  if (!enViaje) return { estado: 'sin_estimacion', motivo: 'no_en_viaje' };
  if (!d.ultimaSenal) return { estado: 'sin_estimacion', motivo: 'sin_senal' };
  const t = new Date(d.ultimaSenal).getTime();
  if (!Number.isFinite(t) || ahora - t > senalRecienteMin * 60_000) return { estado: 'sin_estimacion', motivo: 'sin_senal' };
  const porRuta = d.restanteKmRuta !== null && d.restanteKmRuta !== undefined;
  const estimacion = porRuta
    ? llegadaPorRuta(d.restanteKmRuta!, d.ultimaSenal)
    : d.intermedio ? null
    : d.posicion ? estimarLlegada(d.posicion, d.destino, d.ultimaSenal)
    : d.lineaKm !== null && d.lineaKm !== undefined ? llegadaPorRuta(d.lineaKm, d.ultimaSenal) : null;
  if (!estimacion) return { estado: 'sin_estimacion', motivo: 'sin_datos' };
  if (d.bloqueado) return { estado: 'bloqueo', kmRestantes: estimacion.kmRestantes, porRuta };
  const parametros = d.intermedio ? ETA_FIJA : d.parametros ?? ETA_FIJA;
  const frontera = d.intermedio ? null : fronteraPendiente(d.destinoPais, d.etapa);
  const r = rangoEta(estimacion.kmRestantes, d.ultimaSenal, parametros, frontera);
  return { estado: 'rango', kmRestantes: estimacion.kmRestantes, porRuta, ...r, parametros, frontera };
}

/** El texto de la ficha: «entre HH:MM y HH:MM (sin contar la espera en frontera)», «en espera por bloqueo» o «Sin estimación». */
export function textoLlegada(l: Llegada, hora: (iso: string) => string): string {
  if (l.estado === 'sin_estimacion') return 'Sin estimación';
  if (l.estado === 'bloqueo') return 'en espera por bloqueo';
  return `entre ${hora(l.desde)} y ${hora(l.hasta)}${l.conFrontera ? '' : ' (sin contar la espera en frontera)'}`;
}

/** Explicación corta para el título (tooltip) o la ayuda: de dónde sale la estimación. */
export function detalleLlegada(l: Llegada): string {
  if (l.estado === 'sin_estimacion') {
    return l.motivo === 'sin_senal' ? `Sin señal del camión en los últimos ${SENAL_RECIENTE_MIN} minutos.`
      : l.motivo === 'sin_datos' ? 'Faltan datos para estimar (ruta aprobada, posición o destino).'
      : 'El camión no está de viaje.';
  }
  if (l.estado === 'bloqueo') return 'Se recalcula cuando el camión vuelva a moverse.';
  const p = l.parametros;
  return `${l.porRuta ? 'Km que faltan por la ruta aprobada' : 'Distancia en línea recta × 1,25'}, desde la última señal, entre ${p.vel_rapida} y ${p.vel_lenta} km/h${p.base === 'viajes' ? ` (velocidad real de ${p.viajes} viajes a este destino)` : ' (velocidad de referencia: aún no hay 3 viajes entregados a este destino)'}${l.frontera && l.conFrontera ? `; incluye la espera habitual en frontera (${p.frontera_viajes} viajes)` : ''}`;
}

/**
 * Varias estimaciones juntas (una misión con varios camiones): la más temprana «desde» y la más tardía
 * «hasta». Si alguno está en bloqueo y ninguno tiene rango, «en espera por bloqueo».
 */
export function juntarLlegadas(lista: Llegada[]): Llegada {
  const rangos = lista.filter((l): l is Extract<Llegada, { estado: 'rango' }> => l.estado === 'rango');
  if (rangos.length) {
    const desde = rangos.map((r) => r.desde).sort()[0]!;
    const hasta = rangos.map((r) => r.hasta).sort().at(-1)!;
    const base = rangos[0]!;
    return { ...base, desde, hasta, conFrontera: rangos.every((r) => r.conFrontera) };
  }
  const bloqueo = lista.find((l) => l.estado === 'bloqueo');
  if (bloqueo) return bloqueo;
  return lista.find((l) => l.estado === 'sin_estimacion' && l.motivo === 'sin_senal') ?? { estado: 'sin_estimacion', motivo: 'sin_datos' };
}

/** Un camión tal como lo devuelve public.llegada_estimada_datos (una sola consulta por pantalla). */
export interface CamionLlegada {
  asignacion_id: string;
  mision_id: string;
  etapa: string;
  tramo: number;
  intermedio: boolean;
  /** Posición exacta: null si quien consulta no es personal ni el chofer de ese camión (operador de transbordo). */
  lat: number | null;
  lon: number | null;
  ultima_senal: string | null;
  bloqueado: boolean;
  restante_km: number | null;
  /** Línea recta ×1,25 al destino final calculada en la base (null en tramo intermedio). */
  linea_km?: number | null;
  destino_id: string | null;
  destino_lat: number | null;
  destino_lon: number | null;
  destino_pais: string | null;
}
export interface DatosLlegadaConsulta {
  camiones: CamionLlegada[];
  /** Velocidades por destino final (public.parametros_eta). */
  eta: Record<string, ParametrosEta>;
}

/**
 * La llegada de un camión con los datos de la consulta. `vivo` reemplaza lo que la pantalla ya tiene
 * más fresco (posición y señal del tiempo real del tablero, km de rutas_en_curso…).
 */
export function llegadaDeCamion(
  c: CamionLlegada,
  eta: Record<string, ParametrosEta> | null | undefined,
  ahora = Date.now(),
  vivo: Partial<Pick<CamionLlegada, 'etapa' | 'lat' | 'lon' | 'ultima_senal' | 'bloqueado' | 'restante_km'>> = {},
): Llegada {
  const v = { ...c, ...vivo };
  return calcularLlegada({
    etapa: v.etapa,
    intermedio: c.intermedio,
    posicion: v.lat !== null && v.lon !== null ? [v.lat, v.lon] : null,
    destino: c.destino_lat !== null && c.destino_lon !== null ? [c.destino_lat, c.destino_lon] : null,
    ultimaSenal: v.ultima_senal,
    restanteKmRuta: v.restante_km,
    // Si la pantalla trae una posición en vivo, la línea recta de la base ya no vale.
    lineaKm: vivo.lat !== undefined || vivo.lon !== undefined ? null : c.linea_km ?? null,
    destinoPais: c.destino_pais,
    parametros: c.destino_id ? eta?.[c.destino_id] ?? null : null,
    bloqueado: v.bloqueado,
  }, ahora);
}

/**
 * App del chofer: la posición propia más reciente del teléfono (aunque no haya llegado al servidor
 * por falta de señal) reemplaza la de la consulta. Si es más nueva, los km por la ruta se descuentan
 * con lo recorrido en línea recta desde la posición del servidor (aproximado y a favor de no adelantar
 * la hora). Si el teléfono no tiene un punto más nuevo, se usa lo de la consulta tal cual.
 */
export function posicionEnVivo(
  c: CamionLlegada, propio: { t: number; lat: number; lon: number } | null,
): Partial<Pick<CamionLlegada, 'lat' | 'lon' | 'ultima_senal' | 'restante_km'>> {
  if (!propio) return {};
  const servidor = c.ultima_senal ? new Date(c.ultima_senal).getTime() : -Infinity;
  if (!(propio.t > servidor)) return {};
  const vivo: Partial<Pick<CamionLlegada, 'lat' | 'lon' | 'ultima_senal' | 'restante_km'>> = {
    lat: propio.lat, lon: propio.lon, ultima_senal: new Date(propio.t).toISOString(),
  };
  if (c.restante_km !== null && c.restante_km !== undefined) {
    const movido = c.lat !== null && c.lon !== null ? distanciaKm([c.lat, c.lon], [propio.lat, propio.lon]) : 0;
    vivo.restante_km = Math.max(0, Math.round((c.restante_km - movido) * 10) / 10);
  }
  return vivo;
}
