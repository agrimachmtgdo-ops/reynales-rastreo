/**
 * ERP · E1 · Tesorería (Plan Maestro v2; diseño Subframe «ERP - Tesorería» aprobado 2026-12-13).
 * Textos y cálculos puros de las pantallas Cuentas y cajas, Terceros, Conceptos y Centros de costo (una sola empresa).
 * Los permisos y las reglas viven en la base (20280201000100_erp_e1_base.sql); aquí solo se muestran.
 */

export type Moneda = 'USD' | 'BOB';
export type VistaTesoreria = 'cuentas' | 'terceros' | 'conceptos' | 'centros';

export const VISTAS: { clave: VistaTesoreria; texto: string }[] = [
  { clave: 'cuentas', texto: 'Cuentas y cajas' },
  { clave: 'terceros', texto: 'Terceros' },
  { clave: 'conceptos', texto: 'Conceptos' },
  { clave: 'centros', texto: 'Centros y plantas' },
];

export function vistaValida(v: string | undefined): VistaTesoreria {
  return VISTAS.some((x) => x.clave === v) ? (v as VistaTesoreria) : 'cuentas';
}

export const USO_CUENTA: Record<string, string> = {
  cobros: 'Cobros',
  pagos: 'Pagos',
  cobros_pagos: 'Cobros y pagos',
  pagos_menores: 'Pagos menores',
  otro: 'Otro uso',
};
export const TIPO_CUENTA: Record<string, string> = { corriente: 'Cuenta corriente', ahorro: 'Caja de ahorro', efectivo: 'Efectivo' };
export const ROL_TERCERO: Record<string, string> = {
  cliente: 'Cliente', proveedor: 'Proveedor', transportista: 'Transportista', cuadrilla: 'Cuadrilla',
};
export const CONDICION_TRIBUTARIA: Record<string, string> = {
  con_factura: 'Con factura', sin_factura: 'Sin factura', rau: 'RAU (agropecuario)', exterior: 'Exterior',
};
export const MEDIO_PAGO: Record<string, string> = {
  transferencia: 'Transferencia', cheque: 'Cheque', efectivo: 'Efectivo', qr: 'QR', deposito: 'Depósito',
};
export const TIPO_CONCEPTO: Record<string, string> = { ingreso: 'Ingreso', egreso: 'Egreso', neutro: 'Neutro' };
export const GRUPO_FLUJO: Record<string, string> = {
  operacion: 'Operación', inversion: 'Inversión', financiamiento: 'Financiamiento', sin_efecto: 'Sin efecto',
};

/** «Bs 1.234,50» o «$us 1.234,50». */
export function monto(n: number, moneda: Moneda): string {
  const cifra = n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  return `${moneda === 'USD' ? '$us' : 'Bs'} ${cifra}`;
}

/** «Cobros y pagos», o el valor tal cual si no se conoce. */
export const textoDe = (tabla: Record<string, string>, v: string | null | undefined, vacio = 'Por definir') =>
  v ? tabla[v] ?? v : vacio;

/** «Falta 1», «Faltan 2», «Completos». */
export function textoFaltan(n: number): string {
  if (n <= 0) return 'Completos';
  return n === 1 ? 'Falta 1' : `Faltan ${n}`;
}

/** Fecha AAAA-MM-DD → «31-dic-2026». */
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
export function fechaCorta(iso: string | null | undefined): string {
  if (!iso) return '—';
  const [a, m, d] = iso.slice(0, 10).split('-').map(Number);
  return `${d}-${MESES[(m ?? 1) - 1]}-${a}`;
}

export interface SaldoCuenta {
  moneda: Moneda;
  clase: 'banco' | 'caja';
  /** Saldo de apertura vigente; null = falta cargarlo (nunca se toma como cero). */
  saldo: number | null;
}

export interface TotalesMoneda {
  moneda: Moneda;
  total: number;
  bancos: number;
  cajas: number;
  /** Cuentas de esta moneda sin saldo cargado: el total está incompleto. */
  faltan: number;
}

/** Totales por moneda. Nunca suma monedas distintas; una cuenta sin saldo se cuenta aparte. */
export function totalesPorMoneda(cuentas: SaldoCuenta[]): TotalesMoneda[] {
  const orden: Moneda[] = ['USD', 'BOB'];
  return orden
    .map((moneda) => {
      const de = cuentas.filter((c) => c.moneda === moneda);
      return {
        moneda,
        total: Math.round(de.reduce((s, c) => s + (c.saldo ?? 0), 0) * 100) / 100,
        bancos: de.filter((c) => c.clase === 'banco').length,
        cajas: de.filter((c) => c.clase === 'caja').length,
        faltan: de.filter((c) => c.saldo === null).length,
      };
    })
    .filter((t) => t.bancos + t.cajas > 0);
}

/** Todo en Bs al tipo de cambio de referencia; null si no hay tipo de cambio y hay montos en USD. */
export function totalEnBs(totales: TotalesMoneda[], tc: number | null): number | null {
  let bs = 0;
  for (const t of totales) {
    if (t.moneda === 'BOB') bs += t.total;
    else if (t.total !== 0) {
      if (!tc) return null;
      bs += t.total * tc;
    }
  }
  return Math.round(bs * 100) / 100;
}

/** «1 cuenta bancaria y 2 cajas». */
export function textoCuentas(bancos: number, cajas: number): string {
  const b = bancos === 0 ? '' : bancos === 1 ? '1 cuenta bancaria' : `${bancos} cuentas bancarias`;
  const c = cajas === 0 ? '' : cajas === 1 ? '1 caja' : `${cajas} cajas`;
  return [b, c].filter(Boolean).join(' y ') || 'Sin cuentas';
}

/** Lee un monto escrito a mano: «6.400,50», «6400.50», «6,400.50», «6400». */
export function leerMonto(texto: string | null | undefined): number | null {
  if (!texto) return null;
  let t = texto.replace(/[^\d.,-]/g, '');
  if (!t || !/\d/.test(t)) return null;
  const coma = t.lastIndexOf(',');
  const punto = t.lastIndexOf('.');
  if (coma > punto) t = t.replace(/\./g, '').replace(',', '.');
  else if (punto > coma && coma >= 0) t = t.replace(/,/g, '');
  else if (punto >= 0 && coma < 0) {
    // Solo puntos: «45.650» (miles) si hay 3 cifras tras cada punto; si no, decimal.
    const partes = t.split('.');
    if (partes.length > 2 || (partes[1]?.length === 3)) t = partes.join('');
  } else if (coma >= 0 && punto < 0) {
    const partes = t.split(',');
    t = partes.length > 2 || partes[1]?.length === 3 ? partes.join('') : partes.join('.');
  }
  const n = Number(t);
  return Number.isFinite(n) ? Math.round(n * 100) / 100 : null;
}

// ---------------------------------------------------------------------------
// E2a · Libro de tesorería (diseño «Tesorería - E2 …» aprobado 2026-12-13). Reglas en
// 20280202000100_erp_e2a_libro.sql: aquí solo se arma lo que se muestra.
// ---------------------------------------------------------------------------

/** Pestañas de Tesorería: el libro y lo pendiente tienen página propia; el resto va con ?ver=. */
export type PestanaTesoreria = 'libro' | 'revisar' | 'pagar' | 'anticipos' | 'fondos' | 'caja-chica' | 'arqueo' | 'conciliar' | VistaTesoreria;
export const PESTANAS: { clave: PestanaTesoreria; texto: string; href: string }[] = [
  { clave: 'libro', texto: 'Libro', href: '/tesoreria/libro' },
  { clave: 'revisar', texto: 'Por revisar', href: '/tesoreria/revisar' },
  { clave: 'pagar', texto: 'Por pagar', href: '/tesoreria/pagar' },
  { clave: 'anticipos', texto: 'Anticipos', href: '/tesoreria/anticipos' },
  { clave: 'fondos', texto: 'Fondos por rendir', href: '/tesoreria/fondos' },
  { clave: 'caja-chica', texto: 'Caja chica', href: '/tesoreria/caja-chica' },
  { clave: 'arqueo', texto: 'Arqueo de caja', href: '/tesoreria/arqueo' },
  { clave: 'conciliar', texto: 'Conciliación', href: '/tesoreria/conciliar' },
  ...VISTAS.map((v) => ({ clave: v.clave, texto: v.texto, href: `/tesoreria?ver=${v.clave}` })),
];

export type EstadoOperacion = 'por_aprobar' | 'por_revisar' | 'confirmado' | 'rechazado' | 'anulado';
export const ESTADO_OPERACION: Record<EstadoOperacion, string> = {
  por_aprobar: 'Por aprobar', por_revisar: 'Por revisar', confirmado: 'Confirmado', rechazado: 'Devuelto', anulado: 'Anulado',
};
export const ORIGEN_OPERACION: Record<string, string> = {
  manual: 'Manual', cobranzas: 'Cobranzas', acopio: 'Acopio', estiba: 'Estiba', fletes: 'Fletes', cxp: 'Cuentas por pagar', fondos: 'Fondos y caja chica',
};

export interface FilaLibro {
  movimiento_id: string; operacion_id: string; numero: string; tipo: 'movimiento' | 'transferencia' | 'reversa';
  origen: string; estado: EstadoOperacion; fecha: string; fecha_valor: string | null; fecha_esperada: string | null;
  direccion: 'entra' | 'sale'; monto: number; moneda: Moneda; concepto_codigo: string; concepto_nombre: string;
  centro_codigo: string | null; tercero: string | null; referencia: string | null; nota: string | null; contraparte: string | null;
  tc: number | null; anulado: boolean; cuenta: boolean; reversa_de_numero: string | null; reversa_numero: string | null;
  motivo: string | null; registrado_por: string | null; comprobante: boolean; saldo_anterior: number;
}

export type FiltroLibro = 'todos' | 'revisar' | 'confirmar' | 'anulados';
export const FILTROS_LIBRO: { clave: FiltroLibro; texto: string }[] = [
  { clave: 'todos', texto: 'Todos' },
  { clave: 'revisar', texto: 'Por revisar' },
  { clave: 'confirmar', texto: 'Por confirmar' },
  { clave: 'anulados', texto: 'Anulados' },
];
export const filtroLibroValido = (v: string | undefined): FiltroLibro =>
  FILTROS_LIBRO.some((f) => f.clave === v) ? (v as FiltroLibro) : 'todos';

/** Línea que espera a otra persona (por aprobar o por revisar): se muestra, pero no suma. */
export const esPendiente = (f: Pick<FilaLibro, 'estado'>) => f.estado === 'por_aprobar' || f.estado === 'por_revisar';
/** Entrada de una transferencia que todavía no se ve en el banco. */
export const enTransito = (f: Pick<FilaLibro, 'fecha_valor' | 'anulado' | 'estado'>) =>
  f.fecha_valor === null && !f.anulado && f.estado !== 'rechazado';

export function filtrarLibro<T extends Pick<FilaLibro, 'estado' | 'tipo' | 'fecha_valor' | 'anulado'>>(filas: T[], filtro: FiltroLibro): T[] {
  if (filtro === 'revisar') return filas.filter(esPendiente);
  if (filtro === 'confirmar') return filas.filter((f) => esPendiente(f) || enTransito(f));
  if (filtro === 'anulados') return filas.filter((f) => f.estado === 'anulado' || f.tipo === 'reversa' || f.estado === 'rechazado');
  return filas;
}

const r2 = (n: number) => Math.round(n * 100) / 100;

export interface ResumenLibro {
  anterior: number; entradas: number; salidas: number; final: number;
  pendienteEntra: number; pendienteSale: number; transito: number;
  /** Saldo corrido de cada línea que suma; null en las que no suman. */
  saldos: (number | null)[];
}

/** Saldo corrido del período: solo suman las líneas confirmadas con fecha en el banco (cuenta = true). */
export function resumenLibro(filas: Pick<FilaLibro, 'cuenta' | 'direccion' | 'monto' | 'estado' | 'fecha_valor' | 'anulado'>[], anterior: number): ResumenLibro {
  let saldo = anterior;
  let entradas = 0;
  let salidas = 0;
  let pendienteEntra = 0;
  let pendienteSale = 0;
  let transito = 0;
  const saldos = filas.map((f) => {
    const m = Number(f.monto);
    if (f.cuenta) {
      if (f.direccion === 'entra') { entradas += m; saldo += m; } else { salidas += m; saldo -= m; }
      return r2(saldo);
    }
    if (esPendiente(f)) {
      if (f.direccion === 'entra') pendienteEntra += m; else pendienteSale += m;
    } else if (f.direccion === 'entra' && enTransito(f)) transito += m;
    return null;
  });
  return {
    anterior: r2(anterior), entradas: r2(entradas), salidas: r2(salidas), final: r2(saldo),
    pendienteEntra: r2(pendienteEntra), pendienteSale: r2(pendienteSale), transito: r2(transito), saldos,
  };
}

/** Monto que llega a la cuenta de destino (misma moneda: igual; cambio: × o ÷ el T/C en Bs por dólar). */
export function montoRecibido(monto: number | null, de: Moneda, a: Moneda, tc: number | null): number | null {
  if (monto === null || !(monto > 0)) return null;
  if (de === a) return r2(monto);
  if (!tc || !(tc > 0)) return null;
  return r2(de === 'USD' ? monto * tc : monto / tc);
}

/** Aviso del T/C escrito frente al de referencia: invertido o más de 3 % lejos. null si está bien. */
export function avisoTipoCambio(tc: number | null, referencia: number | null): string | null {
  if (!tc || !(tc > 0)) return null;
  if (tc < 1) return `El tipo de cambio ${tc} parece invertido: se escribe en Bs por dólar (por ejemplo 12,05).`;
  if (referencia && Math.abs(tc - referencia) / referencia > 0.03) {
    return `El tipo de cambio ${tc.toLocaleString('es-BO')} se aleja más de 3 % del de referencia (${referencia.toLocaleString('es-BO')}). Confírmelo antes de guardar.`;
  }
  return null;
}

export interface Limites { una_aprobacion: number; dos_aprobaciones: number; propietario: number }
export const LIMITES_INICIALES: Limites = { una_aprobacion: 1000, dos_aprobaciones: 20000, propietario: 100000 };

/** Qué control pide una salida de tantos Bs equivalentes (mismo cálculo que la base). */
export function controlSalida(equivalenteBs: number, l: Limites = LIMITES_INICIALES): { aprobaciones: 0 | 1 | 2; propietario: boolean; texto: string } {
  const miles = (n: number) => n.toLocaleString('es-BO', { maximumFractionDigits: 0 });
  if (equivalenteBs >= l.propietario) return { aprobaciones: 2, propietario: true, texto: `Desde Bs ${miles(l.propietario)}: dos aprobaciones, una del propietario.` };
  if (equivalenteBs >= l.dos_aprobaciones) return { aprobaciones: 2, propietario: false, texto: `Desde Bs ${miles(l.dos_aprobaciones)}: la aprueban dos personas distintas.` };
  if (equivalenteBs >= l.una_aprobacion) return { aprobaciones: 1, propietario: false, texto: `Desde Bs ${miles(l.una_aprobacion)}: la aprueba administración o gerencia.` };
  return { aprobaciones: 0, propietario: false, texto: 'Queda «Por revisar» hasta que otra persona lo compare con el comprobante.' };
}

/** «Falta 1 aprobación», «1 de 2 aprobaciones · falta el propietario». */
export function textoAprobaciones(hay: number, requeridas: number, propietario: boolean, hayPropietario = false): string {
  if (requeridas <= 0) return 'Revisar';
  if (hay >= requeridas) return 'Aprobado';
  if (requeridas === 1) return 'Aprobar';
  const base = hay === 0 ? 'Aprobar (2 personas)' : '2.ª aprobación';
  return propietario && !hayPropietario && hay === 1 ? `${base} · propietario` : base;
}

/** Primer día del mes de una fecha AAAA-MM-DD. */
export const inicioMes = (iso: string) => `${iso.slice(0, 7)}-01`;

/** Suma días a una fecha AAAA-MM-DD. */
export function sumarDias(iso: string, n: number): string {
  const d = new Date(`${iso}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/**
 * Período del libro: el primer día que acepta es el siguiente al corte.
 * Antes de esa fecha no se puede registrar (abierto = false) y el período por defecto es el del primer día.
 */
export function periodoLibro(hoy: string, corte: string | null, desde?: string | null, hasta?: string | null) {
  const inicio = corte ? sumarDias(corte, 1) : null;
  const abierto = !inicio || hoy >= inicio;
  const h = hasta ?? (abierto ? hoy : inicio!);
  const porMes = inicioMes(h);
  const d = desde ?? (inicio && porMes < inicio ? inicio : porMes);
  return { inicio, abierto, desde: d, hasta: h };
}

/** E2b · Cuenta o caja que un módulo (Acopio, Estiba) puede elegir para pagar. */
export interface CuentaPago { id: string; nombre: string; moneda: Moneda; clase: 'banco' | 'caja'; ultimos4: string | null }

/** Efectivo sale de una caja; transferencia, QR, depósito o cheque, de un banco. Siempre en la moneda del pago. */
export function cuentasDelMedio(cuentas: CuentaPago[], moneda: Moneda, medio: string): CuentaPago[] {
  const clase = medio === 'efectivo' ? 'caja' : 'banco';
  return cuentas.filter((c) => c.moneda === moneda && c.clase === clase);
}

export const nombreCuentaPago = (c: CuentaPago) =>
  `${c.nombre} · ${c.moneda === 'USD' ? 'USD' : 'Bs'}${c.ultimos4 ? ` ••••${c.ultimos4}` : ''}`;

/** Ruta de origen de cada módulo, para enlazar desde el libro y la bandeja. */
export const VER_EN_MODULO: Record<string, string> = {
  acopio: 'Ver en Acopio', estiba: 'Ver en Estiba', cobranzas: 'Ver en Cobranzas', cxp: 'Ver el pago o anticipo', fondos: 'Ver el fondo o la caja chica',
};

/** E3 · Billetes que se cuentan en un arqueo (las monedas se anotan como un total). */
export const BILLETES: Record<Moneda, number[]> = { BOB: [200, 100, 50, 20, 10], USD: [100, 50, 20, 10, 5, 2, 1] };

/** Total contado: billete × cantidad + monedas. Cantidades vacías o inválidas cuentan como cero. */
export function totalContado(cantidades: Record<string, string | number | undefined>, monedas: string | number | null | undefined): number {
  let total = 0;
  for (const [billete, v] of Object.entries(cantidades)) {
    const n = typeof v === 'number' ? v : Number(String(v ?? '').trim() || 0);
    if (Number.isInteger(n) && n > 0) total += Number(billete) * n;
  }
  const m = typeof monedas === 'number' ? monedas : leerMonto(String(monedas ?? ''));
  if (m && m > 0) total += m;
  return Math.round(total * 100) / 100;
}

/** Diferencia de un arqueo (contado − debería haber) y su nombre. */
export function resultadoArqueo(contado: number, esperado: number): { diferencia: number; texto: 'Cuadra' | 'Faltante' | 'Sobrante' } {
  const diferencia = Math.round((contado - esperado) * 100) / 100;
  return { diferencia, texto: Math.abs(diferencia) < 0.005 ? 'Cuadra' : diferencia < 0 ? 'Faltante' : 'Sobrante' };
}

export interface LineaConciliar { id: string; direccion: 'entra' | 'sale'; monto: number }
export interface PartidaConciliar { direccion: 'entra' | 'sale'; monto: number }

/**
 * Cuadre de una conciliación: libro + lo que está en el libro y no en el banco (con signo contrario)
 * + lo que está en el banco y no en el libro = lo que el extracto debería decir.
 */
export function cuadreConciliacion(saldoLibro: number, lineas: LineaConciliar[], marcados: Set<string>, partidas: PartidaConciliar[], extracto: number | null) {
  const r = (n: number) => Math.round(n * 100) / 100;
  const abiertas = lineas.filter((l) => !marcados.has(l.id));
  const libroNoBanco = r(abiertas.reduce((s, l) => s + (l.direccion === 'sale' ? l.monto : -l.monto), 0));
  const bancoNoLibro = r(partidas.reduce((s, p) => s + (p.direccion === 'entra' ? p.monto : -p.monto), 0));
  const debeDecir = r(saldoLibro + libroNoBanco + bancoNoLibro);
  const diferencia = extracto === null ? null : r(extracto - debeDecir);
  return { abiertas: abiertas.length, libroNoBanco, bancoNoLibro, debeDecir, diferencia, cuadra: diferencia !== null && Math.abs(diferencia) < 0.005 };
}

export const MOTIVO_ARQUEO: Record<string, string> = {
  cierre_dia: 'Cierre del día', cambio_custodio: 'Cambio de custodio', sorpresa: 'Arqueo sorpresa', otro: 'Otro',
};
