import { horaLaPaz } from './turnoPlanta.ts';

/**
 * INDREY IoT · paso 3 (Gerencia, 30-dic-2026): lo que midió el ESP32 de una extrusora en el turno (iot_medicion_turno).
 * Solo llega para extrusoras con el dispositivo puesto en servicio durante todo el turno.
 */
export interface MedicionTurno {
  equipo_id: string;
  nombre: string;
  dispositivo: string;
  marcha_h: number;
  senal_pct: number;
  arranque: string | null;
  parada: string | null;
  kwh: number | null;
  /** Señal en al menos el 95 % del turno: entonces mandan sus horas y sus kWh. */
  completa: boolean;
}

/** Lo que el ESP32 aporta a la fila de horas del cierre. Sin medición completa, solo el porcentaje de señal. */
export function medidoParaCierre(m: MedicionTurno | undefined):
  | { medido: { horas: number; kwh: number | null; dispositivo: string }; horas: number; arranque?: string; parada?: string }
  | { senalPct: number; dispositivo: string }
  | null {
  if (!m) return null;
  if (!m.completa) return { senalPct: Number(m.senal_pct), dispositivo: m.dispositivo };
  const horas = Number(m.marcha_h);
  const reloj = m.arranque && m.parada ? { arranque: horaLaPaz(m.arranque), parada: horaLaPaz(m.parada) } : {};
  return { medido: { horas, kwh: m.kwh != null ? Number(m.kwh) : null, dispositivo: m.dispositivo }, horas, ...reloj };
}
