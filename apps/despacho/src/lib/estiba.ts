import { fechaBo } from './fechas.ts';
/**
 * Estiba por saco (Fase D2): semanas de lunes a domingo, unidades que se pagan por camión y textos.
 * Funciones puras (sin @reynales/shared) para poder probarlas con node --test.
 */

export type PresentacionEstiba = 'saco_50' | 'saco_40' | 'big_bag_1200' | 'granel';
export type Unidades = Partial<Record<PresentacionEstiba, number>>;
export type Tarifas = Partial<Record<PresentacionEstiba, number>>;
/** planta: personal propio en su horario, no cobra estiba. externa: cobra por saco. */
export type TipoCuadrilla = 'planta' | 'externa';
export const TEXTO_TIPO: Record<TipoCuadrilla, string> = { planta: 'Planta', externa: 'Externa' };

export const PRESENTACIONES_ESTIBA: { id: PresentacionEstiba; nombre: string; unidad: string; uno: string; tarifa: string }[] = [
  { id: 'saco_50', nombre: 'Saco de 50 kg', unidad: 'sacos de 50 kg', uno: 'saco de 50 kg', tarifa: 'Bs por saco' },
  { id: 'saco_40', nombre: 'Saco de 40 kg', unidad: 'sacos de 40 kg', uno: 'saco de 40 kg', tarifa: 'Bs por saco' },
  { id: 'big_bag_1200', nombre: 'Big bag', unidad: 'big bags', uno: 'big bag', tarifa: 'Bs por big bag' },
  { id: 'granel', nombre: 'Granel', unidad: 't a granel', uno: 't a granel', tarifa: 'Bs por tonelada' },
];

/** P1b: trabajo adicional (etiquetado, cosido, paletizado…) cobrado por saco o por camión. */
export type UnidadTrabajo = 'saco' | 'camion';
export const TEXTO_UNIDAD_TRABAJO: Record<UnidadTrabajo, string> = { saco: 'por saco', camion: 'por camión' };
export interface TrabajoHecho { nombre: string; unidad: UnidadTrabajo; cantidad: number; monto?: number | null }

/** Un trabajo de la semana: un camión de misión o, con «origen», una venta local o un trabajo interno (sin camión de misión). */
export interface CamionEstiba {
  asignacion_id: string | null; mision_id: string | null; mision: string; placa: string | null; fin_carga: string;
  origen?: 'camion' | 'venta_local' | 'interno'; origen_id?: string | null; nota_id?: string | null;
  unidades: Unidades; monto?: number | null;
  /** P1b: trabajos adicionales de esta cuadrilla en el camión y los montos por separado (solo quien ve costos). */
  trabajos?: TrabajoHecho[]; base?: number | null; monto_trabajos?: number | null;
  /** Relevo: nombre de la otra cuadrilla que cargó el mismo camión. */
  compartido_con?: string | null;
}
export interface AjusteEstiba { id: string; monto: number; motivo: string; creado_en: string; tipo?: TipoAjuste | null }
/** P4: tipo del ajuste. Los descuentos con tipo siempre restan; el extra siempre suma; «otro» lleva el signo que se escriba. */
export type TipoAjuste = 'extra' | 'sacos_rotos' | 'faltante' | 'multa' | 'otro';
export const TIPOS_AJUSTE: { id: TipoAjuste; nombre: string; ayuda: string }[] = [
  { id: 'sacos_rotos', nombre: 'Descuento por sacos rotos', ayuda: 'Resta el monto.' },
  { id: 'faltante', nombre: 'Descuento por faltante', ayuda: 'Resta el monto.' },
  { id: 'multa', nombre: 'Multa', ayuda: 'Resta el monto.' },
  { id: 'extra', nombre: 'Extra (suma)', ayuda: 'Suma el monto.' },
  { id: 'otro', nombre: 'Otro', ayuda: 'Positivo suma; con «-» resta.' },
];
const NOMBRE_AJUSTE: Record<TipoAjuste, string> = { extra: 'Extra', sacos_rotos: 'Descuento por sacos rotos', faltante: 'Descuento por faltante', multa: 'Multa', otro: 'Otro' };
/** «Multa: llegó tarde» · «Extra: descarga de urea» · «Descuento: …» (ajustes anteriores a P4 no tienen tipo). */
export function textoAjuste(a: Pick<AjusteEstiba, 'monto' | 'motivo' | 'tipo'>): string {
  const nombre = a.tipo && a.tipo !== 'otro' ? NOMBRE_AJUSTE[a.tipo] : Number(a.monto) > 0 ? 'Extra' : 'Descuento';
  return `${nombre}: ${a.motivo}`;
}
/** Monto con el signo que tendrá según el tipo (el servidor aplica la misma regla). */
export function montoConTipo(monto: number, tipo: TipoAjuste): number {
  if (tipo === 'extra') return Math.abs(monto);
  if (tipo === 'otro') return monto;
  return -Math.abs(monto);
}
/** P4: anticipo entregado durante la semana; se descuenta en la liquidación de esa semana. */
export interface AnticipoEstiba {
  id: string; numero: string; fecha: string; monto: number; medio: MedioPago; referencia: string | null;
  recibio: string; recibio_ci: string; nota: string | null; supera_tope: boolean; creado_por: string | null;
  anulado_en: string | null; anulado_por: string | null; motivo_anulacion: string | null;
  /** I1: ya tiene la foto del recibo firmado (si no, está «por firmar»). */
  comprobante?: boolean;
  /** C3: anticipo grande que espera aprobación (no se descuenta ni se entrega todavía); quien lo registró no puede aprobarlo. */
  por_aprobar?: boolean; puede_aprobar?: boolean; aprobado_en?: string | null; aprobado_por?: string | null;
}
/** Estado de un anticipo para la pantalla: anulado, por aprobar, por firmar (sin foto) o firmado. */
export type EstadoAnticipo = 'anulado' | 'por_aprobar' | 'por_firmar' | 'firmado';
export function estadoAnticipo(a: Pick<AnticipoEstiba, 'anulado_en' | 'por_aprobar' | 'comprobante'>): EstadoAnticipo {
  if (a.anulado_en) return 'anulado';
  if (a.por_aprobar) return 'por_aprobar';
  return a.comprobante === false ? 'por_firmar' : 'firmado';
}
/** M5: lo disponible para anticipos según la base (80 % del acumulado menos lo ya dado, también lo por aprobar). */
export interface DisponibleAnticipo {
  acumulado: number; anticipos: number; por_aprobar: number; tope: number; disponible: number; aprobar_desde: number; mitad: number;
}
/** C3: ¿este anticipo nuevo pasaría a aprobación? Más del monto fijado o, con los anteriores, más de la mitad del acumulado. */
export const pasaAAprobacion = (monto: number, d: Pick<DisponibleAnticipo, 'anticipos' | 'por_aprobar' | 'aprobar_desde' | 'mitad'>) =>
  monto > d.aprobar_desde || d.anticipos + d.por_aprobar + monto > d.mitad;
/** Decisión 5: los anticipos de la semana no deberían pasar el 80 % de lo ya cargado. */
export const TOPE_ANTICIPO = 0.8;
export const topeAnticipo = (cargado: number) => Math.round(Math.max(cargado, 0) * TOPE_ANTICIPO * 100) / 100;
export const anticiposVigentes = (lista: AnticipoEstiba[] | null | undefined) => (lista ?? []).filter((a) => !a.anulado_en);
/** P2: estado de la semana de una cuadrilla. Abierta → Cerrada (gerencia o admin) → Aprobada (la otra persona: gerencia o admin) → Pagada. */
export type EstadoEstiba = 'abierta' | 'cerrada' | 'aprobada' | 'pagada';
export const TEXTO_ESTADO: Record<EstadoEstiba, string> = { abierta: 'Abierta', cerrada: 'Cerrada', aprobada: 'Aprobada', pagada: 'Pagada' };
export const PASOS_ESTADO: EstadoEstiba[] = ['abierta', 'cerrada', 'aprobada', 'pagada'];
/** P2: cambio hecho después de cerrar una semana, que se paga (o descuenta) en la siguiente. */
export interface DiferenciaEstiba { semana_origen: string; placa: string | null; mision: string | null; monto: number; motivo: string | null }
export interface CuadrillaLiquidacion {
  cuadrilla_id: string; nombre: string; jefe: string; tipo?: TipoCuadrilla; camiones: number; /** Ventas locales y trabajos internos de la semana. */ locales?: number; unidades: Unidades; sin_tarifa: boolean;
  detalle: CamionEstiba[]; monto?: number | null; monto_trabajos?: number | null; ajustes?: AjusteEstiba[] | null; total?: number | null;
  pagada_en?: string | null; pagada_por?: string | null;
  /** P2: estado y quién cerró/aprobó; con la semana cerrada el detalle viene congelado. */
  estado?: EstadoEstiba; congelada?: boolean;
  cerrada_en?: string | null; cerrada_por?: string | null; aprobada_en?: string | null; aprobada_por?: string | null;
  puede_aprobar?: boolean;
  /** Diferencias de semanas anteriores que entran en esta (solo quien ve costos). */
  diferencias?: DiferenciaEstiba[] | null;
  /** Con la semana cerrada: cambios posteriores que todavía no pasaron a otra semana. */
  cambios_despues?: number | null;
  /** P3: pago vigente y pagos anulados (solo quien ve costos). */
  pago?: PagoEstiba | null;
  anulados?: PagoAnulado[] | null;
  /** P4: anticipos de la semana (vigentes y anulados), su suma vigente, saldo en contra que viene de semanas
   *  anteriores (≤ 0) y saldo en contra que deja esta semana (≤ 0; pasa a la siguiente). Solo quien ve costos. */
  anticipos?: AnticipoEstiba[] | null;
  anticipos_bs?: number | null;
  saldo_anterior?: number | null;
  saldo?: number | null;
  saldo_llevado?: boolean | null;
}

/** P3: medios de pago (decisión 2). */
export type MedioPago = 'efectivo' | 'transferencia' | 'qr';
export const MEDIOS_PAGO: { id: MedioPago; nombre: string }[] = [
  { id: 'efectivo', nombre: 'Efectivo' },
  { id: 'transferencia', nombre: 'Transferencia' },
  { id: 'qr', nombre: 'QR' },
];
export const TEXTO_MEDIO: Record<MedioPago, string> = { efectivo: 'Efectivo', transferencia: 'Transferencia', qr: 'QR' };
export interface PagoEstiba {
  id: string; numero: string | null; fecha_pago: string | null; medio: MedioPago | null; referencia: string | null;
  recibio: string | null; recibio_ci: string | null; comprobante: boolean; nota: string | null;
  total: number; pagada_en: string; pagada_por: string | null;
  /** M3: nombre y jefe de la cuadrilla el día del pago (el recibo reimpreso no cambia si se renombra). */
  cuadrilla_nombre?: string | null; cuadrilla_jefe?: string | null; comprobante_subido_en?: string | null;
}

/** Los cuatro pasos de la semana de una cuadrilla, con quién hace cada uno (diseño v5). */
export type EstadoPasoEstiba = 'hecho' | 'actual' | 'pendiente';
export interface PasoEstiba { id: 'cargando' | 'cerrar' | 'aprobar' | 'pagar'; titulo: string; quien: string; estado: EstadoPasoEstiba }
export function pasosSemana(estado: EstadoEstiba, terminada: boolean): PasoEstiba[] {
  const i = estado === 'abierta' ? (terminada ? 1 : 0) : estado === 'cerrada' ? 2 : estado === 'aprobada' ? 3 : 4;
  const base: Omit<PasoEstiba, 'estado'>[] = [
    { id: 'cargando', titulo: terminada || estado !== 'abierta' ? 'Cargó' : 'Cargando', quien: 'almacén' },
    { id: 'cerrar', titulo: 'Cerrar', quien: 'gerencia o administrador' },
    { id: 'aprobar', titulo: 'Aprobar', quien: 'otra persona' },
    { id: 'pagar', titulo: 'Pagar', quien: 'gerencia o administrador' },
  ];
  return base.map((p, n) => ({ ...p, estado: n < i ? 'hecho' : n === i ? 'actual' : 'pendiente' }));
}

/** C1: lo que quedó de semanas anteriores (pendientes_estiba). Sin el permiso de dinero solo llegan los camiones sin cuadrilla. */
export interface CamionPendiente { asignacion_id: string; placa: string | null; mision: string | null; fin_carga: string }
export interface CuadrillaPendiente { cuadrilla_id: string; nombre: string; monto: number | null; camiones?: number; locales?: number; puede_aprobar?: boolean }
export interface SemanaPendiente {
  semana: string; sin_cuadrilla: CamionPendiente[]; por_cerrar: CuadrillaPendiente[]; por_aprobar: CuadrillaPendiente[]; por_pagar: CuadrillaPendiente[];
}
export interface ReciboPendiente { tipo: 'anticipo' | 'pago'; id: string; numero: string | null; semana: string; cuadrilla_id: string; nombre: string; monto: number }
export interface AnticipoPendiente { id: string; numero: string; semana: string; cuadrilla_id: string; nombre: string; monto: number; puede_aprobar: boolean }
export interface Pendientes { semanas: SemanaPendiente[]; anticipos_por_aprobar: AnticipoPendiente[] | null; por_firmar: ReciboPendiente[] | null }

/** Una línea por semana pendiente: «3 camiones sin cuadrilla · 1 por cerrar (Bs 2.037) · 1 por pagar». */
export function textoSemanaPendiente(s: SemanaPendiente): string {
  const partes: string[] = [];
  const n = (k: number, uno: string, varios: string) => `${k} ${k === 1 ? uno : varios}`;
  if (s.sin_cuadrilla.length) partes.push(`${n(s.sin_cuadrilla.length, 'camión', 'camiones')} sin cuadrilla (${s.sin_cuadrilla.map((c) => c.placa ?? c.mision ?? 'camión').join(', ')})`);
  const suma = (l: CuadrillaPendiente[]) => l.reduce((x, c) => x + Number(c.monto ?? 0), 0);
  const grupo = (l: CuadrillaPendiente[], que: string) => {
    if (!l.length) return;
    const monto = suma(l);
    partes.push(`${l.map((c) => c.nombre).join(', ')} por ${que}${monto > 0 ? ` (${bs(monto)})` : ''}`);
  };
  grupo(s.por_cerrar, 'cerrar');
  grupo(s.por_aprobar, 'aprobar');
  grupo(s.por_pagar, 'pagar');
  return partes.join(' · ');
}
export interface PagoAnulado { id: string; numero: string | null; total: number; anulado_en: string; anulado_por: string | null; motivo: string | null }

const UNIDADES_L = ['', 'uno', 'dos', 'tres', 'cuatro', 'cinco', 'seis', 'siete', 'ocho', 'nueve', 'diez', 'once', 'doce', 'trece', 'catorce',
  'quince', 'dieciséis', 'diecisiete', 'dieciocho', 'diecinueve', 'veinte', 'veintiuno', 'veintidós', 'veintitrés', 'veinticuatro', 'veinticinco',
  'veintiséis', 'veintisiete', 'veintiocho', 'veintinueve'];
const DECENAS_L = ['', '', '', 'treinta', 'cuarenta', 'cincuenta', 'sesenta', 'setenta', 'ochenta', 'noventa'];
const CENTENAS_L = ['', 'ciento', 'doscientos', 'trescientos', 'cuatrocientos', 'quinientos', 'seiscientos', 'setecientos', 'ochocientos', 'novecientos'];

function hasta999(n: number): string {
  if (n === 0) return '';
  if (n === 100) return 'cien';
  const c = Math.floor(n / 100);
  const r = n % 100;
  const partes: string[] = [];
  if (c) partes.push(CENTENAS_L[c]!);
  if (r < 30) { if (r) partes.push(UNIDADES_L[r]!); }
  else partes.push(DECENAS_L[Math.floor(r / 10)]! + (r % 10 ? ` y ${UNIDADES_L[r % 10]}` : ''));
  return partes.join(' ');
}

/** Entero en letras (hasta 999.999.999): 852 → «ochocientos cincuenta y dos». */
export function enLetras(n: number): string {
  const e = Math.floor(Math.abs(n));
  if (e === 0) return 'cero';
  const millones = Math.floor(e / 1_000_000);
  const miles = Math.floor((e % 1_000_000) / 1000);
  const resto = e % 1000;
  const partes: string[] = [];
  if (millones) partes.push(millones === 1 ? 'un millón' : `${hasta999(millones).replace(/uno$/, 'un')} millones`);
  if (miles) partes.push(miles === 1 ? 'mil' : `${hasta999(miles).replace(/uno$/, 'ún').replace(/veintiún$/, 'veintiún')} mil`);
  if (resto) partes.push(hasta999(resto));
  return partes.join(' ').replace(/ ún mil/, ' un mil');
}

/** «Son: ochocientos cincuenta y dos 00/100 bolivianos». */
export function montoEnLetras(bsMonto: number): string {
  const centavos = Math.round(Math.abs(bsMonto) * 100);
  const entero = Math.floor(centavos / 100);
  return `${enLetras(entero)} ${String(centavos % 100).padStart(2, '0')}/100 bolivianos`;
}

/** Sacos (no granel) de unas unidades, para el recibo. */
export const sacosDe = (u: Unidades) => (u.saco_50 ?? 0) + (u.saco_40 ?? 0) + (u.big_bag_1200 ?? 0);

/** Estado de una cuadrilla (las liquidaciones anteriores a P2 traen solo pagada_en). */
export const estadoDe = (c: Pick<CuadrillaLiquidacion, 'estado' | 'pagada_en'>): EstadoEstiba => c.estado ?? (c.pagada_en ? 'pagada' : 'abierta');
export const sumaDiferencias = (c: Pick<CuadrillaLiquidacion, 'diferencias'>) =>
  Math.round((c.diferencias ?? []).reduce((s, d) => s + Number(d.monto), 0) * 100) / 100;

/**
 * ¿Se puede cerrar la semana de esta cuadrilla? Solo quien ve costos, cuadrilla externa, semana terminada,
 * todavía abierta, con todas las tarifas y sin camiones sin cuadrilla en la semana.
 */
/** Camiones sin cuadrilla ya no traban el cierre de las demás cuadrillas (C2): se asignan aparte. */
export function motivoNoCierra(c: CuadrillaLiquidacion, terminada: boolean): string | null {
  if (c.tipo === 'planta') return 'La cuadrilla de planta no cobra estiba.';
  if (estadoDe(c) !== 'abierta') return 'Ya está cerrada.';
  if (!terminada) return 'La semana todavía no terminó (se cierra desde el lunes siguiente).';
  if (c.sin_tarifa) return 'Falta una tarifa de esta semana.';
  return null;
}
export interface Liquidacion {
  semana: string; ve_montos: boolean; tarifas: Tarifas | null; obligatoria: boolean;
  /** P1b: alguna tarifa cambió a mitad de semana (cada camión usa la del día de su cierre). */
  tarifa_cambia?: boolean;
  cuadrillas: CuadrillaLiquidacion[]; sin_cuadrilla: CamionEstiba[];
}

const DIA = 86_400_000;
export const sumarDias = (f: string, d: number) => new Date(Date.parse(`${f}T00:00:00Z`) + d * DIA).toISOString().slice(0, 10);

/** Lunes de la semana de una fecha (AAAA-MM-DD). */
export function lunesDe(f: string): string {
  const dow = new Date(`${f}T00:00:00Z`).getUTCDay(); // 0 = domingo
  return sumarDias(f, -((dow + 6) % 7));
}

/** «23/11/2026 al 29/11/2026». */
export const textoSemana = (lunes: string): string => `${fechaBo(lunes)} al ${fechaBo(sumarDias(lunes, 6))}`;

/** ¿Se puede pagar? Solo cuando la semana ya terminó (desde el lunes siguiente). */
export const semanaTerminada = (lunes: string, hoy: string) => sumarDias(lunes, 7) <= hoy;

/**
 * Unidades que se pagan por un camión (igual que unidades_estiba en la base): los sacos contados al
 * cierre, repartidos según los lotes; la diferencia del conteo va a la presentación con más unidades.
 * Granel en toneladas según los lotes.
 */
export function unidadesEstiba(lotes: { presentacion: string; unidades: number | null; kg: number }[], contados: number | null): Unidades {
  const porP = new Map<PresentacionEstiba, { u: number; kg: number }>();
  for (const l of lotes) {
    const p = l.presentacion as PresentacionEstiba;
    const x = porP.get(p) ?? { u: 0, kg: 0 };
    x.u += Number(l.unidades ?? 0);
    x.kg += Number(l.kg ?? 0);
    porP.set(p, x);
  }
  const orden: PresentacionEstiba[] = ['saco_50', 'saco_40', 'big_bag_1200'];
  const sacos = orden.filter((p) => porP.has(p)).sort((a, b) => porP.get(b)!.u - porP.get(a)!.u || orden.indexOf(a) - orden.indexOf(b));
  const total = sacos.reduce((s, p) => s + porP.get(p)!.u, 0);
  const r: Unidades = {};
  sacos.forEach((p, i) => { r[p] = porP.get(p)!.u + (i === 0 ? (contados ?? total) - total : 0); });
  if (porP.has('granel')) r.granel = Math.round(porP.get('granel')!.kg) / 1000;
  return r;
}

/** Monto en Bs de unas unidades; null si falta la tarifa de alguna presentación con unidades. */
export function montoEstiba(u: Unidades, t: Tarifas): number | null {
  let s = 0;
  for (const [p, n] of Object.entries(u) as [PresentacionEstiba, number][]) {
    if (!n) continue;
    const tarifa = t[p];
    if (tarifa == null) return null;
    s += n * tarifa;
  }
  return Math.round(s * 100) / 100;
}

export const cifra = (n: number, dec = 0) => n.toLocaleString('es-BO', { minimumFractionDigits: dec, maximumFractionDigits: dec });
export const bs = (n: number | null | undefined, dec = 2) => (n == null ? '—' : `Bs ${cifra(n, dec)}`);

/** «580 sacos de 50 kg · 24 big bags · 26 t a granel». */
export function textoUnidades(u: Unidades): string {
  const partes = PRESENTACIONES_ESTIBA.filter((p) => u[p.id]).map((p) => {
    const n = u[p.id]!;
    return p.id === 'granel' ? `${cifra(n, n % 1 ? 1 : 0)} t a granel` : `${cifra(n)} ${n === 1 ? p.uno : p.unidad}`;
  });
  return partes.length ? partes.join(' · ') : 'sin lotes';
}

/** Suma unidades de varios camiones. */
export function sumarUnidades(lista: Unidades[]): Unidades {
  const r: Unidades = {};
  for (const u of lista) for (const [p, n] of Object.entries(u) as [PresentacionEstiba, number][]) r[p] = (r[p] ?? 0) + Number(n);
  return r;
}

/**
 * Relevo de cuadrilla (igual que reparto_estiba en la base). M4: solo para la vista previa del formulario de cierre,
 * antes de guardar; lo guardado se muestra con reparto_camion_estiba (las pruebas 331 y estiba.test usan los mismos casos).
 * La primera se lleva `sacosPrimera`
 * repartidos entre presentaciones en la proporción de los lotes (la última presentación ajusta para
 * que sumen justo); la segunda, el resto. El granel va entero a la segunda (la que cerró la carga).
 */
export function repartoRelevo(u: Unidades, sacosPrimera: number): { primera: Unidades; segunda: Unidades } {
  const orden: PresentacionEstiba[] = ['saco_50', 'saco_40', 'big_bag_1200'];
  const conSacos = orden.filter((p) => (u[p] ?? 0) > 0);
  const total = conSacos.reduce((s, p) => s + (u[p] ?? 0), 0);
  const k = Math.max(0, Math.min(sacosPrimera, total));
  const primera: Unidades = {};
  const segunda: Unidades = {};
  let asignados = 0;
  conSacos.forEach((p, i) => {
    const n = u[p] ?? 0;
    let q = i === conSacos.length - 1 ? k - asignados : Math.round((n * k) / total);
    q = Math.max(0, Math.min(n, q));
    asignados += q;
    if (q > 0) primera[p] = q;
    if (n - q > 0) segunda[p] = n - q;
  });
  if (u.granel) segunda.granel = u.granel;
  return { primera, segunda };
}

/** Monto de una cuadrilla: las de planta no cobran estiba (Bs 0). */
export const montoCuadrilla = (u: Unidades, t: Tarifas, tipo: TipoCuadrilla | null | undefined) => (tipo === 'planta' ? 0 : montoEstiba(u, t));

/**
 * Cifras de la semana (P1 del plan de pago a cuadrillas):
 *  - camiones distintos: un camión con relevo aparece en dos cuadrillas, pero cuenta una vez;
 *  - «Pagadas» y «Por pagar» solo cuentan cuadrillas externas (la de planta no cobra);
 *  - los camiones sin cuadrilla se estiman a la tarifa vigente (null si falta alguna tarifa).
 */
export function resumenSemana(cuadrillas: CuadrillaLiquidacion[], sinCuadrilla: CamionEstiba[], tarifas: Tarifas) {
  const ids = new Set<string>();
  const locales = new Set<string>();
  for (const d of [...cuadrillas.flatMap((c) => c.detalle), ...sinCuadrilla]) {
    if (d.asignacion_id) ids.add(d.asignacion_id);
    else if (d.origen_id) locales.add(d.origen_id);
  }
  // Unidades por camión, sin duplicar el relevo: se suman las partes de cada cuadrilla más los sin cuadrilla.
  const unidades = sumarUnidades([...cuadrillas.map((c) => c.unidades), ...sinCuadrilla.map((c) => c.unidades)]);
  const externas = cuadrillas.filter((c) => c.tipo !== 'planta');
  const pagadas = externas.filter((c) => estadoDe(c) === 'pagada');
  const unidadesSin = sumarUnidades(sinCuadrilla.map((c) => c.unidades));
  return {
    camiones: ids.size,
    locales: locales.size,
    unidades,
    externas: externas.length,
    pagadas: pagadas.length,
    pagado: pagadas.reduce((s, c) => s + Number(c.total ?? 0), 0),
    total: externas.reduce((s, c) => s + Number(c.total ?? 0), 0),
    porPagar: externas.filter((c) => estadoDe(c) !== 'pagada').reduce((s, c) => s + Number(c.total ?? 0), 0),
    porAprobar: externas.filter((c) => estadoDe(c) === 'cerrada').length,
    listas: externas.filter((c) => estadoDe(c) === 'aprobada').length,
    abiertas: externas.filter((c) => estadoDe(c) === 'abierta').length,
    unidadesSinCuadrilla: unidadesSin,
    // La base calcula cada camión con la tarifa de su día y sus trabajos; si no vino, se estima con las tarifas dadas.
    estimadoSinCuadrilla: !sinCuadrilla.length ? 0
      : sinCuadrilla.every((c) => c.monto !== undefined)
        ? (sinCuadrilla.some((c) => c.monto == null) ? null : Math.round(sinCuadrilla.reduce((s, c) => s + Number(c.monto), 0) * 100) / 100)
        : montoEstiba(unidadesSin, tarifas),
  };
}

/** «3 camiones · 2 ventas locales o trabajos»: lo que hizo una cuadrilla en la semana. */
export function textoHechos(camiones: number, locales = 0): string {
  const c = `${camiones} ${camiones === 1 ? 'camión' : 'camiones'}`;
  if (!locales) return c;
  const l = `${locales} ${locales === 1 ? 'trabajo local' : 'trabajos locales'}`;
  return camiones ? `${c} · ${l}` : l;
}
/** Cómo se nombra un trabajo de la semana: la placa del camión o «Venta local NV-…». */
export const nombreTrabajo = (d: Pick<CamionEstiba, 'origen' | 'placa' | 'mision'>) =>
  (d.origen === 'venta_local' ? `Venta local ${d.mision}` : d.origen === 'interno' ? 'Trabajo interno' : d.placa ?? 'Camión');

/** «Etiquetado 600 sacos · Paletizado». */
export function textoTrabajos(t: TrabajoHecho[] | null | undefined): string {
  return (t ?? []).map((x) => (x.unidad === 'saco' ? `${x.nombre} ${cifra(x.cantidad)} ${x.cantidad === 1 ? 'saco' : 'sacos'}` : x.nombre)).join(' · ');
}

/**
 * Monto de trabajos adicionales (igual que calcular_estiba): cantidad × precio de cada trabajo; la planta
 * no cobra. null si falta el precio de alguno.
 */
export function montoTrabajos(t: { trabajo_id: string; cantidad: number }[], precios: Record<string, number>, tipo?: TipoCuadrilla | null): number | null {
  if (tipo === 'planta') return 0;
  let s = 0;
  for (const x of t) {
    const p = precios[x.trabajo_id];
    if (p == null) return null;
    s += x.cantidad * p;
  }
  return Math.round(s * 100) / 100;
}

/** Fecha AAAA-MM-DD en Bolivia de un instante (el día con cuya tarifa se paga el camión). */
export const fechaBolivia = (iso: string) => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/La_Paz' }).format(new Date(iso));

/** Tarifas vigentes en una fecha, como las devuelve tarifas_estiba_en. */
export interface TarifasEn { presentaciones: Tarifas; trabajos: Record<string, number> }
