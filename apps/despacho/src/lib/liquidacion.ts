// Reportes R3b: eventos y liquidación sugerida de transportistas (cálculo puro, sin base de datos).
// El sistema detecta los eventos; logística, gerencia o el administrador los confirman o justifican.
// Un evento sin revisar cuenta («Por revisar · ya cuenta»); uno justificado no cuenta.
// La liquidación es una propuesta para la reunión mensual: el pago se hace fuera del sistema.

export type TipoEvento = 'ausencia' | 'tarde_fabrica' | 'retraso_transito' | 'faltante' | 'desvio' | 'precinto';
export type TipoRegla = TipoEvento | 'incentivo';
export type EstadoEvento = 'por_revisar' | 'confirmado' | 'justificado';
export type ModoRegla = 'fijo' | 'valor' | 'sin_monto';
export type MotivoJustificacion = 'bloqueo' | 'fabrica' | 'cliente' | 'sistema' | 'otro';

export const TIPOS_EVENTO: TipoEvento[] = ['ausencia', 'tarde_fabrica', 'retraso_transito', 'faltante', 'desvio', 'precinto'];
export const TIPOS_REGLA: TipoRegla[] = [...TIPOS_EVENTO, 'incentivo'];
export const ESTADOS_EVENTO: EstadoEvento[] = ['por_revisar', 'confirmado', 'justificado'];

export const NOMBRE_EVENTO: Record<TipoRegla, string> = {
  ausencia: 'Ausencia',
  tarde_fabrica: 'Tarde a fábrica',
  retraso_transito: 'Retraso en tránsito',
  faltante: 'Faltante',
  desvio: 'Desvío de ruta',
  precinto: 'Precinto roto o distinto',
  incentivo: 'Incentivo del mes',
};
export const NOMBRE_ESTADO_EVENTO: Record<EstadoEvento, string> = {
  por_revisar: 'Por revisar · ya cuenta',
  confirmado: 'Confirmado',
  justificado: 'Justificado · no cuenta',
};
export const MOTIVOS_JUSTIFICACION: { id: MotivoJustificacion; nombre: string }[] = [
  { id: 'bloqueo', nombre: 'Bloqueo o desvío obligado de la vía' },
  { id: 'fabrica', nombre: 'Causa de la fábrica' },
  { id: 'cliente', nombre: 'Causa del cliente' },
  { id: 'sistema', nombre: 'Error del sistema' },
  { id: 'otro', nombre: 'Otro' },
];
export const NOMBRE_MOTIVO: Record<MotivoJustificacion, string> = Object.fromEntries(
  MOTIVOS_JUSTIFICACION.map((m) => [m.id, m.nombre]),
) as Record<MotivoJustificacion, string>;

export interface EventoTransportista {
  clave: string;
  tipo: TipoEvento;
  fecha: string;
  datos: Record<string, unknown> | null;
  asignacion_id: string;
  tramo: number;
  placa: string | null;
  mision_id: string;
  mision_codigo: string;
  transportista_id: string;
  transportista: string;
  modo: ModoRegla | null;
  monto: number | null;
  estado: EstadoEvento;
  motivo: MotivoJustificacion | null;
  nota: string | null;
  revisado_por: string | null;
  revisado_en: string | null;
}
export interface ReglaLiquidacion {
  tipo: TipoRegla;
  modo: ModoRegla;
  monto: number | null;
  umbral: number | null;
  vigente_desde: string;
  vigente: boolean;
}
export interface ViajesTransportista { transportista_id: string; transportista: string; viajes: number }
export interface DatosEventos {
  eventos: EventoTransportista[];
  viajes: ViajesTransportista[];
  reglas: ReglaLiquidacion[];
  tolerancia_pct: number;
  tipo_cambio: number;
}

export interface FilaLiquidacion {
  transportista_id: string;
  transportista: string;
  viajes: number;
  /** Eventos que cuentan (confirmados o por revisar). */
  cuentan: number;
  porRevisar: number;
  /** Eventos que cuentan sin monto (regla sin monto o faltante sin precio). */
  sinMonto: number;
  penalidad: number;
  incentivo: number;
  /** Incentivo ganado pero sin monto fijado. */
  incentivoSinMonto: boolean;
  neto: number;
}

const num = (x: unknown): number | null => {
  if (x === null || x === undefined || x === '') return null;
  const n = Number(x);
  return Number.isFinite(n) ? n : null;
};

/** Normaliza la respuesta de eventos_transportistas (los numeric llegan a veces como texto). */
export function normalizarEventos(d: unknown): DatosEventos {
  const o = (d ?? {}) as Partial<Record<keyof DatosEventos, unknown>>;
  const eventos = ((o.eventos as EventoTransportista[] | undefined) ?? []).map((e) => ({ ...e, monto: num(e.monto), tramo: Number(e.tramo) || 1 }));
  const reglas = ((o.reglas as ReglaLiquidacion[] | undefined) ?? []).map((r) => ({ ...r, monto: num(r.monto), umbral: num(r.umbral) }));
  const viajes = ((o.viajes as ViajesTransportista[] | undefined) ?? []).map((v) => ({ ...v, viajes: Number(v.viajes) || 0 }));
  return { eventos, viajes, reglas, tolerancia_pct: num(o.tolerancia_pct) ?? 0, tipo_cambio: num(o.tipo_cambio) ?? 0 };
}

export const cuenta = (e: Pick<EventoTransportista, 'estado'>) => e.estado !== 'justificado';
export const reglaVigente = (reglas: ReglaLiquidacion[], tipo: TipoRegla) => reglas.find((r) => r.tipo === tipo && r.vigente) ?? null;

/** Reglas vigentes sin monto (el aviso de arriba). El faltante por valor no cuenta como «sin monto». */
export function reglasSinMonto(reglas: ReglaLiquidacion[]): TipoRegla[] {
  return TIPOS_REGLA.filter((t) => {
    const r = reglaVigente(reglas, t);
    return !r || r.modo === 'sin_monto';
  });
}

/**
 * Liquidación sugerida por transportista: penalidad = suma de montos de los eventos que cuentan;
 * incentivo = monto de la regla vigente si el mes no tiene eventos que cuenten y tuvo al menos
 * el mínimo de viajes; neto = incentivo − penalidad.
 */
export function liquidacion(d: DatosEventos): FilaLiquidacion[] {
  const inc = reglaVigente(d.reglas, 'incentivo');
  const minimo = inc?.umbral ?? 4;
  const filas = new Map<string, FilaLiquidacion>();
  const fila = (id: string, nombre: string) => {
    let f = filas.get(id);
    if (!f) {
      f = { transportista_id: id, transportista: nombre, viajes: 0, cuentan: 0, porRevisar: 0, sinMonto: 0, penalidad: 0, incentivo: 0, incentivoSinMonto: false, neto: 0 };
      filas.set(id, f);
    }
    return f;
  };
  for (const v of d.viajes) fila(v.transportista_id, v.transportista).viajes = v.viajes;
  for (const e of d.eventos) {
    const f = fila(e.transportista_id, e.transportista);
    if (e.estado === 'por_revisar') f.porRevisar += 1;
    if (!cuenta(e)) continue;
    f.cuentan += 1;
    if (e.monto === null) f.sinMonto += 1;
    else f.penalidad += e.monto;
  }
  for (const f of filas.values()) {
    f.penalidad = Math.round(f.penalidad * 100) / 100;
    if (f.cuentan === 0 && f.viajes >= minimo && inc) {
      if (inc.modo === 'fijo' && inc.monto !== null) f.incentivo = inc.monto;
      else f.incentivoSinMonto = true;
    }
    f.neto = Math.round((f.incentivo - f.penalidad) * 100) / 100;
  }
  return [...filas.values()].sort((a, b) => a.neto - b.neto || a.transportista.localeCompare(b.transportista, 'es'));
}

/** Texto corto del detalle de un evento («3 h 0 min tarde», «290 kg · 1 %»…). */
export function detalleEvento(e: Pick<EventoTransportista, 'tipo' | 'datos'>): string {
  const d = e.datos ?? {};
  const horasMin = (min: number) => `${Math.floor(min / 60)} h ${Math.round(min % 60)} min`;
  switch (e.tipo) {
    case 'ausencia':
      return d.causa ? `No se presentó · «${String(d.causa)}»` : 'No se presentó';
    case 'tarde_fabrica': {
      const m = num(d.minutos);
      return m === null ? 'Llegó tarde a fábrica' : `Llegó ${horasMin(m)} después de la hora de presentación`;
    }
    case 'retraso_transito': {
      const h = num(d.horas);
      const b = num(d.horas_bloqueo) ?? 0;
      return `${h === null ? '—' : h.toLocaleString('es-BO')} h después de lo estimado al salir${b > 0 ? ` (ya descontadas ${b.toLocaleString('es-BO')} h de bloqueo)` : ''}`;
    }
    case 'faltante': {
      const kg = num(d.kg);
      const pct = num(d.pct);
      const donde = d.origen === 'transbordo' ? 'en el transbordo' : 'en la entrega';
      return `${kg === null ? '—' : kg.toLocaleString('es-BO')} kg${pct === null ? '' : ` · ${pct.toLocaleString('es-BO')} %`} ${donde}${d.confirmado ? '' : ' · responsable sugerido'}`;
    }
    case 'desvio':
      return 'Alerta de desvío de la ruta aprobada';
    case 'precinto':
      return d.estado === 'no_coincide' ? 'El precinto no coincide' : d.estado === 'roto' ? 'Precinto roto' : 'Alerta de precinto';
  }
}

/** «Bs 400 por camión», «Valor de lo faltante», «Sin monto». */
export function textoRegla(r: ReglaLiquidacion | null, formatoBs: (n: number) => string): string {
  if (!r || r.modo === 'sin_monto') return 'Sin monto';
  if (r.modo === 'valor') return 'Valor de lo faltante (precio del pedido)';
  return r.tipo === 'incentivo' ? `${formatoBs(r.monto ?? 0)} al mes` : `${formatoBs(r.monto ?? 0)} por camión`;
}

/** «más de 2 h», «más de 6 h», «al menos 4 viajes», «sobre la tolerancia (0,5 %)». */
export function textoUmbral(r: ReglaLiquidacion | null, tipo: TipoRegla, toleranciaPct: number): string | null {
  const u = r?.umbral ?? null;
  switch (tipo) {
    case 'tarde_fabrica': { const m = u ?? 120; return `más de ${m % 60 === 0 ? `${m / 60} h` : `${m} min`} tarde`; }
    case 'retraso_transito': return `más de ${u ?? 6} h sobre lo estimado (sin las horas de bloqueo)`;
    case 'faltante': return `sobre ${u === null ? `la tolerancia (${toleranciaPct.toLocaleString('es-BO')} %)` : `${u.toLocaleString('es-BO')} %`}, a cargo del transportista`;
    case 'incentivo': return `mes sin eventos y al menos ${u ?? 4} viajes`;
    default: return null;
  }
}

/** Mes «AAAA-MM» → primer y último día; por defecto el mes en curso (Bolivia). */
export function rangoMes(mes: string): { desde: string; hasta: string } {
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const ultimo = new Date(Date.UTC(a, m, 0)).getUTCDate();
  return { desde: `${mes}-01`, hasta: `${mes}-${String(ultimo).padStart(2, '0')}` };
}
const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
export function nombreMes(mes: string): string {
  const [a, m] = mes.split('-').map(Number) as [number, number];
  const n = MESES[m - 1] ?? mes;
  return `${n.charAt(0).toUpperCase()}${n.slice(1)} ${a}`;
}
export function mesesAtras(mes: string, n: number): string[] {
  const [a, m] = mes.split('-').map(Number) as [number, number];
  return Array.from({ length: n }, (_, k) => {
    const d = new Date(Date.UTC(a, m - 1 - k, 1));
    return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`;
  });
}
