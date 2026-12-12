/**
 * Reportes R2b (plan R2 aprobado 2026-12-09): causa con responsable de cada falla de OTIF,
 * OTIF bruto y controlable, y punto de medición del pedido. Módulo sin dependencias para
 * poder probarlo con node --test; la base de datos guarda y valida (migración 20270707000100).
 */

export type Responsable = 'transportista' | 'fabrica' | 'calidad' | 'cliente' | 'aduana' | 'bloqueo' | 'clima';
export type Exclusion = 'no_aplica' | 'pendiente' | 'validada' | 'rechazada';
export type Punto = 'fabrica' | 'el_alto' | 'frontera' | 'puerto' | 'bodega';

export interface CausaFalla {
  id: string;
  nombre: string;
  responsable: Responsable;
  /** Ajena: puede salir del OTIF controlable, solo si gerencia lo valida. */
  ajena: boolean;
}

export const CAUSAS_FALLA: CausaFalla[] = [
  { id: 'transportista_ausencia', nombre: 'Transportista · ausencia (no se presentó)', responsable: 'transportista', ajena: false },
  { id: 'transportista_atraso', nombre: 'Transportista · atraso en ruta', responsable: 'transportista', ajena: false },
  { id: 'transportista_faltante', nombre: 'Transportista · faltante', responsable: 'transportista', ajena: false },
  { id: 'fabrica', nombre: 'Fábrica · producción o carga', responsable: 'fabrica', ajena: false },
  { id: 'calidad', nombre: 'Calidad · novedad de calidad del producto', responsable: 'calidad', ajena: false },
  { id: 'cliente', nombre: 'Cliente · lo pidió o no recibió', responsable: 'cliente', ajena: true },
  { id: 'aduana', nombre: 'Aduana o frontera', responsable: 'aduana', ajena: true },
  { id: 'bloqueo', nombre: 'Bloqueo de vía', responsable: 'bloqueo', ajena: true },
  { id: 'clima', nombre: 'Clima', responsable: 'clima', ajena: true },
];

export const NOMBRE_RESPONSABLE: Record<Responsable, string> = {
  transportista: 'Transportista',
  fabrica: 'Fábrica (producción o carga)',
  calidad: 'Calidad',
  cliente: 'Cliente',
  aduana: 'Aduana o frontera',
  bloqueo: 'Bloqueo',
  clima: 'Clima',
};

export const nombreCausaFalla = (c: string | null | undefined) => CAUSAS_FALLA.find((x) => x.id === c)?.nombre ?? 'Sin causa';
export const esTransportista = (c: string | null | undefined) => !!c && c.startsWith('transportista_');

export const PUNTOS: { id: Punto; nombre: string }[] = [
  { id: 'fabrica', nombre: 'Fábrica' },
  { id: 'el_alto', nombre: 'El Alto' },
  { id: 'frontera', nombre: 'Frontera' },
  { id: 'puerto', nombre: 'Puerto' },
  { id: 'bodega', nombre: 'Bodega del cliente' },
];
export const nombrePunto = (p: string | null | undefined) => PUNTOS.find((x) => x.id === p)?.nombre ?? 'Destino del pedido';
export const esPunto = (p: unknown): p is Punto => typeof p === 'string' && PUNTOS.some((x) => x.id === p);

/** Punto sugerido por el Incoterm y el tipo de destino (igual que public.punto_sugerido). */
export function puntoSugerido(incoterm: string | null | undefined, destinoTipo: string | null | undefined): Punto {
  const i = (incoterm ?? '').toUpperCase();
  if (i === 'EXW' || destinoTipo === 'fabrica') return 'fabrica';
  if (['FOB', 'FAS', 'CFR', 'CIF'].includes(i)) return 'puerto';
  if (destinoTipo === 'frontera') return 'frontera';
  if (i === 'FCA') return 'el_alto';
  return 'bodega';
}

/** Lo que el reporte trae de la causa confirmada. */
export interface FallaConfirmada {
  causa: string;
  responsable: Responsable;
  ajena: boolean;
  transportista_id: string | null;
  transportista: string | null;
  nota: string | null;
  exclusion: Exclusion;
  confirmado_en: string;
  confirmado_por: string | null;
  validado_en: string | null;
  validado_por: string | null;
  nota_validacion: string | null;
}

/** Campos de R2b en cada envío del reporte (opcionales: ausentes si falta la migración). */
export interface CamposR2b {
  otif: boolean | null;
  falla?: FallaConfirmada | null;
  sugerida?: string | null;
  sugerida_motivo?: 'anotada' | 'ausencias' | 'faltante' | null;
  sugerida_ausentes?: number;
  sugerida_transportista_id?: string | null;
  sugerida_transportista?: string | null;
  punto?: Punto | null;
  punto_confirmado?: boolean;
  destino_tipo?: string | null;
}

export type EstadoFalla = 'sin_causa' | 'propia' | 'pendiente' | 'validada' | 'rechazada';

/** Estado de una falla: sin causa (cuenta como propia), propia, o ajena pendiente / validada / rechazada. */
export function estadoFalla(e: CamposR2b): EstadoFalla | null {
  if (e.otif !== false) return null;
  const f = e.falla;
  if (!f) return 'sin_causa';
  if (f.exclusion === 'no_aplica') return 'propia';
  return f.exclusion;
}

export const TEXTO_ESTADO: Record<EstadoFalla, string> = {
  sin_causa: 'Sin causa · cuenta como propia',
  propia: 'Propia · cuenta en los dos',
  pendiente: 'Exclusión por validar',
  validada: 'Excluida del controlable',
  rechazada: 'Exclusión rechazada · propia',
};

/** Fuera del OTIF controlable: solo las exclusiones validadas por gerencia. */
export const excluidaDelControlable = (e: CamposR2b) => e.otif === false && e.falla?.exclusion === 'validada';

export interface ResumenR2b {
  /** OTIF bruto: cuenta todo (envíos con resultado conocido). */
  otif: number;
  conOtif: number;
  /** OTIF controlable: deja fuera solo las fallas ajenas validadas por gerencia. */
  otifControlable: number;
  conOtifControlable: number;
  excluidas: number;
  excluidasPor: Partial<Record<Responsable, number>>;
  fallas: number;
  sinCausa: number;
  pendientes: number;
}

export function resumirR2b(envios: CamposR2b[]): ResumenR2b {
  const con = envios.filter((e) => e.otif !== null);
  const excluidas = con.filter(excluidaDelControlable);
  const excluidasPor: Partial<Record<Responsable, number>> = {};
  for (const e of excluidas) {
    const r = e.falla!.responsable;
    excluidasPor[r] = (excluidasPor[r] ?? 0) + 1;
  }
  const fallas = con.filter((e) => e.otif === false);
  const ok = con.filter((e) => e.otif).length;
  return {
    otif: ok,
    conOtif: con.length,
    otifControlable: ok,
    conOtifControlable: con.length - excluidas.length,
    excluidas: excluidas.length,
    excluidasPor,
    fallas: fallas.length,
    sinCausa: fallas.filter((e) => !e.falla).length,
    pendientes: fallas.filter((e) => e.falla?.exclusion === 'pendiente').length,
  };
}

export interface FilaResponsable {
  clave: Responsable | 'sin_causa';
  nombre: string;
  total: number;
  /** Cuentan en los dos OTIF (propias o exclusión rechazada). */
  propias: number;
  validadas: number;
  pendientes: number;
  /** Detalle: «atraso en ruta», «1 validada, 1 por validar»… */
  detalle: string;
}

/** Fallas agrupadas por responsable, de la más frecuente a la menos; «Sin causa» al final. */
export function fallasPorResponsable(envios: CamposR2b[]): FilaResponsable[] {
  const fallas = envios.filter((e) => e.otif === false);
  const grupos = new Map<Responsable, CamposR2b[]>();
  for (const e of fallas) {
    if (!e.falla) continue;
    grupos.set(e.falla.responsable, [...(grupos.get(e.falla.responsable) ?? []), e]);
  }
  const filas: FilaResponsable[] = [...grupos.entries()].map(([r, lista]) => {
    const validadas = lista.filter((e) => e.falla!.exclusion === 'validada').length;
    const pendientes = lista.filter((e) => e.falla!.exclusion === 'pendiente').length;
    const propias = lista.length - validadas - pendientes;
    const detalle = r === 'transportista'
      ? [...new Set(lista.map((e) => nombreCausaFalla(e.falla!.causa).replace('Transportista · ', '')))].join(', ')
      : [validadas && `${validadas} ${validadas === 1 ? 'validada' : 'validadas'}`, pendientes && `${pendientes} por validar`,
         propias && (lista[0]!.falla!.ajena ? `${propias} ${propias === 1 ? 'rechazada' : 'rechazadas'}` : '')]
          .filter(Boolean).join(', ');
    return { clave: r, nombre: NOMBRE_RESPONSABLE[r], total: lista.length, propias, validadas, pendientes, detalle };
  }).sort((a, b) => b.total - a.total || a.nombre.localeCompare(b.nombre));
  const sin = fallas.filter((e) => !e.falla).length;
  if (sin) filas.push({ clave: 'sin_causa', nombre: 'Sin causa', total: sin, propias: sin, validadas: 0, pendientes: 0, detalle: 'confirmar' });
  return filas;
}

/** Orden de la lista de fallas: primero las que esperan una acción. */
export function ordenPorResolver(e: CamposR2b): number {
  const s = estadoFalla(e);
  return s === 'sin_causa' ? 0 : s === 'pendiente' ? 1 : 2;
}

/** Texto de la causa sugerida y por qué. */
export function textoSugerencia(e: CamposR2b): string | null {
  if (!e.sugerida) return null;
  const por = e.sugerida_motivo === 'ausencias'
    ? `${e.sugerida_ausentes ?? 1} ${e.sugerida_ausentes === 1 ? 'camión no se presentó' : 'camiones no se presentaron'}`
    : e.sugerida_motivo === 'faltante' ? 'lo recibido es menos de lo despachado'
    : e.sugerida_motivo === 'anotada' ? 'causa anotada al cambiar o cancelar el envío'
    : '';
  return `${nombreCausaFalla(e.sugerida)}${e.sugerida_transportista ? ` (${e.sugerida_transportista})` : ''}${por ? ` · ${por}` : ''}`;
}

/** «En duda»: FCA cuyo destino no es El Alto, o un Incoterm de puerto con destino que no es frontera ni puerto. */
export function puntoEnDuda(incoterm: string | null | undefined, destino: { nombre: string; ciudad?: string | null; tipo?: string | null } | null): boolean {
  const i = (incoterm ?? '').toUpperCase();
  const lugar = `${destino?.nombre ?? ''} ${destino?.ciudad ?? ''}`;
  if (i === 'FCA') return !/el alto/i.test(lugar) && destino?.tipo !== 'frontera';
  if (['CPT', 'CIP', 'DAP'].includes(i)) return destino?.tipo === 'fabrica';
  return false;
}
