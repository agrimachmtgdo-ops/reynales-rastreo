/**
 * Venta local · VL2: textos y cálculos de las pantallas de la nota de venta. Las reglas (numeración por planta, precio de
 * lista, descuento máximo, crédito, cobro) viven en la base: supabase/migrations/20280328000100_venta_local_vl1.sql.
 * Aquí solo se calcula lo que el vendedor ve mientras escribe; la base vuelve a calcular todo al guardar.
 */
import { leerMonto } from './erp.ts';

export const ESTADOS_NOTA: Record<string, string> = {
  por_aprobar: 'Por aprobar', por_cobrar: 'Por cobrar', lista: 'Lista para cargar', cargada: 'Cargada', salio: 'Salió',
  rechazada: 'Rechazada', anulada: 'Anulada',
};

/** Tono del chip del estado (los tonos de Controles.tsx). */
export function tonoNota(estado: string): 'neutral' | 'espera' | 'error' | 'ok' {
  if (estado === 'por_aprobar' || estado === 'por_cobrar') return 'espera';
  if (estado === 'lista' || estado === 'cargada' || estado === 'salio') return 'ok';
  if (estado === 'rechazada') return 'error';
  return 'neutral';
}

export const PRESENTACIONES: Record<string, string> = { saco_50: 'Saco 50 kg', saco_40: 'Saco 40 kg', big_bag_1200: 'Big bag 1.200 kg', granel: 'A granel, por kg' };
/** En qué se cuenta la línea: sacos (o big bags), o kilos si se vende a granel (descarte de soya). */
export const unidadVenta = (presentacion: string | null | undefined) => (presentacion === 'granel' ? 'kg' : 'sacos');
/** Sacos de una nota en la lista; una nota solo a granel no tiene sacos. */
export const sacosNota = (sacos: number) => (sacos > 0 ? sacos.toLocaleString('es-BO') : 'a granel');

/**
 * Clave para cruzar el disponible de almacén con la lista de precios: el catálogo trae la presentación en texto
 * libre («Sacos de 50 kg») y los lotes en código (saco_50). Ambos se llevan al código, igual que
 * public.presentacion_codigo() en la base.
 */
export function clavePresentacion(productoId: string, presentacion: string | null | undefined): string {
  const t = (presentacion ?? '').trim().toLowerCase();
  let codigo = t;
  if (t in PRESENTACIONES) codigo = t;
  else if (t.includes('big') || t.includes('1200') || t.includes('1.200')) codigo = 'big_bag_1200';
  else if (/\b40\b/.test(t)) codigo = 'saco_40';
  else if (/\b50\b/.test(t)) codigo = 'saco_50';
  return `${productoId}|${codigo}`;
}
export const MODALIDADES: Record<string, string> = { retiro: 'Retiro en planta', entrega: 'Entrega en destino' };
export const MEDIOS_COBRO: Record<string, string> = { efectivo: 'Efectivo', qr: 'QR', transferencia: 'Transferencia' };
export const RAZONES: Record<string, string> = {
  descuento: 'Descuento mayor al permitido', credito: 'Crédito mayor a lo disponible', credito_sin_limite: 'Cliente sin límite de crédito', credito_vencido: 'Cliente con deuda vencida',
};

/** Situación de crédito del cliente (vl_credito_clientes). limite y libre en nulo: gerencia no le fijó límite. */
export type CreditoCliente = { limite: number | null; deuda: number; vencido: number; vencido_usd: number; libre: number | null; en_espera: number };
export const SIN_CREDITO: CreditoCliente = { limite: null, deuda: 0, vencido: 0, vencido_usd: 0, libre: null, en_espera: 0 };
export function leerCreditos(filas: unknown): Record<string, CreditoCliente> {
  const n = (v: unknown) => (v === null || v === undefined ? null : Number(v));
  return Object.fromEntries(((filas ?? []) as Record<string, unknown>[]).map((f) => [String(f.tercero_id), {
    limite: n(f.limite), deuda: n(f.deuda) ?? 0, vencido: n(f.vencido) ?? 0, vencido_usd: n(f.vencido_usd) ?? 0, libre: n(f.libre), en_espera: n(f.en_espera) ?? 0,
  }]));
}
/** Por qué una venta a crédito tendría que autorizarla gerencia (mismas reglas que vl_nota_registrar, que decide al guardar). Vacío: sigue directo. */
export function razonesCredito(c: CreditoCliente, total: number): string[] {
  const r: string[] = [];
  if (c.limite === null) r.push('credito_sin_limite');
  else if (c.deuda + total > c.limite + 0.009) r.push('credito');
  if (c.vencido > 0.009 || c.vencido_usd > 0.009) r.push('credito_vencido');
  return r;
}
/** Condición de pago de una nota, con el crédito que todavía espera autorización bien distinto del autorizado. */
export const condicionPago = (n: { forma_pago: string; plazo_dias: number; estado: string }) =>
  `${textoPago(n.forma_pago, n.plazo_dias)}${n.forma_pago === 'credito' && n.estado === 'por_aprobar' ? ' · por autorizar' : ''}`;

/** Hasta cuántos productos lleva una nota (igual que la base). */
export const MAX_LINEAS = 10;

export interface YoVl {
  ve: boolean; vende: boolean; cobra: boolean; aprueba: boolean; carga: boolean; porteria: boolean; configura: boolean;
  fija_precios: boolean; descuento_max: number;
}
export const SIN_VL: YoVl = {
  ve: false, vende: false, cobra: false, aprueba: false, carga: false, porteria: false, configura: false, fija_precios: false, descuento_max: 5,
};
export function leerYoVl(data: unknown): YoVl {
  if (!data || typeof data !== 'object') return SIN_VL;
  const d = data as Partial<Record<keyof YoVl, unknown>>;
  const s = (k: keyof YoVl) => d[k] === true;
  const max = Number(d.descuento_max);
  return {
    ve: s('ve'), vende: s('vende'), cobra: s('cobra'), aprueba: s('aprueba'), carga: s('carga'), porteria: s('porteria'),
    configura: s('configura'), fija_precios: s('fija_precios'), descuento_max: Number.isFinite(max) && max >= 0 ? max : 5,
  };
}

const r2 = (n: number) => Math.round(n * 100) / 100;

/** Una línea de la nota: descuento frente a la lista (0 si el precio es igual o mayor) e importe, como los calcula la base. */
export function calcularLinea(lista: number | null, precio: number | null, sacos: number | null) {
  const p = precio !== null && precio > 0 ? r2(precio) : lista;
  const s = sacos !== null && sacos > 0 ? Math.floor(sacos) : 0;
  const descuento = lista && p !== null && p < lista ? r2(((lista - p) / lista) * 100) : 0;
  return { precio: p, descuento, importe: p !== null ? r2(s * p) : 0, importeLista: lista !== null ? r2(s * lista) : 0 };
}

export type LineaEscrita = { lista: number | null; precio: number | null; sacos: number | null };

/** Total, total a precio de lista, mayor descuento y si gerencia debe aprobar por descuento. */
export function resumenNota(lineas: LineaEscrita[], descuentoMax: number) {
  let total = 0;
  let totalLista = 0;
  let mayor = 0;
  let sacos = 0;
  for (const l of lineas) {
    const c = calcularLinea(l.lista, l.precio, l.sacos);
    total += c.importe;
    totalLista += c.importeLista;
    mayor = Math.max(mayor, c.descuento);
    sacos += l.sacos && l.sacos > 0 ? Math.floor(l.sacos) : 0;
  }
  return { total: r2(total), totalLista: r2(totalLista), descuento: r2(totalLista - total), mayorDescuento: mayor, sacos,
    aprobacion: mayor > descuentoMax };
}

/**
 * Las líneas que llegan del formulario (producto_i, sacos_i, precio_i): sin producto se ignoran; con producto deben traer
 * sacos enteros. El precio vacío toma el de lista en la base.
 */
export function lineasDeFormulario(leer: (k: string) => string | null):
  { ok: true; lineas: { producto_id: string; sacos: number; precio: number | null }[] } | { ok: false; error: string } {
  const lineas: { producto_id: string; sacos: number; precio: number | null }[] = [];
  for (let i = 0; i < MAX_LINEAS; i++) {
    const producto = leer(`producto_${i}`);
    if (!producto) continue;
    if (!/^[0-9a-f-]{36}$/i.test(producto)) return { ok: false, error: 'Elija el producto de la lista.' };
    const sacos = leerMonto(leer(`sacos_${i}`));
    if (sacos === null || sacos <= 0 || !Number.isInteger(sacos)) return { ok: false, error: `Escriba los sacos del producto ${lineas.length + 1} (número entero).` };
    const precioTexto = leer(`precio_${i}`);
    const precio = precioTexto ? leerMonto(precioTexto) : null;
    if (precioTexto && (precio === null || precio <= 0)) return { ok: false, error: `El precio del producto ${lineas.length + 1} no es válido.` };
    lineas.push({ producto_id: producto, sacos, precio });
  }
  if (lineas.length === 0) return { ok: false, error: 'Agregue al menos un producto.' };
  return { ok: true, lineas };
}

/** Texto del pago para la nota y la lista: «Contado» o «Crédito 30 días». */
export function textoPago(forma: string, plazo: number | null | undefined): string {
  return forma === 'credito' ? `Crédito ${plazo ?? 0} días` : 'Contado';
}

/** Bolivianos con el formato de Bolivia: «Bs 8.000,00». */
export function bs(n: number | null | undefined): string {
  return `Bs ${(n ?? 0).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}

/**
 * N° de factura que se imprime en la nota: null si está vacío o si se escribió a mano que no hay factura
 * («SIN FACTURA», «s/f», «no», «ninguna», «—»), para imprimir «Sin factura» en vez del texto.
 */
export function facturaDeNota(numero: string | null | undefined): string | null {
  const t = (numero ?? '').trim();
  if (!t) return null;
  if (/^(sin(\s+factura)?|s\s*\/\s*f|sf|no|ninguna?|n\/?a|[-—–.]+|0+)$/i.test(t)) return null;
  return t;
}

/** Datos de la nota que usa la barra de pasos (columnas de vl_notas). */
export type NotaPasos = {
  estado: string; forma_pago: string; razones: string[] | null;
  registrado_en: string | null; decidido_en?: string | null; cobrado_en?: string | null; cargada_en?: string | null; salida_en?: string | null;
};
export type PasoNota = {
  clave: 'registrada' | 'aprobada' | 'cobrada' | 'cargada' | 'salio';
  nombre: string; quien: string; hora: string | null; estado: 'hecha' | 'actual' | 'pendiente';
};

/**
 * Pasos de una nota de venta local, en orden: registrada → (aprobada por gerencia, si hizo falta) → cobrada (o crédito)
 * → cargada en almacén → salió por portería. El primero sin hacer es el «actual». Una nota anulada o rechazada no
 * tiene paso actual: lo hecho queda marcado y el resto pendiente.
 */
export function pasosNota(n: NotaPasos): PasoNota[] {
  const credito = n.forma_pago === 'credito';
  const aprobacion = (n.razones ?? []).length > 0;
  const orden = ['por_aprobar', 'por_cobrar', 'lista', 'cargada', 'salio'];
  const nivel = orden.indexOf(n.estado); // -1 si está anulada o rechazada
  const hecho = (desde: string, hora: string | null | undefined) => (nivel >= orden.indexOf(desde)) || Boolean(hora);
  const base: Omit<PasoNota, 'estado'>[] = [
    { clave: 'registrada', nombre: 'Registrada', quien: 'Vendedor', hora: n.registrado_en },
  ];
  const listaHechos: boolean[] = [true];
  if (aprobacion) {
    base.push({ clave: 'aprobada', nombre: 'Aprobada', quien: 'Gerencia', hora: n.decidido_en ?? null });
    listaHechos.push(hecho('por_cobrar', n.decidido_en) || (credito && hecho('lista', n.decidido_en)));
  }
  base.push(credito
    ? { clave: 'cobrada', nombre: 'Crédito', quien: 'Se cobra en Cobros', hora: n.decidido_en ?? n.registrado_en }
    : { clave: 'cobrada', nombre: 'Cobrada', quien: 'Contadora', hora: n.cobrado_en ?? null });
  listaHechos.push(hecho('lista', n.cobrado_en));
  base.push({ clave: 'cargada', nombre: 'Cargada', quien: 'Almacén', hora: n.cargada_en ?? null });
  listaHechos.push(hecho('cargada', n.cargada_en));
  base.push({ clave: 'salio', nombre: 'Salió', quien: 'Portería', hora: n.salida_en ?? null });
  listaHechos.push(hecho('salio', n.salida_en));
  const viva = nivel >= 0;
  const actual = viva ? listaHechos.findIndex((h) => !h) : -1;
  return base.map((p, i) => ({ ...p, estado: listaHechos[i] ? 'hecha' : i === actual ? 'actual' : 'pendiente' }));
}

/** «sin factura», «S/F», «no», «-»… no son números de factura: se guardan vacíos. */
export function numeroFactura(texto: string | null | undefined): string | null {
  return facturaDeNota(texto);
}

/** Texto de la factura en la ficha y la nota impresa. */
export const textoFactura = (n: string | null | undefined) => numeroFactura(n) ?? 'Sin factura';

// Lista de notas (rediseño 23-dic-2026): estados separados, filtros e indicadores. Solo leen lo que ya entrega vl_notas_lista.

/** Lo que usa la lista de cada nota. «saldo» es el del documento por cobrar; nulo si la nota todavía no lo tiene. */
export type NotaLista = {
  codigo: string; unidad_id: string; fecha: string; cliente: string; vendedor: string | null; factura_numero: string | null;
  estado: string; forma_pago: string; sacos: number; total: number; saldo: number | null;
};
type TonoNota = ReturnType<typeof tonoNota>;
export type EstadoSeparado = { clave: string; texto: string; tono: TonoNota };

const SIN_EFECTO = ['anulada', 'rechazada'];
export const notaVigente = (estado: string) => !SIN_EFECTO.includes(estado);

/** Estado comercial: si la venta vale, espera a gerencia o quedó sin efecto. */
export function estadoComercial(n: Pick<NotaLista, 'estado'>): EstadoSeparado {
  if (n.estado === 'por_aprobar') return { clave: 'por_aprobar', texto: 'Por aprobar', tono: 'espera' };
  if (!notaVigente(n.estado)) return { clave: n.estado, texto: ESTADOS_NOTA[n.estado]!, tono: tonoNota(n.estado) };
  return { clave: 'vigente', texto: 'Vigente', tono: 'ok' };
}

/**
 * Estado financiero, según el saldo registrado y nunca según la salida: una nota que salió sin cobro registrado no dice «Cobrada».
 * El saldo baja con cobros y con notas de crédito aprobadas; por eso, a crédito, el saldo en cero se llama «Sin saldo».
 */
export function estadoCobro(n: Pick<NotaLista, 'estado' | 'forma_pago' | 'total' | 'saldo'>): EstadoSeparado {
  if (!notaVigente(n.estado)) return { clave: 'no_corresponde', texto: 'No aplica', tono: 'neutral' };
  if (n.estado === 'por_aprobar') return { clave: 'en_espera', texto: 'En espera', tono: 'neutral' };
  if (n.saldo === null || n.saldo === undefined) {
    return n.estado === 'por_cobrar' ? { clave: 'por_cobrar', texto: 'Por cobrar', tono: 'espera' } : { clave: 'sin_dato', texto: 'Sin dato', tono: 'neutral' };
  }
  const saldo = Number(n.saldo);
  if (saldo <= 0.005) return n.forma_pago === 'credito' ? { clave: 'cobrada', texto: 'Sin saldo', tono: 'ok' } : { clave: 'cobrada', texto: 'Cobrada', tono: 'ok' };
  return saldo < Number(n.total) - 0.005 ? { clave: 'con_saldo', texto: 'Con saldo', tono: 'espera' } : { clave: 'por_cobrar', texto: 'Por cobrar', tono: 'espera' };
}

/** Estado logístico: almacén y portería. */
export function estadoSalida(n: Pick<NotaLista, 'estado'>): EstadoSeparado {
  if (!notaVigente(n.estado)) return { clave: 'no_corresponde', texto: 'No aplica', tono: 'neutral' };
  if (n.estado === 'salio') return { clave: 'salio', texto: 'Salió', tono: 'ok' };
  if (n.estado === 'cargada') return { clave: 'cargada', texto: 'Cargada', tono: 'espera' };
  if (n.estado === 'lista') return { clave: 'por_cargar', texto: 'Por cargar', tono: 'espera' };
  return { clave: 'sin_cargar', texto: 'Sin cargar', tono: 'neutral' };
}

/** Periodos de la lista. «abiertas»: lo que falta aprobar, cobrar, cargar o dar salida, de cualquier fecha. */
export const PERIODOS_NOTA: Record<string, { texto: string; dias?: number }> = {
  abiertas: { texto: 'Abiertas' }, hoy: { texto: 'Hoy', dias: 0 }, semana: { texto: 'Últimos 7 días', dias: 7 }, mes: { texto: 'Últimos 30 días', dias: 30 }, todas: { texto: 'Últimos 60 días', dias: 60 },
};
export const NOTAS_ABIERTAS = ['por_aprobar', 'por_cobrar', 'lista', 'cargada'];
export const FILTROS_ESTADO: { grupo: string; opciones: { valor: string; texto: string }[] }[] = [
  { grupo: 'Comercial', opciones: [{ valor: 'comercial:por_aprobar', texto: 'Por aprobar' }, { valor: 'comercial:vigente', texto: 'Vigente' }, { valor: 'comercial:rechazada', texto: 'Rechazada' }, { valor: 'comercial:anulada', texto: 'Anulada' }] },
  { grupo: 'Cobro', opciones: [{ valor: 'cobro:por_cobrar', texto: 'Por cobrar' }, { valor: 'cobro:con_saldo', texto: 'Con saldo' }, { valor: 'cobro:cobrada', texto: 'Cobrada o sin saldo' }] },
  { grupo: 'Despacho', opciones: [{ valor: 'salida:sin_cargar', texto: 'Sin cargar' }, { valor: 'salida:por_cargar', texto: 'Por cargar' }, { valor: 'salida:cargada', texto: 'Cargada' }, { valor: 'salida:salio', texto: 'Salió' }] },
];
export const esFiltroEstado = (v: string) => FILTROS_ESTADO.some((g) => g.opciones.some((o) => o.valor === v));

export type FiltroNotas = { texto: string; unidad: string; periodo: string; estado: string };
const llano = (s: string) => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();

/** Notas que cumplen los filtros. hoy: fecha de La Paz, AAAA-MM-DD. El texto se busca por palabras en nota, cliente, vendedor y factura. */
export function filtrarNotas<T extends NotaLista>(notas: T[], f: FiltroNotas, hoy: string): T[] {
  const dias = PERIODOS_NOTA[f.periodo]?.dias;
  const desde = dias === undefined ? null : new Date(Date.parse(`${hoy}T00:00:00Z`) - dias * 86400000).toISOString().slice(0, 10);
  const palabras = llano(f.texto).split(/\s+/).filter(Boolean);
  const [eje, clave] = f.estado.split(':');
  const leer = { comercial: estadoComercial, cobro: estadoCobro, salida: estadoSalida }[eje ?? ''];
  return notas.filter((n) => {
    if (f.unidad && n.unidad_id !== f.unidad) return false;
    if (desde ? n.fecha < desde : !NOTAS_ABIERTAS.includes(n.estado)) return false;
    if (leer && leer(n).clave !== clave) return false;
    const donde = llano([n.codigo, n.cliente, n.vendedor, numeroFactura(n.factura_numero)].filter(Boolean).join(' '));
    return palabras.every((p) => donde.includes(p));
  });
}

/** Indicadores de las notas visibles. Anuladas y rechazadas se cuentan como notas, pero no suman importe ni sacos. */
export function indicadoresNotas(notas: NotaLista[]) {
  const vigentes = notas.filter((n) => notaVigente(n.estado));
  return {
    notas: notas.length, sinEfecto: notas.length - vigentes.length,
    importe: r2(vigentes.reduce((s, n) => s + Number(n.total), 0)), sacos: vigentes.reduce((s, n) => s + Number(n.sacos), 0),
    aGranel: vigentes.filter((n) => Number(n.sacos) === 0).length, conSalida: vigentes.filter((n) => n.estado === 'salio').length,
  };
}
