/** Programa de despachos y requerimiento de camiones: tipos, semáforo y textos. */
import { formatoFecha, formatoToneladas, plural } from './pedidos';
import { nombreTipoTarifa, type TipoTarifa } from './tarifas';

export interface FilaPrograma {
  envio_id: string;
  numero: number;
  estado: string;
  toneladas: number;
  fecha_carga: string | null;
  entrega_vigente: string;
  entrega_comprometida: string | null;
  presentacion: string | null;
  embarque_fecha: string | null;
  pedido_id: string;
  pedido_codigo: string;
  orden_compra: string | null;
  producto: string;
  incoterm: string;
  cliente: string;
  destino: string;
  destino_pais: string;
  camiones_necesarios: number;
  camiones_pedidos: number;
  camiones_confirmados: number;
  camiones_asignados: number;
  camiones_en_fabrica: number;
  camiones_ausentes: number;
  mision_id: string | null;
  mision_codigo: string | null;
  mision_etapa: string | null;
  costo: Record<string, number> | null;
  /** Entrega 2: el tramo 1 termina en un punto de transbordo (El Alto) y sigue un tramo 2. */
  transbordo?: boolean;
  t2_pedidos?: number;
  t2_confirmados?: number;
  t2_presentacion?: string | null;
}

export interface Solicitud {
  id: string;
  transportista_id: string;
  camiones_pedidos: number;
  camiones_confirmados: number | null;
  presentacion: string | null;
  tarifa: number | null;
  tarifa_tipo: string;
  moneda: 'BOB' | 'USD';
  estado: 'pedido' | 'confirmado' | 'rechazado' | 'anulado';
  nota: string | null;
  creado_en: string;
  respondido_en: string | null;
  /** Nota de la respuesta del transportista (la del pedido queda en «nota»). */
  nota_respuesta?: string | null;
  /** Tarifa con la que se pidió (se guarda al registrar la primera respuesta). */
  tarifa_pedida?: number | null;
  tarifa_tipo_pedida?: string | null;
  moneda_pedida?: string | null;
  /** 1 sale de fábrica; 2 sale del punto de transbordo hacia el destino final. */
  tramo: 1 | 2;
  /** Tramo 1: punto de transbordo donde termina el camión (vacío = destino final). */
  hasta_id: string | null;
  hasta: { nombre: string } | null;
  transportista: { razon_social: string; telefono: string | null; contacto: string | null } | null;
}

export const ESTADO_SOLICITUD: Record<string, string> = {
  pedido: 'Esperando respuesta',
  confirmado: 'Confirmó',
  rechazado: 'Rechazó',
  anulado: 'Anulado',
};

export type Semaforo = 'listo' | 'rojo' | 'amarillo' | 'a_tiempo' | 'parcial' | 'en_curso';
export const NOMBRE_SEMAFORO: Record<Semaforo, string> = {
  listo: 'Camiones completos',
  rojo: 'Urgente: faltan camiones',
  amarillo: 'Pedir camiones ya',
  a_tiempo: 'A tiempo',
  parcial: 'Entrega parcial: faltan camiones',
  en_curso: 'Despachado',
};

/** Días entre dos fechas AAAA-MM-DD (b − a). */
export function diasEntre(a: string, b: string): number {
  return Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000);
}

/**
 * Camiones del tramo 1 con los que realmente se cuenta: los que ya tienen placa y siguen vivos,
 * más los confirmados que aún no tienen placa. Un camión que no se presentó deja de contar
 * hasta que se cargue otro en su lugar.
 */
export function camionesCubiertos(f: Pick<FilaPrograma, 'camiones_confirmados' | 'camiones_asignados' | 'camiones_ausentes'>): number {
  return f.camiones_asignados + Math.max(0, f.camiones_confirmados - f.camiones_asignados - f.camiones_ausentes);
}

/** Semáforo del tramo 2 (desde el transbordo): null si el envío no tiene transbordo. */
export type SemaforoTramo2 = 'listo' | 'amarillo' | 'rojo';
export function semaforoTramo2(f: FilaPrograma, hoy: string): SemaforoTramo2 | null {
  if (!f.transbordo || f.estado === 'cumplido' || f.estado === 'cancelado') return null;
  const necesarios = Math.max(1, f.camiones_necesarios);
  if ((f.t2_confirmados ?? 0) >= necesarios) return 'listo';
  // El tramo 1 ya salió, o la carga es mañana o antes: el camión llegará a El Alto sin relevo.
  if (f.estado === 'en_curso' || diasEntre(hoy, fechaCarga(f)) <= 1) return 'rojo';
  return 'amarillo';
}
export function nombreSemaforoTramo2(luz: SemaforoTramo2, f: FilaPrograma): string {
  if (luz === 'listo') return 'Tramo El Alto: completo';
  if ((f.t2_pedidos ?? 0) === 0) return luz === 'rojo' ? 'Tramo El Alto: sin camiones' : 'Tramo El Alto: pedir camiones';
  return `Tramo El Alto: ${f.t2_confirmados ?? 0} de ${Math.max(1, f.camiones_necesarios)} confirmados`;
}

/** Fecha de carga del envío: la planificada o, si no hay, la de entrega. */
export const fechaCarga = (f: Pick<FilaPrograma, 'fecha_carga' | 'entrega_vigente'>) => f.fecha_carga ?? f.entrega_vigente;

/**
 * Semáforo del envío: rojo si faltan camiones confirmados a 2 días o menos de la carga;
 * amarillo si faltan dentro de los días de anticipación; verde si están completos.
 */
export function semaforo(f: FilaPrograma, hoy: string, diasAnticipacion: number): Semaforo {
  if (f.estado === 'cumplido') return 'en_curso';
  // En camino o entregado con menos camiones de los necesarios: faltan camiones por mandar.
  if (f.estado === 'en_curso') return f.camiones_asignados < f.camiones_necesarios ? 'parcial' : 'en_curso';
  if (camionesCubiertos(f) >= f.camiones_necesarios) return 'listo';
  const dias = diasEntre(hoy, fechaCarga(f));
  if (dias <= 2) return 'rojo';
  if (dias <= diasAnticipacion) return 'amarillo';
  return 'a_tiempo';
}

/**
 * Entrega 4 (M7): una sola escala de estados del envío, de 1 a 6. El riesgo (semáforo) va aparte.
 * Planificado → Confirmado → Camiones pedidos → Camiones completos → En camino → Entregado.
 */
export type EtapaEnvio = 'planificado' | 'confirmado' | 'pedidos' | 'completos' | 'en_camino' | 'entregado' | 'cancelado';
export const ESCALA_ENVIO: { id: Exclude<EtapaEnvio, 'cancelado'>; texto: string }[] = [
  { id: 'planificado', texto: 'Planificado' },
  { id: 'confirmado', texto: 'Confirmado' },
  { id: 'pedidos', texto: 'Camiones pedidos' },
  { id: 'completos', texto: 'Camiones completos' },
  { id: 'en_camino', texto: 'En camino' },
  { id: 'entregado', texto: 'Entregado' },
];
export function etapaEnvio(f: Pick<FilaPrograma, 'estado' | 'camiones_pedidos' | 'camiones_confirmados' | 'camiones_asignados' | 'camiones_ausentes' | 'camiones_necesarios'>): EtapaEnvio {
  if (f.estado === 'cancelado') return 'cancelado';
  if (f.estado === 'planificado') return 'planificado';
  if (f.estado === 'cumplido') return 'entregado';
  if (f.estado === 'en_curso') return 'en_camino';
  if (camionesCubiertos(f) >= Math.max(1, f.camiones_necesarios)) return 'completos';
  if (f.camiones_pedidos > 0) return 'pedidos';
  return 'confirmado';
}
/** «3 Camiones pedidos» (con su número en la escala) o «Cancelado». */
export function nombreEtapa(e: EtapaEnvio): string {
  if (e === 'cancelado') return 'Cancelado';
  const i = ESCALA_ENVIO.findIndex((x) => x.id === e);
  return `${i + 1} ${ESCALA_ENVIO[i]!.texto}`;
}
/** Riesgo del envío, aparte de la etapa: alto (rojo), atención (dorado) o ninguno. */
export type Riesgo = 'alto' | 'atencion' | null;
export function riesgoDe(luz: Semaforo, atrasado = false): Riesgo {
  if (atrasado || luz === 'rojo' || luz === 'parcial') return 'alto';
  if (luz === 'amarillo') return 'atencion';
  return null;
}
export const NOMBRE_RIESGO: Record<'alto' | 'atencion', string> = { alto: 'Riesgo alto', atencion: 'Atención' };

/** Rango de fechas del Programa: como máximo 90 días (B: evita consultas enormes). */
export const RANGO_MAXIMO_DIAS = 90;

/** Hora «07:30» en Bolivia de una marca de tiempo. */
export function horaBolivia(ts: string | null | undefined): string {
  if (!ts) return '';
  return new Date(ts).toLocaleTimeString('es-BO', { timeZone: 'America/La_Paz', hour: '2-digit', minute: '2-digit', hour12: false });
}
/** Fecha y hora en Bolivia para un campo datetime-local («2026-12-07T07:30»). */
export function valorFechaHora(ts: string | null | undefined): string {
  if (!ts) return '';
  const d = new Date(new Date(ts).getTime() - 4 * 3_600_000); // Bolivia, UTC−4 sin horario de verano
  return d.toISOString().slice(0, 16);
}
export function fechaHoraBolivia(ts: string | null | undefined): string {
  if (!ts) return '—';
  return `${formatoFecha(valorFechaHora(ts).slice(0, 10))} ${horaBolivia(ts)}`;
}

export function formatoDinero(monto: number, moneda: string): string {
  return `${moneda === 'USD' ? 'US$' : 'Bs'} ${monto.toLocaleString('es-BO', { minimumFractionDigits: 0, maximumFractionDigits: 2 })}`;
}
export function formatoCosto(costo: Record<string, number> | null): string {
  if (!costo || Object.keys(costo).length === 0) return '—';
  return Object.entries(costo).map(([m, v]) => formatoDinero(Number(v), m)).join(' + ');
}
export function formatoTarifa(s: Pick<Solicitud, 'tarifa' | 'tarifa_tipo' | 'moneda'>, tipos?: TipoTarifa[]): string {
  if (s.tarifa == null) return 'Sin tarifa';
  return `${formatoDinero(Number(s.tarifa), s.moneda)} por ${nombreTipoTarifa(s.tarifa_tipo, tipos)}`;
}

/** Mensaje para copiar y enviar por WhatsApp al transportista (según el tramo y hasta dónde va). */
export function textoWhatsApp(
  f: FilaPrograma,
  s: Pick<Solicitud, 'camiones_pedidos' | 'presentacion' | 'tarifa' | 'tarifa_tipo' | 'moneda'> & Partial<Pick<Solicitud, 'tramo' | 'hasta' | 'nota'>>,
  origen: string | null,
  transbordo: string | null = null,
  tipos?: TipoTarifa[],
  empresa = '',
): string {
  const destinoFinal = `${f.destino} (${f.destino_pais})`;
  const lineas = [empresa ? `Buen día. ${empresa} solicita camiones:` : 'Buen día. Solicitamos camiones:'];
  if (s.tramo === 2) {
    const lugar = transbordo ?? 'el punto de transbordo';
    lineas.push(
      `• ${plural(s.camiones_pedidos, 'camión', 'camiones')} para ${f.producto}: tramo desde el transbordo (${formatoToneladas(Number(f.toneladas))} en total).`,
      `• Carga en ${lugar} (transbordo)${s.presentacion ? `, presentarse el ${fechaHoraBolivia(s.presentacion)}` : ': día y hora a coordinar con logística'}.`,
      `• Destino: ${destinoFinal}, entrega hasta el ${formatoFecha(f.entrega_vigente)}.`,
    );
  } else {
    const presentacion = s.presentacion ?? f.presentacion;
    lineas.push(
      `• ${plural(s.camiones_pedidos, 'camión', 'camiones')} para ${f.producto} (${formatoToneladas(Number(f.toneladas))} en total).`,
      `• Carga en ${origen ?? 'fábrica'} el ${formatoFecha(fechaCarga(f))}${presentacion ? `, presentarse el ${fechaHoraBolivia(presentacion)}` : ''}.`,
      s.hasta
        ? `• Destino: ${s.hasta.nombre} (transbordo). Allí la carga pasa a otro camión que sigue hasta ${destinoFinal}.`
        : `• Destino: ${destinoFinal}, entrega hasta el ${formatoFecha(f.entrega_vigente)}.`,
    );
  }
  if (s.tarifa != null) lineas.push(`• Tarifa: ${formatoTarifa(s, tipos)}${s.hasta ? ` (hasta ${s.hasta.nombre})` : ''}.`);
  if (s.nota?.trim()) lineas.push(`• Nota: ${s.nota.trim()}`);
  lineas.push('Por favor confirme cuántos camiones puede enviar y mande placa, nombre, CI y celular de cada chofer.');
  return lineas.join('\n');
}
