/**
 * Estibaje de ventas locales y trabajos internos: quién cargó cada saco y qué trabajos adicionales hizo. La regla vive en la
 * base (estiba__registrar vuelve a medir todo); aquí se revisa lo mismo mientras se escribe, para avisar antes.
 */
import { leerMonto } from './erp.ts';
import { cuantos } from './cargaLocal.ts';
import { PRESENTACIONES } from './ventaLocal.ts';

export type Modalidad = 'cuadrilla' | 'planta' | 'comprador' | 'mecanizada';
/** «mixta» no se guarda: son dos o más participantes, cada uno con su modalidad. */
export const MODALIDADES_CARGA: { id: Modalidad | 'mixta'; nombre: string }[] = [
  { id: 'cuadrilla', nombre: 'Cuadrilla externa' },
  { id: 'planta', nombre: 'Personal propio de planta' },
  { id: 'comprador', nombre: 'Personal del comprador' },
  { id: 'mecanizada', nombre: 'Carga mecanizada' },
  { id: 'mixta', nombre: 'Carga mixta (varios participantes)' },
];
export const nombreModalidad = (m: string | null | undefined) => MODALIDADES_CARGA.find((x) => x.id === m)?.nombre ?? '—';

/** Lo que entrega estiba_opciones. Las tarifas llegan en null a quien no ve montos; «con_tarifa» llega siempre. */
export interface OpcionesEstiba {
  ve_montos: boolean;
  cuadrillas: { id: string; nombre: string; jefe: string | null; tipo: 'planta' | 'externa' }[];
  trabajos: { id: string; nombre: string; unidad: 'saco' | 'camion'; con_tarifa: boolean; tarifa: number | null }[];
  presentaciones: Record<string, { con_tarifa: boolean; tarifa: number | null }>;
}
/** Un producto con su presentación, sin importar de cuántos lotes salió: los lotes no multiplican el pago. */
export type GrupoCarga = { clave: string; producto_id: string; producto: string; presentacion: string; sacos: number };

export type Participante = { clave: number; modalidad: Modalidad | ''; cuadrilla: string; responsable: string; metodo: string; cantidades: Record<string, string> };
export type TrabajoAnotado = { clave: number; trabajo: string; cuadrilla: string; cantidad: string };
export type Estibaje = { modalidad: Modalidad | 'mixta' | ''; participantes: Participante[]; trabajos: TrabajoAnotado[]; efectiva: string; observaciones: string };

export const participanteNuevo = (clave: number, modalidad: Modalidad | '' = ''): Participante => ({ clave, modalidad, cuadrilla: '', responsable: '', metodo: '', cantidades: {} });
export const estibajeNuevo = (): Estibaje => ({ modalidad: '', participantes: [participanteNuevo(0)], trabajos: [], efectiva: '', observaciones: '' });

/** Junta las líneas de la nota por producto y presentación. */
export function gruposDeCarga(lineas: { producto_id: string; producto: string; presentacion: string; sacos: number }[]): GrupoCarga[] {
  const g = new Map<string, GrupoCarga>();
  for (const l of lineas) {
    const clave = `${l.producto_id}|${l.presentacion}`;
    const x = g.get(clave) ?? { clave, producto_id: l.producto_id, producto: l.producto, presentacion: l.presentacion, sacos: 0 };
    x.sacos += Number(l.sacos);
    g.set(clave, x);
  }
  return [...g.values()];
}

const entero = (v: string) => { const n = leerMonto(v); return n !== null && n > 0 && Number.isInteger(n) ? n : null; };
const redondo = (n: number) => Math.round(n * 100) / 100;

export type DatosEstibaje = {
  efectiva: string | null; observaciones: string | null;
  participaciones: { producto_id: string; presentacion: string; modalidad: Modalidad; cuadrilla_id: string | null; responsable: string | null; metodo: string | null; cantidad: number }[];
  trabajos: { trabajo_id: string; cuadrilla_id: string; cantidad: number }[];
};
export type RevisionEstibaje = {
  /** Lo primero que falta, en palabras del operador. Null si se puede registrar. */
  error: string | null;
  /** Sacos por repartir de cada producto (negativo: sobran). */
  faltan: Record<string, number>;
  /** Presentaciones o trabajos que generan pago y no tienen tarifa: se registran, pero no se liquidan. */
  sinTarifa: string[];
  /** Sacos que generan pago a una cuadrilla externa. */
  pagan: number;
  /** Solo para quien ve montos; null si falta alguna tarifa. */
  estimado: number | null;
  datos: DatosEstibaje;
};

/** Con una sola modalidad, ese participante cargó todo; en la carga mixta cada uno escribe lo suyo. */
export const cantidadDe = (e: Estibaje, p: Participante, g: GrupoCarga) => (e.modalidad === 'mixta' ? p.cantidades[g.clave] ?? '' : String(g.sacos));

export function revisarEstibaje(e: Estibaje, grupos: GrupoCarga[], op: OpcionesEstiba, exige = true): RevisionEstibaje {
  let error: string | null = null;
  const decir = (t: string) => { error ??= t; };
  const faltan: Record<string, number> = Object.fromEntries(grupos.map((g) => [g.clave, g.sacos]));
  const sinTarifa = new Set<string>();
  let pagan = 0;
  let estimado = 0;
  const datos: DatosEstibaje = { efectiva: e.efectiva ? `${e.efectiva}:00-04:00` : null, observaciones: e.observaciones.trim() || null, participaciones: [], trabajos: [] };

  if (e.efectiva && !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(e.efectiva)) decir('Complete la fecha y la hora del trabajo, o deje las dos vacías.');
  if (exige && !e.modalidad) decir('Elija quién hizo la carga.');
  const vistos = new Set<string>();
  for (const p of e.modalidad ? e.participantes : []) {
    const m = e.modalidad === 'mixta' ? p.modalidad : (e.modalidad as Modalidad);
    if (!m) { decir('Elija la modalidad de cada participante.'); continue; }
    if (m === 'cuadrilla' && !p.cuadrilla) decir('Elija la cuadrilla que cargó.');
    if (m === 'planta' && !p.cuadrilla && !p.responsable.trim()) decir('Escriba el responsable del personal de planta.');
    if (m === 'mecanizada' && !p.metodo.trim()) decir('Escriba el equipo de la carga mecanizada (por ejemplo, montacargas).');
    let suyos = 0;
    for (const g of grupos) {
      const escrito = cantidadDe(e, p, g).trim();
      if (escrito === '' || escrito === '0') continue;
      const n = entero(escrito);
      if (n === null) { decir('Escriba los sacos en número entero.'); continue; }
      suyos += n;
      faltan[g.clave] = (faltan[g.clave] ?? 0) - n;
      const cuadrilla = m === 'cuadrilla' || m === 'planta' ? p.cuadrilla || null : null;
      const responsable = p.responsable.trim() || null;
      const metodo = m === 'mecanizada' ? p.metodo.trim() : null;
      const huella = [g.clave, m, cuadrilla, responsable?.toLowerCase(), metodo?.toLowerCase()].join('|');
      if (vistos.has(huella)) decir('El mismo participante está dos veces: junte sus sacos en una sola fila.');
      vistos.add(huella);
      datos.participaciones.push({ producto_id: g.producto_id, presentacion: g.presentacion, modalidad: m, cuadrilla_id: cuadrilla, responsable, metodo, cantidad: n });
      if (m === 'cuadrilla') {
        pagan += n;
        const t = op.presentaciones[g.presentacion];
        if (!t?.con_tarifa) sinTarifa.add((PRESENTACIONES[g.presentacion] ?? g.presentacion).toLowerCase());
        else estimado += (g.presentacion === 'granel' ? n / 1000 : n) * Number(t.tarifa ?? 0);
      }
    }
    if (grupos.length > 0 && suyos === 0) decir('Escriba los sacos que cargó cada participante.');
  }
  if (e.modalidad) {
    for (const g of grupos) {
      const f = faltan[g.clave]!;
      if (f > 0) decir(`Faltan repartir ${cuantos(f, g.presentacion)} de ${g.producto}.`);
      if (f < 0) decir(`Sobran ${cuantos(-f, g.presentacion)} de ${g.producto}: no puede haber más de lo cargado.`);
    }
  }

  const sacos = grupos.filter((g) => g.presentacion !== 'granel').reduce((s, g) => s + g.sacos, 0);
  const porTrabajo = new Map<string, number>();
  for (const x of e.trabajos) {
    const t = op.trabajos.find((k) => k.id === x.trabajo);
    const q = op.cuadrillas.find((k) => k.id === x.cuadrilla);
    if (!t) { decir('Elija el trabajo adicional.'); continue; }
    if (!q) { decir(`Elija la cuadrilla que hizo «${t.nombre}».`); continue; }
    const n = t.unidad === 'saco' ? entero(x.cantidad) : 1;
    if (n === null) { decir(`Escriba los sacos de «${t.nombre}».`); continue; }
    // Por saco, no más que lo cargado entre todas; por servicio, una vez por cuadrilla.
    const llave = t.unidad === 'saco' ? t.id : `${t.id}|${q.id}`;
    const suma = (porTrabajo.get(llave) ?? 0) + n;
    porTrabajo.set(llave, suma);
    if (t.unidad === 'saco' && grupos.length > 0 && suma > sacos) decir(`«${t.nombre}» no puede pasar de ${cuantos(sacos, 'saco_50')}.`);
    if (t.unidad !== 'saco' && suma > 1) decir(`«${t.nombre}» de ${q.nombre} está dos veces.`);
    datos.trabajos.push({ trabajo_id: t.id, cuadrilla_id: q.id, cantidad: n });
    if (q.tipo !== 'planta') {
      if (!t.con_tarifa) sinTarifa.add(t.nombre);
      else estimado += n * Number(t.tarifa ?? 0);
    }
  }
  if (!exige && !e.modalidad && e.trabajos.length === 0) decir('Indique quién hizo la carga o qué trabajo se hizo.');
  return { error, faltan, sinTarifa: [...sinTarifa], pagan, estimado: op.ve_montos && sinTarifa.size === 0 ? redondo(estimado) : null, datos };
}

const UUID = /^[0-9a-f-]{36}$/i;
const textoCorto = (v: unknown) => (typeof v === 'string' && v.trim() !== '' ? v.trim().slice(0, 300) : null);

/** Lee el estibaje que manda el formulario: solo deja pasar los campos conocidos y con su forma. La base decide el resto. */
export function leerEstibaje(crudo: string | null): { ok: true; datos: DatosEstibaje } | { ok: false; error: string } {
  const malo = { ok: false as const, error: 'No se pudo leer el estibaje. Vuelva a llenar esa sección.' };
  let j: Record<string, unknown>;
  try { j = JSON.parse(crudo ?? '') as Record<string, unknown>; } catch { return malo; }
  if (!j || typeof j !== 'object' || !Array.isArray(j.participaciones) || !Array.isArray(j.trabajos)) return malo;
  const datos: DatosEstibaje = { efectiva: null, observaciones: textoCorto(j.observaciones), participaciones: [], trabajos: [] };
  if (j.efectiva != null) {
    if (typeof j.efectiva !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:00-04:00$/.test(j.efectiva)) return { ok: false, error: 'La fecha y hora de la carga no es válida.' };
    datos.efectiva = j.efectiva;
  }
  const cantidad = (v: unknown) => (typeof v === 'number' && Number.isInteger(v) && v > 0 ? v : null);
  for (const x of j.participaciones as Record<string, unknown>[]) {
    const n = cantidad(x?.cantidad);
    if (n === null || !UUID.test(String(x.producto_id)) || !['cuadrilla', 'planta', 'comprador', 'mecanizada'].includes(String(x.modalidad)) || typeof x.presentacion !== 'string'
      || (x.cuadrilla_id != null && !UUID.test(String(x.cuadrilla_id)))) return malo;
    datos.participaciones.push({ producto_id: String(x.producto_id), presentacion: x.presentacion, modalidad: x.modalidad as Modalidad, cuadrilla_id: x.cuadrilla_id == null ? null : String(x.cuadrilla_id),
      responsable: textoCorto(x.responsable), metodo: textoCorto(x.metodo), cantidad: n });
  }
  for (const x of j.trabajos as Record<string, unknown>[]) {
    const n = cantidad(x?.cantidad);
    if (n === null || !UUID.test(String(x.trabajo_id)) || !UUID.test(String(x.cuadrilla_id))) return malo;
    datos.trabajos.push({ trabajo_id: String(x.trabajo_id), cuadrilla_id: String(x.cuadrilla_id), cantidad: n });
  }
  return { ok: true, datos };
}

// ── Listas ────────────────────────────────────────────────────────────────────────────────────
export const ORIGENES: { id: string; nombre: string }[] = [
  { id: 'exportacion', nombre: 'Exportación' },
  { id: 'venta_nacional', nombre: 'Venta nacional' },
  { id: 'venta_local', nombre: 'Venta local' },
  { id: 'interno', nombre: 'Trabajo interno' },
  { id: 'ajuste', nombre: 'Descuentos y extras' },
];
export const nombreOrigen = (o: string | null | undefined) => ORIGENES.find((x) => x.id === o)?.nombre ?? 'Otro';

export const ESTADOS_TRABAJO: Record<string, { texto: string; tono: 'neutral' | 'espera' | 'error' | 'ok' }> = {
  sin_cuadrilla: { texto: 'Sin cuadrilla', tono: 'error' },
  no_genera_pago: { texto: 'No genera pago', tono: 'neutral' },
  sin_tarifa: { texto: 'Falta tarifa', tono: 'error' },
  pendiente: { texto: 'Por liquidar', tono: 'espera' },
  por_aprobar: { texto: 'Por aprobar', tono: 'espera' },
  por_pagar: { texto: 'Por pagar', tono: 'espera' },
  pagado: { texto: 'Pagado', tono: 'ok' },
};

export interface TrabajoEstiba {
  clave: string; clase: 'camion' | 'labor' | 'ajuste'; origen: string; fecha: string; ocurrido: string | null; documento: string | null; placa: string | null; cliente: string | null;
  producto: string | null; presentacion: string | null; concepto: string; cantidad: number | null; unidad: string | null; kg: number | null;
  cuadrilla_id: string | null; cuadrilla: string | null; modalidad: string | null; responsable: string | null; tarifa: number | null; importe: number | null; estado: string; liquidacion: number | null;
  asignacion_id: string | null; nota_id: string | null; labor_id: string | null; observaciones: string | null;
  correccion: { id: string; cantidad: number; motivo: string; quien: string | null; puedo_aprobar: boolean } | null;
}
/** Dónde se abre el documento de origen: el camión, la nota de venta o nada (un trabajo interno se ve en la misma lista). */
export const enlaceOrigen = (t: { asignacion_id?: string | null; nota_id?: string | null }) =>
  (t.asignacion_id ? `/almacen/${t.asignacion_id}` : t.nota_id ? `/erp/ventas-locales?id=${t.nota_id}` : null);

/** Quién cargó una nota y qué falta identificar (vl_estiba_notas). */
export interface EstibaNota {
  nota_id: string; codigo: string; cliente: string; estado: string; cargada_en: string;
  faltan: { producto_id: string; producto: string; presentacion: string; cargados: number; faltan: number }[] | null;
  labores: { id: string; modalidad: Modalidad; cuadrilla: string | null; responsable: string | null; metodo: string | null; producto: string | null; presentacion: string | null; trabajo: string | null; cantidad: number }[] | null;
}
/** «Cuadrilla Norte: 200 sacos · Personal propio de planta: 80 sacos · Etiquetado: 40 sacos (Cuadrilla Norte)». */
export function textoLabores(labores: EstibaNota['labores']): string {
  const suma = new Map<string, number>();
  const orden: { llave: string; quien: string; pres: string }[] = [];
  for (const l of labores ?? []) {
    const quien = l.trabajo ? `${l.trabajo} (${l.cuadrilla})` : l.cuadrilla ?? (l.modalidad === 'mecanizada' && l.metodo ? `Carga mecanizada (${l.metodo})` : nombreModalidad(l.modalidad));
    const pres = l.presentacion ?? 'saco_50';
    const llave = `${quien}|${pres}`;
    if (!suma.has(llave)) orden.push({ llave, quien, pres });
    suma.set(llave, (suma.get(llave) ?? 0) + Number(l.cantidad));
  }
  return orden.map((o) => `${o.quien}: ${cuantos(suma.get(o.llave)!, o.pres)}`).join(' · ');
}

// ── Liquidación ───────────────────────────────────────────────────────────────────────────────
export type SeccionLiquidacion = 'exportacion' | 'venta_local' | 'venta_nacional' | 'adicional' | 'ajuste';
export const SECCIONES_LIQUIDACION: { id: SeccionLiquidacion; nombre: string }[] = [
  { id: 'exportacion', nombre: 'Estiba de exportación' },
  { id: 'venta_local', nombre: 'Ventas locales' },
  { id: 'venta_nacional', nombre: 'Otras ventas nacionales' },
  { id: 'adicional', nombre: 'Trabajos adicionales' },
  { id: 'ajuste', nombre: 'Descuentos y extras autorizados' },
];
export interface PendienteLiquidar {
  asignacion_id: string | null; cuadrilla_id: string; tercero_id: string | null; cuadrilla: string; fecha: string; mision: string; placa: string | null; monto_bs: number;
  labor_id: string | null; ajuste_id: string | null; nota_id: string | null; origen: string; concepto: string; cliente: string | null; detalle: string | null; cantidad: number | null; tarifa: number | null; sin_tarifa: boolean;
}
/** A qué parte del resumen va: los trabajos sueltos (descarga, traslado…) aparte de la carga. */
export function seccionDe(p: Pick<PendienteLiquidar, 'ajuste_id' | 'labor_id' | 'concepto' | 'origen'>): SeccionLiquidacion {
  if (p.ajuste_id) return 'ajuste';
  if (p.origen === 'interno' || (p.labor_id && p.concepto !== 'Carga')) return 'adicional';
  return p.origen === 'venta_local' ? 'venta_local' : p.origen === 'venta_nacional' ? 'venta_nacional' : 'exportacion';
}
/** Identifica un trabajo en el formulario: «c|camión|cuadrilla», «l|trabajo» o «a|ajuste». */
export const valorPendiente = (p: Pick<PendienteLiquidar, 'asignacion_id' | 'labor_id' | 'ajuste_id' | 'cuadrilla_id'>) =>
  (p.labor_id ? `l|${p.labor_id}` : p.ajuste_id ? `a|${p.ajuste_id}` : `c|${p.asignacion_id}|${p.cuadrilla_id}`);
export function leerPendiente(v: string): Record<string, string> | null {
  const [clase, a, b] = v.split('|');
  if (!UUID.test(a ?? '')) return null;
  if (clase === 'l') return { labor_id: a! };
  if (clase === 'a') return { ajuste_id: a! };
  return clase === 'c' && UUID.test(b ?? '') ? { asignacion_id: a!, cuadrilla_id: b! } : null;
}
export interface ResumenCuadrilla { cuadrilla_id: string; saldo_anterior: number; pagado: number; por_aprobar: number; anticipos: number; tiene_documento: boolean }
/** Saldo anterior + lo marcado − anticipos. Los pagos anteriores ya están restados del saldo: no se descuentan otra vez. */
export const netoCuadrilla = (c: Pick<ResumenCuadrilla, 'saldo_anterior' | 'anticipos'>, marcado: Partial<Record<SeccionLiquidacion, number>>) =>
  redondo(Number(c.saldo_anterior) + Object.values(marcado).reduce((s, n) => s + Number(n ?? 0), 0) - Number(c.anticipos));

// ── Costos ────────────────────────────────────────────────────────────────────────────────────
export interface CostoEstiba {
  fecha: string; origen: string; documento: string | null; cliente: string | null; producto: string | null; presentacion: string | null; cuadrilla: string | null; concepto: string;
  sacos: number | null; kg: number | null; importe: number; sin_tarifa: boolean; asignacion_id: string | null; nota_id: string | null;
}
export const AGRUPAR_COSTOS = [
  { id: 'documento', nombre: 'Venta o misión' }, { id: 'cliente', nombre: 'Cliente' }, { id: 'producto', nombre: 'Producto' }, { id: 'cuadrilla', nombre: 'Cuadrilla' },
  { id: 'concepto', nombre: 'Trabajo' }, { id: 'origen', nombre: 'Origen' }, { id: 'semana', nombre: 'Semana' }, { id: 'mes', nombre: 'Mes' },
] as const;
export type AgruparCosto = (typeof AGRUPAR_COSTOS)[number]['id'];
export interface GrupoCosto { clave: string; nombre: string; detalle: string; enlace: string | null; sacos: number; kg: number; importe: number; porSaco: number | null; porTonelada: number | null; sinTarifa: boolean }

/** Costo de estiba del trabajo hecho (no de lo pagado), agrupado. Por saco y por tonelada cuentan todos los sacos cargados, también los que no generan pago. */
export function agruparCostos(filas: CostoEstiba[], por: AgruparCosto, lunesDe: (f: string) => string): GrupoCosto[] {
  const g = new Map<string, GrupoCosto>();
  for (const f of filas) {
    const clave = por === 'semana' ? lunesDe(f.fecha) : por === 'mes' ? f.fecha.slice(0, 7) : por === 'documento' ? f.asignacion_id ?? f.nota_id ?? f.documento ?? '—' : f[por] ?? '—';
    const nombre = por === 'documento' ? f.documento ?? '—' : por === 'origen' ? nombreOrigen(f.origen) : por === 'cliente' ? f.cliente ?? 'Sin cliente' : por === 'producto' ? f.producto ?? 'Trabajos sin producto' : clave;
    const x = g.get(clave) ?? { clave, nombre, detalle: por === 'documento' ? [nombreOrigen(f.origen), f.cliente].filter(Boolean).join(' · ') : '', enlace: por === 'documento' ? enlaceOrigen(f) : null, sacos: 0, kg: 0, importe: 0, porSaco: null, porTonelada: null, sinTarifa: false };
    x.sacos += Number(f.sacos ?? 0);
    x.kg += Number(f.kg ?? 0);
    x.importe += Number(f.importe);
    x.sinTarifa ||= f.sin_tarifa;
    g.set(clave, x);
  }
  const lista = [...g.values()].map((x) => ({ ...x, importe: redondo(x.importe), porSaco: x.sacos > 0 ? redondo(x.importe / x.sacos) : null, porTonelada: x.kg > 0 ? redondo(x.importe / (x.kg / 1000)) : null }));
  return por === 'semana' || por === 'mes' ? lista.sort((a, b) => b.clave.localeCompare(a.clave)) : lista.sort((a, b) => b.importe - a.importe || a.nombre.localeCompare(b.nombre));
}
