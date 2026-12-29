/** Calidad obligatoria y salidas sin autorización: lo que entrega la base (20280820000100 y 20280825000100) y cómo se dice en pantalla. */

export interface ExcepcionVigente { numero: number; estado: 'otorgada' | 'solicitada'; vence_en: string | null }
/** Un lote con saldo que Calidad objeta, antes de cargarlo (calidad_lotes_por_cargar). */
export interface LotePorCargar {
  lote_id: string; codigo: string; producto: string; causa: string; falta: string; admite_excepcion: boolean; excepcion: ExcepcionVigente | null; impide: boolean; cargado: boolean;
}
/** Un lote ya cargado que Calidad objeta, antes de la salida (calidad_antes_de_salir). */
export interface LoteAntesDeSalir {
  asignacion_id: string | null; nota_id: string | null; lote: string; causa: string; falta: string; admite_excepcion: boolean; excepcion: ExcepcionVigente | null; impide: boolean;
}
export type ObjecionLote = Pick<LotePorCargar, 'causa' | 'falta' | 'admite_excepcion' | 'excepcion' | 'impide'> & { codigo: string };
export const comoObjecion = (l: LoteAntesDeSalir): ObjecionLote => ({ ...l, codigo: l.lote });

export interface Activacion {
  encendido: boolean; puede_encender: boolean; enciende: boolean;
  detenidos: { asignacion_id: string; mision: string; placa: string | null; cerrada: boolean; lotes: string[] }[];
  revisiones: { ok: boolean; exige: boolean; texto: string }[];
}
export interface CargoCalidad { cargo: string; nombre: string; desde: string; hasta: string | null; motivo: string; motivo_retiro: string | null; designo: string | null; retiro: string | null }
export const CARGOS_CALIDAD = { titular: 'Titular', suplente: 'Suplente' } as const;

export interface ExcepcionCalidad {
  id: string; numero: number; asignacion_id: string | null; nota_id: string | null; destino: string; lote_id: string; lote: string; causa: string; situacion: string | null;
  estado: 'solicitada' | 'otorgada' | 'usada' | 'vencida' | 'sin_efecto' | 'rechazada' | 'anulada'; motivo_solicitud: string; solicito: string | null; solicitada_en: string; decidio: string | null; decidida_en: string | null;
  motivo: string | null; condiciones: string | null; referencia: string | null; evidencia: string | null; vence_en: string | null; usada_en: string | null; anulo: string | null; anulada_en: string | null; motivo_anulacion: string | null;
  puede_decidir: boolean; puede_anular: boolean;
}
export const ESTADO_EXCEPCION: Record<ExcepcionCalidad['estado'], { texto: string; tono: 'ok' | 'espera' | 'error' | 'neutral' }> = {
  solicitada: { texto: 'Por decidir', tono: 'espera' }, otorgada: { texto: 'Vigente', tono: 'ok' }, usada: { texto: 'Salió con excepción', tono: 'neutral' }, vencida: { texto: 'Vencida', tono: 'error' },
  sin_efecto: { texto: 'Sin efecto', tono: 'error' }, rechazada: { texto: 'Rechazada', tono: 'neutral' }, anulada: { texto: 'Anulada', tono: 'neutral' },
};

export interface SalidaPorRegularizar {
  id: string | null; numero: number | null; asignacion_id: string | null; nota_id: string | null; calculada: boolean; origen: 'porteria' | 'viaje_sin_marca' | 'venta_local' | 'anterior'; estado: 'abierto' | 'en_curso' | 'regularizado';
  placa: string | null; conductor: string | null; documento_viaje: string | null; viaje: string | null; salida_efectiva: string | null; registrada_en: string | null; registro: string | null; responsable_salida: string | null;
  motivo: string | null; condiciones: string[]; evidencias: { id: number; en: string; por: string | null; nota: string | null }[]; responsable: string | null; plazo: string | null; fuera_de_plazo: boolean; dias: number | null;
  documento: string | null; referencia: string | null; nota_cierre: string | null; cerro: string | null; cerrada_en: string | null; desde: string | null; hasta: string | null; puede_tomar: boolean; puede_cerrar: boolean;
}
export const ORIGEN_SALIDA: Record<SalidaPorRegularizar['origen'], string> = {
  porteria: 'Registrada en Portería', viaje_sin_marca: 'Viaje en ruta sin marca de Portería', venta_local: 'Venta local', anterior: 'Salida anterior a este registro',
};
export const ESTADO_SALIDA: Record<SalidaPorRegularizar['estado'], string> = { abierto: 'Abierto', en_curso: 'En curso', regularizado: 'Regularizado' };
export const antiguedad = (dias: number | null) => (dias == null ? '' : dias <= 0 ? 'de hoy' : dias === 1 ? 'hace 1 día' : `hace ${dias} días`);

/** Qué pasa con ese lote, en una frase: su estado, lo que falta y si hay excepción. */
export function textoObjecion(o: ObjecionLote): string {
  const falta = `Lote ${o.codigo}, ${o.causa}. ${o.falta}.`;
  if (o.excepcion?.estado === 'otorgada') return `${falta} Tiene la excepción ${o.excepcion.numero} de Gerencia.`;
  if (o.excepcion?.estado === 'solicitada') return `${falta} La excepción ${o.excepcion.numero} espera la decisión de Gerencia.`;
  return o.admite_excepcion ? falta : `${falta} No admite excepción.`;
}

/** Campo datetime-local (hora de Bolivia, siempre UTC-4) a la hora exacta. Null si no se entiende. */
export function horaDeCampo(valor: string | null | undefined): string | null {
  const m = /^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})(?::\d{2})?$/.exec((valor ?? '').trim());
  if (!m) return null;
  const d = new Date(`${m[1]}T${m[2]}:00-04:00`);
  // Una fecha que no existe (31/02) no se corre sola a otro día.
  return Number.isNaN(d.getTime()) || campoDeHora(d.toISOString()) !== `${m[1]}T${m[2]}` ? null : d.toISOString();
}
export const campoDeHora = (iso: string | null | undefined): string => (iso ? new Date(Date.parse(iso) - 4 * 3_600_000).toISOString().slice(0, 16) : '');

/** Una excepción vale 24 horas como máximo. La base lo vuelve a comprobar. */
export const HORAS_EXCEPCION = 24;
export const pasaDelPlazo = (iso: string, ahora = Date.now()) => Date.parse(iso) > ahora + HORAS_EXCEPCION * 3_600_000;

/** Nadie libera su propia producción (calidad_mis_lotes): en qué participó quien mira y quién sí puede. */
export interface LotePropio { lote_id: string; motivo: string; quien: string }
export function textoPropio(p: LotePropio, que: 'liberar' | 'dictaminar' | 'excepcion' = 'liberar'): string {
  const accion = { liberar: 'liberarlo', dictaminar: 'dictaminarlo', excepcion: 'otorgar su excepción' }[que];
  return `Usted ${p.motivo}: no puede ${accion}. Puede hacerlo ${p.quien}.`;
}

/** Qué le falta y qué conflicto tendría cada persona antes de designarla (calidad_candidatos). */
export interface CandidatoCalidad { id: string; nombre: string; cargo: string | null; avisos: { tipo: 'falta' | 'conflicto' | 'aviso'; texto: string }[] }
/** Null si no se pudo leer: no significa «sin avisos». */
export const avisosDe = (candidatos: CandidatoCalidad[] | null, id: string) => candidatos?.find((c) => c.id === id)?.avisos ?? null;

const UUID = /^[0-9a-f-]{36}$/i;
/** Lo que envía el formulario de una salida ya ocurrida. */
export function salidaDeFormulario(leer: (campo: string) => string | null, ahora = Date.now()):
  { ok: true; datos: Record<string, unknown> } | { ok: false; mensaje: string; campo?: string } {
  const asignacion = leer('asignacion'), nota = leer('nota');
  if (![asignacion, nota].some((x) => x && UUID.test(x))) return { ok: false, mensaje: 'Elija el camión o la venta local.' };
  const evidencia = [leer('evidencia')].filter(Boolean);
  const destino = asignacion ? { asignacion_id: asignacion } : { nota_id: nota };
  // Una salida ya marcada antes conserva su hora y su motivo: aquí solo se abre su expediente.
  if (leer('anterior') === 'si') return { ok: true, datos: { ...destino, evidencia } };
  const salida = horaDeCampo(leer('salida_efectiva'));
  if (!salida) return { ok: false, mensaje: 'Escriba la fecha y hora en que salió.', campo: 'salida_efectiva' };
  if (Date.parse(salida) > ahora) return { ok: false, mensaje: 'La hora de salida no puede ser futura.', campo: 'salida_efectiva' };
  const responsable = leer('responsable') ?? '', motivo = leer('motivo') ?? '';
  if (responsable.length < 3) return { ok: false, mensaje: 'Escriba quién es responsable de esta salida.', campo: 'responsable' };
  if (motivo.length < 10) return { ok: false, mensaje: 'Escriba qué pasó (al menos 10 letras).', campo: 'motivo' };
  return { ok: true, datos: { ...destino, salida_efectiva: salida, responsable, motivo, evidencia, ...(nota ? { placa: leer('placa'), conductor: leer('conductor') } : {}) } };
}
