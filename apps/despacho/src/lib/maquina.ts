/**
 * INDREY IoT 2.0 · Vista de la extrusora (aprobado por Ronald el 19-dic-2026): la foto real de la extrusora con puntos
 * sobre cada parte. Cada dato dice de dónde viene y si es real, estimado, simulado, viejo o todavía no existe: nunca se
 * muestra un número inventado como medición.
 */
import { duracion, horas, HUECO_SENAL_S, numero, SIN_SENAL_S, TENSION_MIN_V, type EstadoMedidor, type FilaCentro } from './centroControl.ts';

/** Cómo es el dato que se muestra. */
export type EstadoDato = 'real' | 'estimado' | 'simulado' | 'desactualizado' | 'no-disponible' | 'error';

export const TEXTO_ESTADO_DATO: Record<EstadoDato, string> = {
  real: 'Real',
  estimado: 'Estimado',
  simulado: 'Simulado',
  desactualizado: 'Desactualizado',
  'no-disponible': 'No disponible',
  error: 'Error de comunicación',
};

/** Una medición dentro de un punto. */
export interface Medicion {
  nombre: string;
  valor: string;
  estado: EstadoDato;
  origen: string;
  /** ISO de la última actualización, si hay. */
  actualizado: string | null;
  nota?: string;
}

/** Un punto sobre la foto: x, y = la pieza; ex, ey = la etiqueta. En % del ancho y del alto de la imagen. */
export interface PuntoMaquina {
  clave: string;
  nombre: string;
  x: number; y: number; ex: number; ey: number;
  /** Lo que se lee en la etiqueta. */
  resumen: string;
  estado: EstadoDato;
  mediciones: Medicion[];
}

/** Posiciones sobre extrusora-indrey (1536 × 1024 px), medidas sobre la foto. */
export const GEOMETRIA: Record<string, { nombre: string; x: number; y: number; ex: number; ey: number }> = {
  motor: { nombre: 'Motor principal', x: 33, y: 56, ex: 2, ey: 18 },
  transmision: { nombre: 'Transmisión', x: 43, y: 31, ex: 34, ey: 7 },
  'motor-alimentador': { nombre: 'Motor del alimentador', x: 66, y: 12, ex: 98, ey: 7 },
  alimentador: { nombre: 'Alimentador', x: 57, y: 37, ex: 98, ey: 24 },
  cuerpo: { nombre: 'Cuerpo de extrusión', x: 71, y: 61, ex: 70, ey: 93 },
  descarga: { nombre: 'Descarga de producto', x: 93, y: 78, ex: 98, ey: 52 },
  general: { nombre: 'Extrusora', x: 22, y: 82, ex: 2, ey: 93 },
};

/**
 * Producción de la línea en el turno (auditoría del 20-dic, aprobada por Ronald «con envasado»): kg envasados que se
 * contaron en el turno (eventos «envasado» no estimados, sacos de 50 kg) ÷ horas transcurridas del horario del turno.
 * Es dato de la línea entera: con una sola extrusora con ESP32 no se puede repartir por máquina. Los «llenados»
 * estimados (horas × capacidad) no se usan: dan un número circular.
 */
export interface ProduccionTurno {
  turno: string;
  linea: string;
  kgEnvasado: number;
  sacos: number;
  /** Horas del horario del turno transcurridas hasta ahora (o hasta su fin). */
  horasTurno: number;
  inicio: string;
  fin: string;
}

/** kg/h de la línea; null sin envasado contado o con menos de 6 min de turno. */
export function kgPorHora(p: Pick<ProduccionTurno, 'kgEnvasado' | 'horasTurno'> | null): number | null {
  if (!p || !(p.kgEnvasado > 0) || !(p.horasTurno >= 0.1)) return null;
  return p.kgEnvasado / p.horasTurno;
}

/**
 * Ventana del horario de un turno en hora de La Paz (UTC−4): fecha + hora de inicio hasta la hora de fin, al día
 * siguiente si el fin es antes o igual al inicio. Horas «HH:MM» o «HH:MM:SS».
 */
export function ventanaTurno(fecha: string, horaInicio: string, horaFin: string): { inicioMs: number; finMs: number } {
  const ms = (h: string) => { const [hh = 0, mm = 0, ss = 0] = h.split(':').map(Number); return ((hh * 60 + mm) * 60 + ss) * 1000; };
  const base = Date.parse(`${fecha}T00:00:00Z`) + 4 * 3_600_000;
  const ini = base + ms(horaInicio);
  let fin = base + ms(horaFin);
  if (fin <= ini) fin += 24 * 3_600_000;
  return { inicioMs: ini, finMs: fin };
}

/** Lo que el analizador manda solo dentro del mensaje del ESP32 (firmware 1.6.0). Vacío si la tensión no es creíble. */
export interface LecturaAnalizador {
  captured_at: string | null;
  /** Estado que informa el firmware («ok», «sin_respuesta», «trama_invalida»…). */
  estado: string | null;
  frecuencia_hz: number | null;
  fases_a: [number | null, number | null, number | null] | null;
}

type FilaElectrica = Pick<FilaCentro, 'corriente_a' | 'tension_v' | 'potencia_actual_kw' | 'fp'> & { medidor?: EstadoMedidor };

const ORIGEN_ANALIZADOR = 'Analizador CHINT PD666-2S3 por Modbus RTU (ESP32)';

/**
 * Mediciones del motor principal con el analizador (auditoría del 21-dic, aprobada por Ronald): corriente, tensión,
 * potencia, FP, frecuencia y uso de la corriente de placa. Sin tensión creíble no se muestra ningún número.
 */
export function medicionesMotor(f: FilaElectrica | null, est: EstadoDato, act: string | null,
  extra: { analizador?: LecturaAnalizador | null; corrienteNominalA?: number | null } = {}): Medicion[] {
  const medidor = f?.medidor ?? 'sin-dato';
  if (!f || medidor !== 'ok') {
    const sinTension = medidor === 'sin-tension';
    const falla = extra.analizador?.estado && extra.analizador.estado !== 'ok' ? ` (${extra.analizador.estado.replace(/_/g, ' ')})` : '';
    return [{
      nombre: 'Lectura eléctrica',
      valor: !f ? '— sin ESP32' : sinTension ? '— medidor sin tensión' : `— sin lectura del analizador${falla}`,
      estado: sinTension ? 'error' : 'no-disponible',
      origen: ORIGEN_ANALIZADOR,
      actualizado: act,
      nota: sinTension ? `Marca menos de ${TENSION_MIN_V} V entre fases: está sin conectar o sin tensión, y su lectura no se usa.` : undefined,
    }];
  }
  const m = (nombre: string, v: number | null, unidad: string, dec: number, nota?: string): Medicion =>
    ({ nombre, valor: v == null ? '—' : `${numero(v, dec)}${unidad}`, estado: v == null ? 'no-disponible' : est, origen: ORIGEN_ANALIZADOR, actualizado: act, nota });
  const fases = extra.analizador?.fases_a;
  const textoFases = fases && fases.every((x) => x != null) ? `Por fase: ${fases.map((x) => numero(x as number, 1)).join(' / ')} A.` : undefined;
  const inom = extra.corrienteNominalA ?? null;
  const uso = f.corriente_a != null && inom ? (f.corriente_a / inom) * 100 : null;
  return [
    m('Corriente promedio', f.corriente_a, ' A', 1, textoFases),
    m('Tensión entre fases', f.tension_v, ' V', 0),
    m('Potencia activa', f.potencia_actual_kw, ' kW', 1),
    m('Factor de potencia', f.fp, '', 2),
    m('Frecuencia', extra.analizador?.frecuencia_hz ?? null, ' Hz', 2),
    m(inom ? `Uso de la corriente de placa (${numero(inom)} A)` : 'Uso de la corriente de placa', uso, ' %', 0,
      'Es el % de la corriente de placa, no la carga mecánica real del motor.'),
  ];
}

const NO_DISP = (nombre: string, entrega: string, origen: string): Medicion =>
  ({ nombre, valor: `— llega con ${entrega}`, estado: 'no-disponible', origen, actualizado: null });

/** Datos de la fila en el momento de la lectura: real si llegó hace 45 s o menos; si no, el último valor marcado viejo. */
function estadoEsp32(f: Pick<FilaCentro, 'edad_s' | 'state'> | null): EstadoDato {
  if (!f || f.state == null || f.edad_s == null) return 'no-disponible';
  return f.edad_s <= SIN_SENAL_S ? 'real' : 'desactualizado';
}

const TEXTO_MARCHA: Record<string, string> = { RUNNING: 'En marcha', STOPPED: 'Detenida', FAULT: 'Falla de motor' };

/**
 * Horas de la extrusora según el ESP32 (Gerencia, 30-dic-2026): con el dispositivo puesto en servicio cuentan desde la
 * puesta en servicio (lectura inicial + marcha medida); antes, las del ESP32 desde la instalación, que no son oficiales.
 */
export function horasDelEsp32(f: { horas_motor?: number | null; horasDesdeInstalacion?: number | null; horas_total?: number | null } | null):
  { titulo: string; valor: number | null; oficial: boolean } {
  if (f?.horas_motor != null) return { titulo: 'Horas desde la puesta en servicio', valor: Number(f.horas_motor), oficial: true };
  return { titulo: 'Horas del ESP32 desde la instalación', valor: f ? (f.horasDesdeInstalacion ?? f.horas_total ?? null) : null, oficial: false };
}

/**
 * Los 7 puntos de la foto con lo que hay hoy: marcha y horómetro del ESP32 (contacto auxiliar del contactor, GPIO32),
 * producción de la línea con los sacos contados en el turno y el resto «no disponible» con la entrega que lo trae.
 */
export function puntosMaquina(
  f: (Pick<FilaCentro, 'state' | 'edad_s' | 'captured_at' | 'horas_total' | 'dispositivo'> & Partial<FilaElectrica> & {
    marchaHoyS?: number | null; horas_motor?: number | null; horasDesdeInstalacion?: number | null; horasPrevias?: number | null;
  }) | null,
  prod: ProduccionTurno | null,
  extra: { analizador?: LecturaAnalizador | null; corrienteNominalA?: number | null } = {},
): PuntoMaquina[] {
  const est = estadoEsp32(f);
  const marcha = f?.state ? (TEXTO_MARCHA[f.state] ?? f.state) : '—';
  const marchaTexto = est === 'desactualizado' ? `${marcha} (último dato hace ${duracion(f?.edad_s ?? 0)})` : marcha;
  const origenEsp = `ESP32 ${f?.dispositivo ?? ''} · contacto auxiliar del contactor (GPIO32)`.replace('  ', ' ');
  const act = f?.captured_at ?? null;
  const estadoMarcha: Medicion = { nombre: 'Estado', valor: f ? marchaTexto : '— sin ESP32', estado: est, origen: origenEsp, actualizado: act };
  const kgh = kgPorHora(prod);
  const horasEsp = f?.horasDesdeInstalacion ?? f?.horas_total ?? null;
  const h = horasDelEsp32(f);

  const electrica: FilaElectrica | null = f
    ? { corriente_a: f.corriente_a ?? null, tension_v: f.tension_v ?? null, potencia_actual_kw: f.potencia_actual_kw ?? null, fp: f.fp ?? null, medidor: f.medidor }
    : null;
  const conLectura = electrica?.medidor === 'ok' && electrica.corriente_a != null;
  const resumenMotor = !f ? 'Sin ESP32'
    : conLectura ? `${marcha} · ${numero(electrica.corriente_a as number, 0)} A${electrica.potencia_actual_kw != null ? ` · ${numero(electrica.potencia_actual_kw, 1)} kW` : ''}`
    : marcha;

  const def = (clave: string, resumen: string, estado: EstadoDato, mediciones: Medicion[]): PuntoMaquina =>
    ({ clave, ...GEOMETRIA[clave]!, resumen, estado, mediciones });

  return [
    def('motor', resumenMotor, est, [
      estadoMarcha,
      ...medicionesMotor(electrica, est, act, extra),
    ]),
    def('transmision', f ? marcha : 'Sin ESP32', est, [
      { ...estadoMarcha, nota: 'Se deduce de la marcha del motor principal: no hay sensor en la transmisión.' },
    ]),
    def('motor-alimentador', '— E2', 'no-disponible', [
      NO_DISP('Estado', 'E2', 'Variador del alimentador (lectura Modbus)'),
      NO_DISP('Corriente', 'E2', 'Variador del alimentador (lectura Modbus)'),
      NO_DISP('Velocidad', 'E2', 'Variador del alimentador, si la entrega'),
    ]),
    def('alimentador', '— Hz · E2', 'no-disponible', [
      NO_DISP('Frecuencia real', 'E2', 'Variador del alimentador (lectura Modbus)'),
      NO_DISP('Frecuencia de consigna', 'E2', 'Variador del alimentador (lectura Modbus)'),
    ]),
    def('cuerpo', '— °C · E3', 'no-disponible', [NO_DISP('Temperatura del proceso', 'E3', 'Sensor de temperatura del cuerpo')]),
    def('descarga', kgh != null ? `${numero(kgh)} kg/h línea` : '— kg/h', kgh != null ? 'real' : 'no-disponible', [
      kgh != null && prod
        ? {
            nombre: `Producción de la línea ${prod.linea}`,
            valor: `${numero(kgh)} kg/h`,
            estado: 'real',
            origen: `Turno ${prod.turno}: ${numero(prod.sacos)} sacos · ${numero(prod.kgEnvasado)} kg envasados en ${numero(prod.horasTurno, 1)} h del turno`,
            actualizado: null,
            nota: 'Es de toda la línea: mientras no todas sus extrusoras tengan ESP32, no se reparte por máquina.',
          }
        : {
            nombre: 'Producción de la línea',
            valor: prod ? '— sin envasado contado en el turno' : '— sin turno abierto',
            estado: 'no-disponible',
            origen: 'Sacos contados en el envasado del turno (módulo Turno) ÷ horas del turno',
            actualizado: null,
          },
    ]),
    def('general', f ? horas(h.valor ?? horasEsp) : 'Sin ESP32', est, [
      estadoMarcha,
      {
        nombre: h.titulo, valor: f && h.valor != null ? horas(h.valor) : '—', estado: est,
        origen: h.oficial ? 'Lectura inicial de la puesta en servicio + marcha medida por el ESP32' : 'Horómetro retentivo del ESP32 (NVS)', actualizado: act,
        nota: h.oficial ? undefined : `En pruebas: no son horas oficiales hasta la puesta en servicio.${f?.horasPrevias ? ` No cuenta ${numero(f.horasPrevias, 1)} h de pruebas que el ESP32 traía al instalarse.` : ''}`,
      },
      { nombre: 'Horas en marcha hoy', valor: f?.marchaHoyS != null ? duracion(f.marchaHoyS) : '—', estado: f?.marchaHoyS != null ? est : 'no-disponible', origen: 'Resumen por minuto del ESP32', actualizado: act },
    ]),
  ];
}

/** Un tramo de la línea de tiempo de hoy. */
export interface Tramo {
  tipo: 'marcha' | 'parada' | 'sin-senal';
  inicioMs: number;
  finMs: number;
}

/**
 * Línea de tiempo del día: cada minuto con datos es marcha (la mitad o más de las muestras en marcha) o parada; un
 * hueco de 2 min o más es «sin señal» (uno menor sigue el tramo anterior). Los tramos iguales seguidos se juntan. El último minuto con datos cuenta hasta
 * «ahora» solo si llegó hace menos de 2 min.
 */
export function tramosDelDia(minutos: { minuto: string; muestras: number; muestras_marcha: number }[], desdeMs: number, ahoraMs: number): Tramo[] {
  const tramos: Tramo[] = [];
  const agregar = (tipo: Tramo['tipo'], ini: number, fin: number) => {
    if (fin <= ini) return;
    const ultimo = tramos[tramos.length - 1];
    if (ultimo && ultimo.tipo === tipo && ultimo.finMs >= ini) ultimo.finMs = Math.max(ultimo.finMs, fin);
    else tramos.push({ tipo, inicioMs: ini, finMs: fin });
  };
  let cursor = desdeMs;
  for (const m of minutos) {
    const ini = Math.max(Date.parse(m.minuto), desdeMs);
    let desdeTramo = ini;
    if (ini > cursor) {
      // Un hueco menor de 2 min sigue el tramo anterior: mismo umbral que «Sin señal del ESP32» en la lista de paradas.
      const previo = tramos[tramos.length - 1];
      const corto = ini - cursor < HUECO_SENAL_S * 1000;
      if (previo && corto) previo.finMs = ini;
      // Al empezar el día (sin tramo anterior) un hueco corto tampoco es «sin señal»: el tramo empieza a la medianoche.
      else if (!previo && corto) desdeTramo = cursor;
      else agregar('sin-senal', cursor, ini);
    }
    const fin = Math.min(Date.parse(m.minuto) + 60_000, ahoraMs);
    agregar(m.muestras > 0 && m.muestras_marcha * 2 >= m.muestras ? 'marcha' : 'parada', desdeTramo, fin);
    cursor = Math.max(cursor, fin);
  }
  if (ahoraMs > cursor) {
    const ultimo = tramos[tramos.length - 1];
    if (ultimo && ahoraMs - cursor < 120_000) ultimo.finMs = ahoraMs;
    else agregar('sin-senal', cursor, ahoraMs);
  }
  return tramos;
}

/** Límites de prueba del panel del variador en simulación (no son los del variador real). */
export const SIM_HZ_MIN = 0;
export const SIM_HZ_MAX = 50;

/** Consigna simulada: redondeada a 0,1 Hz y dentro de 0–50 Hz. */
export function consignaSimulada(hz: number): number {
  if (!Number.isFinite(hz)) return SIM_HZ_MIN;
  return Math.round(Math.min(SIM_HZ_MAX, Math.max(SIM_HZ_MIN, hz)) * 10) / 10;
}
