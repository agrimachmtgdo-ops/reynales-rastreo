import type { Etapa } from '@reynales/shared';

export interface Opcion {
  id: string;
  nombre: string;
}

export interface AsignacionEnVivo {
  id: string;
  mision_id: string;
  etapa: Etapa;
  /** M3b: para «Cambiar chofer o pasar la carga» (la ficha de la misión). */
  conductor_id?: string | null;
  vehiculo_id?: string | null;
  transportista_id?: string | null;
  ultima_lat: number | null;
  ultima_lon: number | null;
  ultima_velocidad_kmh: number | null;
  ultima_senal: string | null;
  toneladas_cargadas: number | null;
  /** Tramo del viaje (1 = desde fábrica; 2 y 3 = después de un transbordo). */
  tramo?: number;
  /** Toneladas declaradas en el transbordo (tramos 2 y 3; el peso de balanza es solo el de fábrica). */
  toneladas_declaradas?: number | null;
  /** N.º de precinto (obligatorio después de un transbordo). */
  precinto?: string | null;
  /** Suma de kg de los lotes del camión (null = sin lotes registrados). */
  kg_lotes?: number | null;
  emergencia_en: string | null;
  emergencia_motivo: string | null;
  /** Desde cuándo el camión no se mueve más de 300 m (lo calcula la base de datos). */
  detenido_desde?: string | null;
  /** Desde cuándo está fuera del corredor de su ruta (alerta de desvío). */
  desvio_desde?: string | null;
  mision: { codigo: string; cliente: { razon_social: string } | null; destino: { nombre: string } | null } | null;
  conductor: { id?: string; nombre: string; telefono?: string | null } | null;
  vehiculo: { placa: string } | null;
  /** Último estado del teléfono del chofer (app 0.2.0 o posterior). */
  tel_version?: string | null;
  tel_bateria?: number | null;
  tel_cargando?: boolean | null;
  tel_gps?: boolean | null;
  tel_permiso?: boolean | null;
  tel_estado_en?: string | null;
  /** Último envío: cuántos puntos llegaron y desde qué hora (si son muchos y viejos, estuvo sin cobertura). */
  tel_lote_puntos?: number | null;
  tel_lote_desde?: string | null;
  /** Puntos que el teléfono tenía sin enviar, ahorro de batería activo y conexión a internet (app E2). */
  tel_pendientes?: number | null;
  tel_ahorro?: boolean | null;
  tel_datos?: boolean | null;
  transportista?: { razon_social: string; telefono?: string | null } | null;
  /** Último aviso de demora del chofer (app 0.2.x, entrega A2) y hasta cuándo pausa la alerta de «Detenido». */
  demora_motivo?: string | null;
  demora_desde?: string | null;
  demora_hasta?: string | null;
  /** Bloqueo de ruta registrado por despacho en el que está detenido (M3c): sus alarmas quedan en pausa. */
  bloqueo_id?: string | null;
}

/** Motivos de «Avisar demora» en la app del chofer. */
export const MOTIVO_DEMORA: Record<string, string> = {
  bloqueo: 'Bloqueo de ruta',
  control: 'Control de policía o aduana',
  falla: 'Falla del camión',
  clima: 'Lluvia, nieve o camino cerrado',
  otro: 'Otro motivo',
};
export const textoDemora = (motivo: string | null | undefined) => MOTIVO_DEMORA[motivo ?? ''] ?? 'Demora';

type ConDemora = { detenido_desde?: string | null; demora_desde?: string | null; demora_hasta?: string | null };

/**
 * ¿El chofer avisó una demora que todavía pausa la alerta de «Detenido»? Solo vale para la
 * parada en la que avisó: si el camión se movió más de 300 m después, la pausa termina sola.
 */
export function demoraActiva(a: ConDemora, ahora = Date.now()): boolean {
  if (!a.demora_hasta || !a.demora_desde || Date.parse(a.demora_hasta) <= ahora) return false;
  return !a.detenido_desde || Date.parse(a.demora_desde) >= Date.parse(a.detenido_desde);
}

/** Batería con la que se avisa al chofer y se marca en amarillo (decisión de Ronald, 2026-12-03). */
export const BATERIA_BAJA = 30;
/** Batería con la que el teléfono probablemente se apague (rojo). */
export const BATERIA_CRITICA = 15;

type EstadoTelefono = Pick<AsignacionEnVivo, 'tel_version' | 'tel_bateria' | 'tel_cargando' | 'tel_gps' | 'tel_permiso' | 'tel_estado_en'
  | 'tel_lote_puntos' | 'tel_lote_desde' | 'tel_ahorro' | 'tel_datos'>;

/** Minutos sin cobertura que reveló el último envío (puntos guardados que llegaron juntos), o null. */
export function atrasoUltimoEnvio(a: Pick<AsignacionEnVivo, 'tel_estado_en' | 'tel_lote_puntos' | 'tel_lote_desde'>): { puntos: number; minutos: number; desde: string } | null {
  if (!a.tel_estado_en || !a.tel_lote_desde || !a.tel_lote_puntos || a.tel_lote_puntos < 5) return null;
  const minutos = Math.round((Date.parse(a.tel_estado_en) - Date.parse(a.tel_lote_desde)) / 60000);
  return minutos >= 20 ? { puntos: a.tel_lote_puntos, minutos, desde: a.tel_lote_desde } : null;
}

/** Color de la batería: verde (30 % o más, o cargando), amarillo (15 a 29 %), rojo (menos de 15 %). */
export function nivelBateria(a: Pick<AsignacionEnVivo, 'tel_bateria' | 'tel_cargando'>): 'ok' | 'baja' | 'critica' | null {
  if (a.tel_bateria == null) return null;
  if (a.tel_cargando || a.tel_bateria >= BATERIA_BAJA) return 'ok';
  return a.tel_bateria >= BATERIA_CRITICA ? 'baja' : 'critica';
}

/**
 * Explica por qué un camión puede estar sin señal, con el último estado que envió el teléfono.
 * null si el teléfono nunca lo envió (app anterior a 0.2.0).
 */
export function diagnosticoTelefono(a: EstadoTelefono): { texto: string; grave: boolean } | null {
  if (!a.tel_estado_en) return null;
  if (a.tel_gps === false) return { texto: 'El chofer tenía el GPS apagado', grave: true };
  if (a.tel_permiso === false) return { texto: 'La app no tenía permiso de ubicación', grave: true };
  if (a.tel_bateria != null && a.tel_bateria < BATERIA_BAJA && !a.tel_cargando) {
    return { texto: `Causa probable: el teléfono se apagó (batería ${a.tel_bateria} % sin cargar)${a.tel_ahorro ? ' o Android cerró la app por ahorro de batería' : ''}`, grave: true };
  }
  if (a.tel_ahorro) return { texto: 'Causa probable: Android cerró la app por el ahorro de batería', grave: true };
  if (a.tel_datos === false) return { texto: 'El teléfono no tenía datos móviles en el último contacto', grave: true };
  const atraso = atrasoUltimoEnvio(a);
  if (atraso) {
    return { texto: `Causa probable: zona sin cobertura. En el último contacto llegaron ${atraso.puntos} puntos guardados de ${duracion(atraso.minutos)} sin señal; la app sigue registrando`, grave: false };
  }
  return { texto: 'Causa probable: zona sin cobertura. En el último contacto la app tenía GPS, permiso y batería en orden; enviará al recuperar señal', grave: false };
}

/** Solo la hora (24 h, hora de La Paz): «09:37». */
export function soloHora(iso: string | null, zona = 'America/La_Paz'): string {
  if (!iso) return 'nunca';
  return new Intl.DateTimeFormat('es-BO', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23', timeZone: zona }).format(new Date(iso));
}

/** Último contacto del teléfono: el más reciente entre el último punto GPS y el último envío. */
export function ultimoContacto(a: Pick<AsignacionEnVivo, 'ultima_senal' | 'tel_estado_en'>): string | null {
  const { ultima_senal: g, tel_estado_en: t } = a;
  if (!g || !t) return g ?? t ?? null;
  return Date.parse(t) > Date.parse(g) ? t : g;
}

/** Minutos para el aviso amarillo y la alerta roja sin contacto (configurables). */
export interface MinutosSinContacto { aviso: number; alerta: number }
export const MINUTOS_SIN_CONTACTO: MinutosSinContacto = { aviso: 120, alerta: 240 };

/**
 * Nivel de un camión «Sin señal» según el tiempo sin contacto del teléfono:
 * sin_senal (gris, esperar) · sin_contacto (amarillo, escribir) · llamar (rojo, llamar al chofer o al transportista).
 */
export function nivelSinContacto(
  a: Pick<AsignacionEnVivo, 'ultima_senal' | 'tel_estado_en'>,
  ahora = Date.now(),
  minutos: MinutosSinContacto = MINUTOS_SIN_CONTACTO,
): { nivel: 'sin_senal' | 'sin_contacto' | 'llamar'; minutos: number | null } {
  const min = minutosSinSenal(ultimoContacto(a), ahora);
  if (min === null || min >= minutos.alerta) return { nivel: 'llamar', minutos: min };
  if (min >= minutos.aviso) return { nivel: 'sin_contacto', minutos: min };
  return { nivel: 'sin_senal', minutos: min };
}

/** «App 0.2.0 · batería 54 %» para la ficha del camión. */
export function textoTelefono(a: Pick<AsignacionEnVivo, 'tel_version' | 'tel_bateria' | 'tel_cargando' | 'tel_estado_en'>): string {
  if (!a.tel_estado_en) return 'app anterior a 0.2.0 (sin estado del teléfono)';
  const partes = [`app ${a.tel_version ?? '?'}`];
  if (a.tel_bateria != null) partes.push(`batería ${a.tel_bateria} %${a.tel_cargando ? ' (cargando)' : ''}`);
  return partes.join(' · ');
}

/** Diferencia máxima entre lo declarado en un transbordo y lo pesado en fábrica (0,5 %). */
export const TOLERANCIA_PESO = 0.005;

/** Tramo en curso: el mayor tramo con algún camión que ya cargó (1 si ninguno). */
export function tramoActivo(asignaciones: { etapa: Etapa; tramo?: number }[]): number {
  const enViaje = asignaciones.filter((a) => a.etapa !== 'programado' && a.etapa !== 'cancelado').map((a) => a.tramo ?? 1);
  return Math.max(1, ...enViaje);
}

/** La carga está entre dos tramos: el tramo en curso ya entregó todo y el siguiente aún no sale. */
export function enTransbordo(asignaciones: { etapa: Etapa; tramo?: number }[], ultimoTramo: number): boolean {
  if (ultimoTramo <= 1) return false;
  const activo = tramoActivo(asignaciones);
  if (activo >= ultimoTramo) return false;
  const delTramo = asignaciones.filter((a) => (a.tramo ?? 1) === activo && a.etapa !== 'cancelado');
  return delTramo.length > 0 && delTramo.every((a) => a.etapa === 'entregado');
}

/** Motivos del botón de emergencia de la app del chofer. */
export const MOTIVO_EMERGENCIA: Record<string, string> = {
  accidente: 'Accidente',
  robo: 'Robo o asalto',
  mecanica: 'Falla mecánica',
  salud: 'Problema de salud',
  otro: 'Otra emergencia',
};
export const textoEmergencia = (motivo: string | null | undefined) => MOTIVO_EMERGENCIA[motivo ?? ''] ?? 'Emergencia';

/** Minutos desde la última señal (null si nunca envió). */
export function minutosSinSenal(ultimaSenal: string | null, ahora = Date.now()): number | null {
  if (!ultimaSenal) return null;
  return Math.floor((ahora - new Date(ultimaSenal).getTime()) / 60000);
}

/**
 * Prioridad para ordenar el tablero "por necesidad de acción":
 * -1 = emergencia activa, 0 = sin señal hace más de 30 min en viaje, 1 = nunca envió, 2 = en frontera, 3 = normal, 4 = programado.
 */
export function prioridad(
  a: Pick<AsignacionEnVivo, 'etapa' | 'ultima_senal' | 'detenido_desde'> & { emergencia_en?: string | null; tel_estado_en?: string | null },
  ahora = Date.now(),
  minDetenido = MINUTOS_DETENIDO,
): number {
  if (a.emergencia_en) return -1;
  const min = minutosSinSenal(a.ultima_senal, ahora);
  if (a.etapa === 'programado') return 4;
  // Sin señal: primero el que lleva más tiempo sin contacto del teléfono (llamar antes que esperar).
  if (min !== null && min > 30) return -Math.min(0.999, (minutosSinSenal(ultimoContacto(a), ahora) ?? 0) / 100000);
  if (estaDetenido(a, ahora, minDetenido)) return 0;
  if (min === null) return 1;
  if (a.etapa === 'en_frontera') return 2;
  return 3;
}

export function formatoHora(iso: string | null, zona = 'America/La_Paz'): string {
  if (!iso) return '—';
  return new Intl.DateTimeFormat('es-BO', {
    dateStyle: 'short',
    timeStyle: 'short',
    timeZone: zona,
  }).format(new Date(iso));
}

/** "hace 12 min", "hace 3 h" o "nunca". La hora exacta va en el title del elemento. */
export function haceCuanto(iso: string | null, ahora = Date.now()): string {
  const min = minutosSinSenal(iso, ahora);
  if (min === null) return 'nunca';
  if (min < 1) return 'hace menos de 1 min';
  if (min < 60) return `hace ${min} min`;
  const h = Math.floor(min / 60);
  if (h < 48) return `hace ${h} h`;
  return `hace ${Math.floor(h / 24)} días`;
}

/** Duración legible: «45 min», «6 h 12 min», «3 días». */
export function duracion(min: number | null): string {
  if (min === null) return '—';
  if (min < 60) return `${min} min`;
  const h = Math.floor(min / 60);
  if (h >= 48) return `${Math.floor(h / 24)} días`;
  const m = min % 60;
  return m === 0 ? `${h} h` : `${h} h ${m} min`;
}

/** Grupos del resumen del tablero. */
export type Grupo = 'todos' | 'en_ruta' | 'en_frontera' | 'detenido' | 'sin_senal' | 'programado';

/** Minutos sin moverse para considerar «Detenido» si no hay otra configuración. */
export const MINUTOS_DETENIDO = 30;

/** Minutos que lleva sin moverse más de 300 m (null si no aplica). */
export function minutosDetenido(a: Pick<AsignacionEnVivo, 'detenido_desde'>, ahora = Date.now()): number | null {
  return minutosSinSenal(a.detenido_desde ?? null, ahora);
}

/** En ruta (o ya en Perú), con señal reciente, sin moverse más de 300 m durante «minDetenido» minutos y sin demora avisada vigente. */
export function estaDetenido(
  a: Pick<AsignacionEnVivo, 'etapa' | 'ultima_senal' | 'detenido_desde'> & ConDemora,
  ahora = Date.now(),
  minDetenido = MINUTOS_DETENIDO,
): boolean {
  if (a.etapa !== 'en_ruta' && a.etapa !== 'cruzo_frontera') return false;
  const senal = minutosSinSenal(a.ultima_senal, ahora);
  if (senal === null || senal > 30) return false; // sin señal: es otra alerta
  const quieto = minutosDetenido(a, ahora);
  // Un aviso de demora del chofer pausa esta alerta (2 h, renovable una vez); nunca las de desvío, sin señal o emergencia.
  return quieto !== null && quieto >= minDetenido && !demoraActiva(a, ahora);
}

export function grupoDe(
  a: Pick<AsignacionEnVivo, 'etapa' | 'ultima_senal' | 'detenido_desde'>,
  ahora = Date.now(),
  minDetenido = MINUTOS_DETENIDO,
): Exclude<Grupo, 'todos'> {
  if (a.etapa === 'programado') return 'programado';
  const min = minutosSinSenal(a.ultima_senal, ahora);
  if (min === null || min > 30) return 'sin_senal';
  if (estaDetenido(a, ahora, minDetenido)) return 'detenido';
  if (a.etapa === 'en_frontera') return 'en_frontera';
  return 'en_ruta';
}

/**
 * Lleva un teléfono a formato internacional E.164 (+591 Bolivia, +51 Perú; otros países como +56 Chile con su código), o null si no se
 * puede deducir con certeza. Mismas reglas que la función normalizar_telefono de la base de datos.
 */
export function normalizarTelefono(telefono: string | null | undefined): string | null {
  let t = (telefono ?? '').replace(/[^0-9+]/g, '');
  if (!t) return null;
  if (t.startsWith('00')) t = `+${t.slice(2)}`;
  const d = t.replace(/\+/g, '');
  if (t.startsWith('+')) {
    if (d.startsWith('591')) return /^591[2-7]\d{7}$/.test(d) ? `+${d}` : null;
    if (d.startsWith('51')) return /^51[1-9]\d{7,8}$/.test(d) ? `+${d}` : null;
    return /^[1-9]\d{7,14}$/.test(d) ? `+${d}` : null;
  }
  if (/^[67]\d{7}$/.test(d)) return `+591${d}`;
  if (/^9\d{8}$/.test(d)) return `+51${d}`;
  if (/^591[67]\d{7}$/.test(d)) return `+${d}`;
  if (/^519\d{8}$/.test(d)) return `+${d}`;
  return null;
}

export const MENSAJE_TELEFONO =
  'Escriba el número con código de país, por ejemplo +59171234567 (Bolivia) o +51987654321 (Perú); para Chile, +56 y el número.';

/** Enlace de WhatsApp a un número. Null si el número no tiene (ni se puede deducir) el código de país. */
export function enlaceWhatsApp(telefono: string | null | undefined, texto?: string): string | null {
  const numero = normalizarTelefono(telefono);
  if (!numero) return null;
  return `https://wa.me/${numero.slice(1)}${texto ? `?text=${encodeURIComponent(texto)}` : ''}`;
}

// ---- Distancias y llegada estimada (detalle de misión) ----

/** Velocidad promedio de un camión cargado en carretera, con paradas cortas (km/h). Aproximada. */
export const VELOCIDAD_PROMEDIO_KMH = 45;
/** La carretera es más larga que la línea recta: corrección aproximada. */
export const FACTOR_CARRETERA = 1.25;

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
