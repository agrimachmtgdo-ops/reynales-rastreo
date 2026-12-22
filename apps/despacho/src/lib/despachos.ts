/**
 * Reportes → Operación → Despachos de planta: un solo cálculo para la pantalla, el Excel y el PDF.
 *
 * Reglas (plan aprobado 2026-12-07 y documento «Reglas del negocio y de pantallas»):
 *  - Un despacho = un camión del tramo 1 que salió de planta en el período (primer paso a «cargado» o más,
 *    en hora de La Paz). El tramo 2 no se cuenta: la misma carga no se suma dos veces.
 *  - Toneladas = peso de balanza. Sin ticket se suma el peso previsto y se marca «Sin ticket · previsto».
 *  - Un camión se cuenta una vez; si lleva dos productos, sus toneladas se reparten por los kg de cada línea.
 *  - Lo que no está en el filtro de producto o presentación no suma: se muestra aparte, entre paréntesis.
 *  - Se compara contra lo programado (envíos del Programa con fecha de carga en el mismo rango).
 *  - Sin costos.
 */
import type { Etapa } from '@reynales/shared';

export const T_POR_CAMION = 29;
/** Días en frontera a partir de los cuales el camión pasa a «Para revisar». */
export const DIAS_FRONTERA_REVISAR = 2;
/** Filas del detalle que se muestran antes de «Ver los N». */
export const FILAS_DETALLE = 50;

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
type Parametros = Record<string, string | string[] | undefined>;

export type Agrupar = 'producto' | 'cliente' | 'destino' | 'dia';
export const AGRUPACIONES: { id: Agrupar; texto: string }[] = [
  { id: 'producto', texto: 'Producto' }, { id: 'cliente', texto: 'Cliente' }, { id: 'destino', texto: 'Destino' }, { id: 'dia', texto: 'Día' },
];

export type EstadoDespacho = 'cargado' | 'en_ruta' | 'en_frontera' | 'cruzo_frontera' | 'transbordo' | 'entregado';
export const ESTADOS: { id: EstadoDespacho; texto: string }[] = [
  { id: 'cargado', texto: 'Cargado, sin salir' }, { id: 'en_ruta', texto: 'En ruta' }, { id: 'en_frontera', texto: 'En frontera' },
  { id: 'cruzo_frontera', texto: 'Cruzó frontera' }, { id: 'transbordo', texto: 'En transbordo' }, { id: 'entregado', texto: 'Entregado' },
];
export type PresentacionFiltro = 'sacos' | 'granel';

export interface FiltrosDespacho {
  desde: string;
  hasta: string;
  productos: string[];
  clientes: string[];
  destinos: string[];
  pais: string | null;
  transportista: string | null;
  presentacion: PresentacionFiltro | null;
  estado: EstadoDespacho | null;
  agrupar: Agrupar;
  todos: boolean;
}

const sumarDias = (f: string, n: number) => new Date(Date.parse(`${f}T00:00:00Z`) + n * 86_400_000).toISOString().slice(0, 10);
const diasEntre = (a: string, b: string) => Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000);
const lunesDe = (f: string) => sumarDias(f, -((new Date(`${f}T00:00:00Z`).getUTCDay() + 6) % 7));
const lista = (v: string | string[] | undefined) => (Array.isArray(v) ? v : v ? [v] : []).filter((x) => /^[\w-]{1,64}$/.test(x));
const texto = (v: string | string[] | undefined) => (typeof v === 'string' && v.trim() ? v.trim() : null);

/** Atajos del diseño. Ninguno queda marcado si el rango se eligió a mano. */
export function atajos(hoy: string): { id: string; texto: string; desde: string; hasta: string }[] {
  const mes = hoy.slice(0, 7);
  const [a, m] = mes.split('-').map(Number) as [number, number];
  return [
    { id: 'hoy', texto: 'Hoy', desde: hoy, hasta: hoy },
    { id: 'ayer', texto: 'Ayer', desde: sumarDias(hoy, -1), hasta: sumarDias(hoy, -1) },
    { id: 'semana', texto: 'Esta semana', desde: lunesDe(hoy), hasta: hoy },
    { id: 'mes', texto: 'Este mes', desde: `${mes}-01`, hasta: hoy },
    { id: 'anterior', texto: 'Mes anterior', desde: new Date(Date.UTC(a, m - 2, 1)).toISOString().slice(0, 10), hasta: sumarDias(`${mes}-01`, -1) },
  ];
}

/** Filtros de la URL. Por defecto: esta semana. Máximo 400 días. */
export function leerFiltros(p: Parametros, hoy: string): FiltrosDespacho {
  let desde = typeof p.desde === 'string' && FECHA.test(p.desde) ? p.desde : lunesDe(hoy);
  let hasta = typeof p.hasta === 'string' && FECHA.test(p.hasta) ? p.hasta : hoy;
  if (desde > hasta) [desde, hasta] = [hasta, desde];
  if (hasta > hoy) hasta = hoy;
  if (desde > hasta) desde = hasta;
  if (diasEntre(desde, hasta) > 400) desde = sumarDias(hasta, -399);
  const pais = texto(p.pais);
  const pres = texto(p.presentacion);
  const est = texto(p.estado);
  const agr = texto(p.agrupar);
  return {
    desde, hasta,
    productos: lista(p.prod), clientes: lista(p.cli), destinos: lista(p.dest),
    pais: pais && /^[A-Z]{2}$/.test(pais) ? pais : null,
    transportista: lista(texto(p.transp) ?? undefined)[0] ?? null,
    presentacion: pres === 'sacos' || pres === 'granel' ? pres : null,
    estado: ESTADOS.some((e) => e.id === est) ? (est as EstadoDespacho) : null,
    agrupar: AGRUPACIONES.some((g) => g.id === agr) ? (agr as Agrupar) : 'producto',
    todos: p.ver === 'todos',
  };
}

type Cambios = Partial<{ desde: string; hasta: string; productos: string[]; agrupar: Agrupar | null; todos: boolean }>;
/** Consulta de la URL con los filtros (y los cambios pedidos). */
export function consultaFiltros(f: FiltrosDespacho, c: Cambios = {}): string {
  const q = new URLSearchParams();
  q.set('desde', c.desde ?? f.desde);
  q.set('hasta', c.hasta ?? f.hasta);
  for (const x of c.productos ?? f.productos) q.append('prod', x);
  for (const x of f.clientes) q.append('cli', x);
  for (const x of f.destinos) q.append('dest', x);
  if (f.pais) q.set('pais', f.pais);
  if (f.transportista) q.set('transp', f.transportista);
  if (f.presentacion) q.set('presentacion', f.presentacion);
  if (f.estado) q.set('estado', f.estado);
  const agrupar = c.agrupar === undefined ? f.agrupar : c.agrupar;
  if (agrupar && agrupar !== 'producto') q.set('agrupar', agrupar);
  if (c.todos ?? f.todos) q.set('ver', 'todos');
  return q.toString();
}

// ---------------------------------------------------------------------------
// Datos
// ---------------------------------------------------------------------------
export interface LineaCarga {
  producto_id: string | null;
  producto: string;
  presentacion: string | null;
  lote: string | null;
  unidades: number | null;
  kg: number | null;
}

/** Un camión del tramo 1 que salió de planta, con lo que viene de la base. */
export interface CamionDespacho {
  id: string;
  mision_id: string;
  salida: string;
  etapa: Etapa;
  toneladas_cargadas: number | null;
  toneladas_declaradas: number | null;
  ticket_balanza: string | null;
  peso_bruto_kg: number | null;
  tara_kg: number | null;
  precinto: string | null;
  placa: string | null;
  transportista_id: string | null;
  transportista: string | null;
  chofer: string | null;
  mision: string;
  factura: string | null;
  guia: string | null;
  dex: string | null;
  cliente_id: string | null;
  cliente: string;
  destino_id: string | null;
  destino: string;
  pais: string | null;
  pedido: string | null;
  orden_compra: string | null;
  incoterm: string | null;
  lineas: LineaCarga[];
  /** Hay tramo 2: la carga sigue desde el transbordo. */
  transbordo: boolean;
  /** Placas de los camiones que siguen desde el transbordo. */
  sigueEn: string[];
  /** Estado del viaje (con transbordo, el del camión que sigue). */
  estado: EstadoDespacho;
  /** Desde cuándo está en frontera (si lo está). */
  enFronteraDesde: string | null;
}

export interface Programado { id: string; toneladas: number; cliente_id: string | null; producto_id: string | null; destino_id: string | null; pais: string | null; presentacion: string | null }

export interface Opcion { id: string; nombre: string; detalle?: string }

// ---------------------------------------------------------------------------
// Cálculo
// ---------------------------------------------------------------------------
export const esPesado = (c: Pick<CamionDespacho, 'ticket_balanza' | 'peso_bruto_kg' | 'toneladas_cargadas'>) =>
  !!((c.ticket_balanza?.trim() || c.peso_bruto_kg != null) && c.toneladas_cargadas != null);
/** Toneladas del camión: balanza o, sin ticket, el peso previsto. */
export const toneladasCamion = (c: Pick<CamionDespacho, 'ticket_balanza' | 'peso_bruto_kg' | 'toneladas_cargadas' | 'toneladas_declaradas'>) =>
  Number(c.toneladas_cargadas ?? c.toneladas_declaradas ?? 0) || 0;

const esSaco = (p: string | null) => !!p && p.startsWith('saco');
/** «Sacos de 50 kg», «saco_50», «Granel»… → sacos o granel. */
const tipoTexto = (t: string | null): PresentacionFiltro | null => { const x = (t ?? '').toLowerCase(); return x.includes('granel') ? 'granel' : /saco|bolsa|big/.test(x) ? 'sacos' : null; };
export const tipoPresentacion = (p: string | null): PresentacionFiltro | null => (p === 'granel' ? 'granel' : esSaco(p) || p === 'big_bag_1200' ? 'sacos' : null);

export interface LineaReporte extends LineaCarga {
  toneladas: number;
  /** Cumple el filtro de producto y presentación: suma al total. */
  suma: boolean;
}
export interface FilaDespacho extends CamionDespacho {
  toneladas: number;
  pesado: boolean;
  lineas: LineaReporte[];
  /** Toneladas y sacos que suman (líneas en el filtro). */
  tSuma: number;
  sacosSuma: number;
  diasFrontera: number | null;
  revisar: string[];
}

/** Reparte las toneladas del camión entre sus líneas por kg (o por unidades) y marca las que suman. */
export function filaDe(c: CamionDespacho, f: Pick<FiltrosDespacho, 'productos' | 'presentacion'>, ahora = Date.now()): FilaDespacho {
  const t = toneladasCamion(c);
  const base = c.lineas.length ? c.lineas : [{ producto_id: null, producto: '—', presentacion: null, lote: null, unidades: null, kg: null }];
  const kg = base.reduce((s, l) => s + (Number(l.kg) || 0), 0);
  const un = base.reduce((s, l) => s + (Number(l.unidades) || 0), 0);
  const lineas = base.map((l) => {
    const parte = kg > 0 ? (Number(l.kg) || 0) / kg : un > 0 ? (Number(l.unidades) || 0) / un : 1 / base.length;
    const suma = (!f.productos.length || (!!l.producto_id && f.productos.includes(l.producto_id)))
      && (!f.presentacion || tipoPresentacion(l.presentacion) === f.presentacion);
    return { ...l, toneladas: t * parte, suma };
  });
  const pesado = esPesado(c);
  const diasFrontera = c.estado === 'en_frontera' && c.enFronteraDesde ? (ahora - Date.parse(c.enFronteraDesde)) / 86_400_000 : null;
  const revisar: string[] = [];
  if (!pesado) revisar.push(`salió el ${diaMes(c.salida)} sin ticket de balanza`);
  if (diasFrontera != null && diasFrontera > DIAS_FRONTERA_REVISAR) revisar.push(`está en frontera desde hace ${Math.floor(diasFrontera)} días`);
  return {
    ...c, toneladas: t, pesado, lineas, diasFrontera, revisar,
    tSuma: lineas.filter((l) => l.suma).reduce((s, l) => s + l.toneladas, 0),
    sacosSuma: lineas.filter((l) => l.suma && esSaco(l.presentacion)).reduce((s, l) => s + (Number(l.unidades) || 0), 0),
  };
}

/** Filtros por camión (cliente, destino, país, transportista, estado) y por línea (producto, presentación). */
export function aplicarFiltros(camiones: CamionDespacho[], f: FiltrosDespacho, ahora = Date.now()): FilaDespacho[] {
  return camiones
    .filter((c) => (!f.clientes.length || (!!c.cliente_id && f.clientes.includes(c.cliente_id)))
      && (!f.destinos.length || (!!c.destino_id && f.destinos.includes(c.destino_id)))
      && (!f.pais || c.pais === f.pais)
      && (!f.transportista || c.transportista_id === f.transportista)
      && (!f.estado || c.estado === f.estado))
    .map((c) => filaDe(c, f, ahora))
    .filter((x) => x.lineas.some((l) => l.suma))
    .sort((a, b) => b.salida.localeCompare(a.salida));
}

/** Lo programado en el rango con los mismos filtros de cliente, destino, país, producto y presentación. */
export function toneladasProgramadas(p: Programado[], f: FiltrosDespacho): number {
  return p.filter((e) => (!f.clientes.length || (!!e.cliente_id && f.clientes.includes(e.cliente_id)))
    && (!f.destinos.length || (!!e.destino_id && f.destinos.includes(e.destino_id)))
    && (!f.pais || e.pais === f.pais)
    && (!f.productos.length || (!!e.producto_id && f.productos.includes(e.producto_id)))
    && (!f.presentacion || tipoTexto(e.presentacion) === f.presentacion))
    .reduce((s, e) => s + (Number(e.toneladas) || 0), 0);
}

export interface Totales {
  camiones: number;
  toneladas: number;
  pesadas: number;
  previstas: number;
  sinTicket: number;
  sacos: number;
  granelT: number;
  clientes: number;
  destinos: number;
  porPais: { pais: string; toneladas: number }[];
  porDestino: { destino: string; camiones: number; transbordo: number }[];
  /** Líneas que viajaron en estos camiones pero no están en el filtro. */
  fuera: { producto_id: string | null; producto: string; toneladas: number; sacos: number; misiones: string[]; junto: string[] }[];
}

export function totales(filas: FilaDespacho[]): Totales {
  const t: Totales = { camiones: filas.length, toneladas: 0, pesadas: 0, previstas: 0, sinTicket: 0, sacos: 0, granelT: 0, clientes: 0, destinos: 0, porPais: [], porDestino: [], fuera: [] };
  const paises = new Map<string, number>();
  const destinos = new Map<string, { camiones: number; transbordo: number }>();
  const fuera = new Map<string, Totales['fuera'][number]>();
  for (const x of filas) {
    t.toneladas += x.tSuma;
    if (x.pesado) t.pesadas += x.tSuma; else { t.previstas += x.tSuma; t.sinTicket++; }
    t.sacos += x.sacosSuma;
    t.granelT += x.lineas.filter((l) => l.suma && l.presentacion === 'granel').reduce((s, l) => s + l.toneladas, 0);
    const pais = nombrePais(x.pais);
    paises.set(pais, (paises.get(pais) ?? 0) + x.tSuma);
    const d = destinos.get(x.destino) ?? { camiones: 0, transbordo: 0 };
    d.camiones++; if (x.transbordo) d.transbordo++;
    destinos.set(x.destino, d);
    const dentro = [...new Set(x.lineas.filter((l) => l.suma).map((l) => l.producto.toLowerCase()))];
    for (const l of x.lineas.filter((y) => !y.suma)) {
      const k = l.producto_id ?? l.producto;
      const g = fuera.get(k) ?? { producto_id: l.producto_id, producto: l.producto, toneladas: 0, sacos: 0, misiones: [], junto: [] };
      g.toneladas += l.toneladas;
      if (esSaco(l.presentacion)) g.sacos += Number(l.unidades) || 0;
      if (!g.misiones.includes(x.mision)) g.misiones.push(x.mision);
      for (const p of dentro) if (!g.junto.includes(p)) g.junto.push(p);
      fuera.set(k, g);
    }
  }
  t.clientes = new Set(filas.map((x) => x.cliente_id ?? x.cliente)).size;
  t.destinos = destinos.size;
  t.porPais = [...paises].map(([pais, toneladas]) => ({ pais, toneladas })).sort((a, b) => b.toneladas - a.toneladas);
  t.porDestino = [...destinos].map(([destino, v]) => ({ destino, ...v })).sort((a, b) => b.camiones - a.camiones);
  t.fuera = [...fuera.values()].sort((a, b) => b.toneladas - a.toneladas);
  return t;
}

export interface Grupo { clave: string; nombre: string; toneladas: number; camiones: number; clientes: number; sacos: number; granelT: number }

/** Resumen agrupado. Por producto se reparte el camión entre sus productos; en lo demás, el camión va entero. */
export function agrupar(filas: FilaDespacho[], por: Agrupar): Grupo[] {
  const m = new Map<string, Grupo & { ids: Set<string>; cli: Set<string> }>();
  const sumar = (clave: string, nombre: string, x: FilaDespacho, lineas: LineaReporte[]) => {
    const g = m.get(clave) ?? { clave, nombre, toneladas: 0, camiones: 0, clientes: 0, sacos: 0, granelT: 0, ids: new Set<string>(), cli: new Set<string>() };
    for (const l of lineas) {
      g.toneladas += l.toneladas;
      if (esSaco(l.presentacion)) g.sacos += Number(l.unidades) || 0;
      if (l.presentacion === 'granel') g.granelT += l.toneladas;
    }
    g.ids.add(x.id); g.cli.add(x.cliente_id ?? x.cliente);
    m.set(clave, g);
  };
  for (const x of filas) {
    const lineas = x.lineas.filter((l) => l.suma);
    if (por === 'producto') {
      const porProd = new Map<string, LineaReporte[]>();
      for (const l of lineas) porProd.set(l.producto_id ?? l.producto, [...(porProd.get(l.producto_id ?? l.producto) ?? []), l]);
      for (const [k, ls] of porProd) sumar(k, ls[0]!.producto, x, ls);
    } else if (por === 'cliente') sumar(x.cliente_id ?? x.cliente, x.cliente, x, lineas);
    else if (por === 'destino') sumar(x.destino_id ?? x.destino, `${x.destino}${x.pais ? ` (${nombrePais(x.pais)})` : ''}`, x, lineas);
    else { const d = diaBolivia(x.salida); sumar(d, fechaLarga(d), x, lineas); }
  }
  const grupos = [...m.values()].map(({ ids, cli, ...g }) => ({ ...g, camiones: ids.size, clientes: cli.size }));
  return por === 'dia' ? grupos.sort((a, b) => b.clave.localeCompare(a.clave)) : grupos.sort((a, b) => b.toneladas - a.toneladas);
}

// ---------------------------------------------------------------------------
// Formato
// ---------------------------------------------------------------------------
const PAISES: Record<string, string> = { BO: 'Bolivia', PE: 'Perú', CL: 'Chile', AR: 'Argentina', BR: 'Brasil', PY: 'Paraguay' };
// Nombre en español de otros países (por ejemplo, el destino final del barco): lo da el propio entorno.
const nombreRegion = (c: string) => {
  try { return new Intl.DisplayNames(['es'], { type: 'region' }).of(c.toUpperCase()) ?? c; } catch { return c; }
};
export const nombrePais = (p: string | null) => (p ? PAISES[p] ?? nombreRegion(p) : 'Sin país');
export const nombreEstado = (e: EstadoDespacho) => ESTADOS.find((x) => x.id === e)?.texto ?? e;

const zona = 'America/La_Paz';
export const diaBolivia = (iso: string) => new Intl.DateTimeFormat('en-CA', { timeZone: zona, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(iso));
export const diaMes = (iso: string) => { const d = diaBolivia(iso); return `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}`; };
/** «1 camión», «9 camiones». */
export const camiones = (n: number) => `${n} camión${n === 1 ? '' : 'es'}`.replace('camiónes', 'camiones');
export const horaMin = (iso: string) => new Intl.DateTimeFormat('es-BO', { timeZone: zona, hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date(iso));
export const fechaLarga = (d: string) => new Intl.DateTimeFormat('es-BO', { timeZone: 'UTC', weekday: 'short', day: '2-digit', month: '2-digit', year: 'numeric' }).format(new Date(`${d}T00:00:00Z`));
const fechaCorta = (d: string) => `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;

export const t1 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 1, maximumFractionDigits: 1 });
export const t2 = (n: number) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
export const entero = (n: number) => Math.round(n).toLocaleString('es-BO');

/** Camiones que faltaron frente a lo programado (un camión = 29 t). */
export const camionesFaltantes = (despachado: number, programado: number) => Math.max(0, Math.round((programado - despachado) / T_POR_CAMION));

/** Texto de los filtros para el PDF, el Excel y la impresión. */
export function textoFiltros(f: FiltrosDespacho, o: { productos: Opcion[]; clientes: Opcion[]; destinos: Opcion[]; transportistas: Opcion[] }): string {
  const nombres = (ids: string[], ops: Opcion[], todos: string) => (ids.length ? ids.map((id) => ops.find((x) => x.id === id)?.nombre ?? '—').join(', ') : todos);
  const partes = [
    `Salida de planta ${fechaCorta(f.desde)} al ${fechaCorta(f.hasta)}`,
    `Productos: ${nombres(f.productos, o.productos, 'todos')}`,
    `Clientes: ${nombres(f.clientes, o.clientes, 'todos')}`,
    `Destinos: ${nombres(f.destinos, o.destinos, 'todos')}`,
  ];
  if (f.pais) partes.push(`País: ${nombrePais(f.pais)}`);
  if (f.transportista) partes.push(`Transportista: ${nombres([f.transportista], o.transportistas, '—')}`);
  if (f.presentacion) partes.push(`Presentación: ${f.presentacion === 'sacos' ? 'sacos' : 'granel'}`);
  if (f.estado) partes.push(`Estado: ${nombreEstado(f.estado)}`);
  return partes.join(' · ');
}

/** Presentación legible de una línea («sacos», «granel»). */
export const textoPresentacion = (p: string | null) => (p === 'granel' ? 'granel' : p === 'big_bag_1200' ? 'big bag' : esSaco(p) ? 'sacos' : '');
