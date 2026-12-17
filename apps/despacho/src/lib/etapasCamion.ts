/**
 * Barra de etapas de un camión (caso 6273PFK): del pedido al transportista hasta la entrega.
 * Función pura: recibe la fila de public.etapas_camion y la hora actual; no consulta nada.
 */

/** Una fila de public.etapas_camion (horas en ISO). */
export type FilaEtapas = {
  asignacion_id: string;
  tramo: number;
  etapa: string;
  asignado_en: string;
  solicitud_en: string | null;
  solicitud_por: string | null;
  respondida_en: string | null;
  solicitud_estado: string | null;
  con_tarifa: boolean | null;
  presentacion: string | null;
  llegada_en: string | null;
  llegada_por: string | null;
  inspeccion_en: string | null;
  inspeccion_resultado: string | null;
  inspeccion_por: string | null;
  liberado_en: string | null;
  liberado_por: string | null;
  lotes: number;
  cuadrilla: boolean;
  inicio_carga: string | null;
  fin_carga: string | null;
  con_ticket: boolean;
  con_precinto: boolean;
  salida_en: string | null;
  salida_origen: string | null;
  salida_por: string | null;
  transbordo_llegada_en: string | null;
  recepcion_en: string | null;
  recepcion_conforme: boolean | null;
  entrega_en: string | null;
  entrega_origen: string | null;
  app_activa: boolean;
  registro_tardio_en?: string | null;
  registro_tardio_por?: string | null;
  registro_tardio_motivo?: string | null;
};

/**
 * hecha: cumplida · actual: el paso que toca ahora · atascada: el paso que toca, fuera de plazo ·
 * saltada: no se registró, pero el camión ya pasó a un paso posterior · omitida: no aplica · pendiente: aún no toca.
 */
export type EstadoEtapa = 'hecha' | 'actual' | 'atascada' | 'saltada' | 'omitida' | 'pendiente';

export type AccionEtapa = 'llegada' | 'inspeccion' | 'carga' | 'cierre' | null;

export type PasoEtapa = {
  id: string;
  texto: string;
  estado: EstadoEtapa;
  /** Hora en que se cumplió (o desde cuándo se espera, si es el paso actual). */
  hora: string | null;
  /** Quién lo hizo, para el título al pasar el cursor. */
  quien: string | null;
  /** Cumplido, pero registrado a posteriori (rayado verde y dorado). */
  tardio: boolean;
  /** Texto corto bajo el nombre del paso: «a mano», «sin cuadrilla», «vencido 12 h». */
  nota: string | null;
};

export type ResumenEtapas = {
  pasos: PasoEtapa[];
  /** Paso que toca ahora (null si el viaje terminó o se anuló). */
  actual: { texto: string; desde: string | null; falta: string; accion: AccionEtapa; atascado: boolean } | null;
  /** Pasos que no se registraron y el camión siguió (para el aviso rojo). */
  saltados: string[];
  /** Regularización (registro tardío) con quién y por qué; null si no se regularizó. */
  regularizado: { en: string; por: string | null; motivo: string } | null;
  /** Ofrecer «Ya salió: regularizar»: tramo 1, sin regularizar y con pasos saltados o la llegada vencida. */
  ofrecerRegularizar: boolean;
  /** El chofer no activó la app y el camión aún no sale. */
  sinApp: boolean;
};

export type Plazos = { sinLlegadaH: number; sinCerrarH: number; sinInspeccionH: number };
export const PLAZOS_ETAPAS: Plazos = { sinLlegadaH: 3, sinCerrarH: 8, sinInspeccionH: 2 };

const ms = (iso: string | null | undefined) => (iso ? Date.parse(iso) : NaN);
const HORA = 3_600_000;

/** «2 h 15 min», «45 min», «3 días». */
export function duracion(desdeMs: number, hastaMs: number): string {
  const min = Math.max(0, Math.round((hastaMs - desdeMs) / 60_000));
  if (min < 60) return `${min} min`;
  const h = Math.floor(min / 60);
  if (h >= 48) return `${Math.floor(h / 24)} días`;
  const m = min % 60;
  return m ? `${h} h ${m} min` : `${h} h`;
}

type Base = Omit<PasoEtapa, 'estado'> & {
  hecho: boolean;
  /** No aplica a este camión (p. ej. sin solicitud: el camión se asignó directo). */
  omitido?: boolean;
  /** Si es el paso actual: desde cuándo se espera, qué falta, botón y si ya está fuera de plazo. */
  espera?: { desde: string | null; falta: string; accion: AccionEtapa; vencidoDesde?: number | null };
};

function pasosTramo1(f: FilaEtapas, p: Plazos): Base[] {
  const sinSolicitud = !f.solicitud_en;
  const presentacion = ms(f.presentacion);
  const llegada = ms(f.llegada_en);
  const aprobada = f.inspeccion_resultado === 'aprobado';
  const liberado = !!f.liberado_en;
  const cargaLista = f.lotes > 0 && f.cuadrilla;
  const cerrada = !!f.fin_carga;
  const manual = f.salida_origen === 'despacho';
  return [
    {
      id: 'pedido', texto: 'Pedido al transportista', hecho: !sinSolicitud, omitido: sinSolicitud,
      hora: f.solicitud_en, quien: f.solicitud_por,
      tardio: !sinSolicitud && Number.isFinite(presentacion) && presentacion < ms(f.solicitud_en),
      nota: sinSolicitud ? 'sin solicitud' : null,
    },
    {
      id: 'respondio', texto: 'Respondió', hecho: !!f.respondida_en, omitido: sinSolicitud,
      hora: f.respondida_en, quien: f.solicitud_por,
      // Respuesta anotada al instante: se registró después de hablar con el transportista.
      tardio: !!f.respondida_en && ms(f.respondida_en) - ms(f.solicitud_en) < 2 * 60_000,
      nota: null,
      espera: { desde: f.solicitud_en, falta: 'Falta registrar la respuesta del transportista.', accion: null },
    },
    {
      id: 'tarifa', texto: 'Tarifa aceptada', hecho: f.solicitud_estado === 'confirmado', omitido: sinSolicitud,
      hora: f.solicitud_estado === 'confirmado' ? f.respondida_en : null, quien: f.solicitud_por, tardio: false,
      nota: f.solicitud_estado === 'confirmado' && !f.con_tarifa ? 'sin tarifa' : f.solicitud_estado === 'rechazado' ? 'rechazada' : null,
      espera: { desde: f.respondida_en, falta: 'Falta confirmar la tarifa con el transportista.', accion: null },
    },
    {
      id: 'llegada', texto: 'Llegó a planta', hecho: !!f.llegada_en, hora: f.llegada_en ?? f.presentacion, quien: f.llegada_por, tardio: false, nota: null,
      espera: {
        desde: f.presentacion, falta: 'Falta marcar la llegada a planta.', accion: 'llegada',
        vencidoDesde: Number.isFinite(presentacion) ? presentacion + p.sinLlegadaH * HORA : null,
      },
    },
    {
      id: 'inspeccion', texto: 'Inspección', hecho: aprobada || liberado,
      hora: aprobada ? f.inspeccion_en : f.liberado_en, quien: aprobada ? f.inspeccion_por : f.liberado_por, tardio: false,
      nota: !aprobada && liberado ? 'liberado' : f.inspeccion_resultado === 'rechazado' ? 'rechazada' : null,
      espera: {
        desde: f.llegada_en, falta: f.inspeccion_resultado === 'rechazado' ? 'La inspección salió rechazada.' : 'Falta inspeccionar el camión.', accion: 'inspeccion',
        vencidoDesde: f.inspeccion_resultado === 'rechazado' ? 0 : Number.isFinite(llegada) ? llegada + p.sinInspeccionH * HORA : null,
      },
    },
    {
      id: 'carga', texto: 'Carga y cuadrilla', hecho: cargaLista || (liberado && cerrada),
      hora: f.inicio_carga, quien: null, tardio: false,
      nota: f.lotes > 0 && !f.cuadrilla ? 'sin cuadrilla' : null,
      espera: {
        desde: f.inicio_carga ?? f.llegada_en,
        falta: f.lotes === 0 ? 'Faltan los lotes cargados y la cuadrilla.' : 'Falta elegir la cuadrilla.', accion: 'carga',
        vencidoDesde: Number.isFinite(llegada) ? llegada + p.sinCerrarH * HORA : null,
      },
    },
    {
      id: 'cierre', texto: 'Balanza y cierre', hecho: cerrada, hora: f.fin_carga, quien: null, tardio: false,
      nota: cerrada && !f.con_ticket ? 'sin ticket' : cerrada && !f.con_precinto ? 'sin precinto' : null,
      espera: {
        desde: f.llegada_en, falta: 'Falta el ticket de balanza, el precinto y cerrar la carga.', accion: 'cierre',
        vencidoDesde: Number.isFinite(llegada) ? llegada + p.sinCerrarH * HORA : null,
      },
    },
    {
      id: 'salida', texto: 'Salió', hecho: !!f.salida_en, hora: f.salida_en, quien: f.salida_por, tardio: false,
      nota: f.salida_origen === 'porteria_sin_autorizacion' ? 'portería, sin autorización' : f.salida_origen === 'porteria' ? 'portería'
        : manual ? (f.app_activa ? 'a mano' : 'a mano, sin app') : null,
      espera: { desde: f.fin_carga ?? f.liberado_en, falta: 'Listo para salir: el chofer inicia el viaje en la app.', accion: null },
    },
    {
      id: 'entregado', texto: 'Entregado', hecho: !!f.entrega_en, hora: f.entrega_en, quien: null, tardio: false,
      nota: f.entrega_en && f.entrega_origen === 'despacho' ? 'a mano' : null,
      espera: { desde: f.salida_en, falta: 'En viaje hacia el destino.', accion: null },
    },
  ];
}

function pasosTramo2(f: FilaEtapas): Base[] {
  return [
    { id: 'asignado', texto: 'Asignado', hecho: true, hora: f.asignado_en, quien: null, tardio: false, nota: null },
    {
      id: 'transbordo', texto: 'Llegó al transbordo', hecho: !!f.transbordo_llegada_en, hora: f.transbordo_llegada_en, quien: null, tardio: false, nota: null,
      espera: { desde: f.asignado_en, falta: 'Esperando que el camión llegue al transbordo.', accion: null },
    },
    {
      id: 'recepcion', texto: 'Recepción', hecho: !!f.recepcion_en, hora: f.recepcion_en, quien: null, tardio: false,
      nota: f.recepcion_conforme === false ? 'no conforme' : f.recepcion_conforme ? 'conforme' : null,
      espera: { desde: f.transbordo_llegada_en, falta: 'Falta registrar la recepción en el transbordo.', accion: null },
    },
    {
      id: 'salida', texto: 'En ruta', hecho: !!f.salida_en, hora: f.salida_en, quien: f.salida_por, tardio: false,
      nota: f.salida_origen === 'despacho' ? 'a mano' : null,
      espera: { desde: f.recepcion_en, falta: 'Listo para salir del transbordo.', accion: null },
    },
    {
      id: 'entregado', texto: 'Entregado', hecho: !!f.entrega_en, hora: f.entrega_en, quien: null, tardio: false, nota: null,
      espera: { desde: f.salida_en, falta: 'En viaje hacia el destino.', accion: null },
    },
  ];
}

export function etapasCamion(f: FilaEtapas, ahora: number = Date.now(), plazos: Plazos = PLAZOS_ETAPAS): ResumenEtapas {
  const bases = (f.tramo ?? 1) >= 2 ? pasosTramo2(f) : pasosTramo1(f, plazos);
  const ultimoHecho = bases.reduce((u, b, i) => (b.hecho ? i : u), -1);
  const cancelado = f.etapa === 'cancelado';
  let actual: ResumenEtapas['actual'] = null;
  const saltados: string[] = [];
  const salida = ms(f.salida_en);
  // Registrado después de la salida: la hora del paso es posterior a la salida del camión (registro tardío).
  const DE_PLANTA = new Set(['llegada', 'inspeccion', 'carga', 'cierre']);
  const pasos: PasoEtapa[] = bases.map((b, i) => {
    const { hecho, omitido, espera, ...resto } = b;
    if (hecho) {
      const despues = DE_PLANTA.has(b.id) && Number.isFinite(salida) && ms(b.hora) > salida;
      return { ...resto, estado: 'hecha', tardio: resto.tardio || despues, nota: despues ? (resto.nota ?? 'registrado después') : resto.nota };
    }
    if (omitido) return { ...resto, estado: 'omitida', hora: null, quien: null };
    // Un paso posterior ya está cumplido: este se saltó (no se registró).
    if (i < ultimoHecho) {
      saltados.push(b.texto);
      return { ...resto, estado: 'saltada', hora: null, quien: null, tardio: false, nota: 'no se registró' };
    }
    if (actual || cancelado) return { ...resto, estado: 'pendiente', hora: null, quien: null, tardio: false, nota: null };
    const vencido = espera?.vencidoDesde != null && Number.isFinite(espera.vencidoDesde) && ahora >= espera.vencidoDesde;
    const desde = espera?.desde ?? null;
    const nota = vencido && espera?.vencidoDesde ? `vencido ${duracion(espera.vencidoDesde, ahora)}` : resto.nota;
    actual = { texto: b.texto, desde, falta: espera?.falta ?? '', accion: espera?.accion ?? null, atascado: vencido };
    return { ...resto, estado: vencido ? 'atascada' : 'actual', hora: desde, quien: null, tardio: false, nota };
  });
  const tramo1 = (f.tramo ?? 1) < 2;
  const regularizado = f.registro_tardio_en && f.registro_tardio_motivo
    ? { en: f.registro_tardio_en, por: f.registro_tardio_por ?? null, motivo: f.registro_tardio_motivo } : null;
  const actualId = pasos.find((p) => p.estado === 'actual' || p.estado === 'atascada')?.id;
  const ofrecerRegularizar = tramo1 && !regularizado && !cancelado
    && (saltados.length > 0 || (actualId === 'llegada' && pasos.some((p) => p.id === 'llegada' && p.estado === 'atascada')));
  const sinApp = tramo1 && !cancelado && !f.app_activa && !f.salida_en;
  return { pasos, actual, saltados, regularizado, ofrecerRegularizar, sinApp };
}

/** Número de paso visible (1 a 9) del paso actual, para la barra compacta del celular. */
export function numeroActual(r: ResumenEtapas): number {
  const i = r.pasos.findIndex((p) => p.estado === 'actual' || p.estado === 'atascada');
  return i < 0 ? r.pasos.length : i + 1;
}
