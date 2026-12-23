/**
 * Carteras consolidadas de Finanzas (F1): lo que deben los clientes y lo que se debe a los proveedores, por tercero y por
 * moneda. Solo ordena lo que ya calcula la base (facturas del ERP y libro de terceros): no crea saldos ni cambia la regla
 * de reconocimiento de la deuda. El Resumen financiero suma estas mismas filas, así el total y el listado no difieren.
 */
export type Moneda = 'BOB' | 'USD';
export const MONEDAS_CARTERA: Moneda[] = ['USD', 'BOB'];
export const NOMBRE_MONEDA: Record<Moneda, string> = { USD: 'Dólares', BOB: 'Bolivianos' };

export type FilaCartera = {
  tercero_id: string; nombre: string; moneda: Moneda;
  saldo: number; vencido: number; porVencer: number; sinFecha: number;
  /** Clientes: cobrado y sin aplicar. Proveedores: saldo a favor de la empresa (ya descontado del libro). */
  anticipo: number;
  documentos: number;
  /** Vencimiento más cercano que todavía no pasó. */
  proximo: string | null;
  origenes: string[];
};
export type TotalCartera = Pick<FilaCartera, 'saldo' | 'vencido' | 'porVencer' | 'sinFecha' | 'anticipo' | 'documentos'> & { terceros: number };

const n = (v: unknown) => { const x = Number(v ?? 0); return Number.isFinite(x) ? x : 0; };
const r2 = (v: number) => Math.round(v * 100) / 100;

function nueva(tercero_id: string, nombre: string, moneda: Moneda): FilaCartera {
  return { tercero_id, nombre, moneda, saldo: 0, vencido: 0, porVencer: 0, sinFecha: 0, anticipo: 0, documentos: 0, proximo: null, origenes: [] };
}

/** Suma un saldo en su columna según el vencimiento. Vence hoy todavía no es vencido (igual que la base). */
function colocar(f: FilaCartera, saldo: number, vence: string | null, hoy: string) {
  if (!vence) f.sinFecha = r2(f.sinFecha + saldo);
  else if (vence < hoy) f.vencido = r2(f.vencido + saldo);
  else {
    f.porVencer = r2(f.porVencer + saldo);
    if (!f.proximo || vence < f.proximo) f.proximo = vence;
  }
}

export type FacturaAbierta = { tercero_id: string; cliente: string; moneda: Moneda; saldo: number; vence: string | null; estado: string };
export type FilaErpCartera = { tercero_id: string; cliente: string; moneda: Moneda; a_favor: number };

/** Cartera de clientes: facturas emitidas con saldo (erp_facturas_lista) y anticipos sin aplicar (erp_cartera). */
export function carteraClientes(facturas: FacturaAbierta[], cartera: FilaErpCartera[], hoy: string): FilaCartera[] {
  const m = new Map<string, FilaCartera>();
  const fila = (id: string, nombre: string, moneda: Moneda) => {
    const k = `${id}|${moneda}`;
    if (!m.has(k)) m.set(k, nueva(id, nombre, moneda));
    return m.get(k)!;
  };
  for (const f of facturas) {
    const saldo = n(f.saldo);
    if (f.estado !== 'emitida' || saldo <= 0) continue;
    const x = fila(f.tercero_id, f.cliente, f.moneda);
    x.saldo = r2(x.saldo + saldo);
    x.documentos += 1;
    colocar(x, saldo, f.vence, hoy);
  }
  for (const c of cartera) if (n(c.a_favor) > 0) fila(c.tercero_id, c.cliente, c.moneda).anticipo = r2(n(c.a_favor));
  return ordenar([...m.values()]);
}

export type SaldoLibro = { tercero_id: string; nombre: string; saldo_bob: number; saldo_usd: number };
export type OrigenDeuda = 'soya' | 'compra' | 'flete' | 'estiba' | 'apertura';
export const ORIGEN_DEUDA: Record<OrigenDeuda, string> = { soya: 'Soya', compra: 'Compras', flete: 'Fletes', estiba: 'Estiba', apertura: 'Saldo inicial' };
export type DocumentoPorPagar = {
  id: string; origen: OrigenDeuda; tercero_id: string; titulo: string; detalle: string; enlace: string;
  fecha: string | null; vence: string | null; moneda: Moneda; importe: number; pagado: number; saldo: number;
};

/**
 * Cartera de proveedores: el saldo es el del libro de terceros (erp_saldos), que ya descuenta pagos y anticipos. Las
 * compras con plazo reparten ese saldo en vencido y por vencer; lo demás (soya, fletes, estiba) no tiene fecha de pago.
 */
export function carteraProveedores(saldos: SaldoLibro[], documentos: DocumentoPorPagar[], hoy: string): FilaCartera[] {
  const filas: FilaCartera[] = [];
  for (const s of saldos) for (const moneda of MONEDAS_CARTERA) {
    const neto = r2(n(moneda === 'USD' ? s.saldo_usd : s.saldo_bob));
    if (neto === 0) continue;
    const f = nueva(s.tercero_id, s.nombre, moneda);
    const suyos = documentos.filter((d) => d.tercero_id === s.tercero_id && d.moneda === moneda && d.saldo > 0);
    f.origenes = [...new Set(suyos.map((d) => ORIGEN_DEUDA[d.origen]))];
    if (neto < 0) { f.anticipo = -neto; filas.push(f); continue; }
    f.saldo = neto;
    f.documentos = suyos.length;
    // Un anticipo ya descontado en el libro cubre primero lo más antiguo: nunca se muestra más vencido que saldo.
    let resta = neto;
    for (const d of suyos.filter((x) => x.vence).sort((a, b) => b.vence!.localeCompare(a.vence!))) {
      const parte = r2(Math.min(resta, d.saldo));
      if (parte > 0) colocar(f, parte, d.vence, hoy);
      resta = r2(resta - parte);
    }
    f.sinFecha = r2(f.sinFecha + resta);
    filas.push(f);
  }
  return ordenar(filas);
}

type Doc = {
  id: string; numero: number; estado: string; tercero_id: string; producto?: string; cuadrilla?: string; fecha?: string | null; hasta?: string | null;
  camiones?: number; viajes?: number; cargas?: number; moneda?: string; monto?: number; total?: number; recibido?: number; pagado?: number; plazo_dias?: number | null; area?: string | null;
};
const mon = (m?: string): Moneda => (m === 'USD' ? 'USD' : 'BOB');
const sumarDias = (fecha: string, dias: number) => { const d = new Date(`${fecha}T12:00:00Z`); d.setUTCDate(d.getUTCDate() + dias); return d.toISOString().slice(0, 10); };

/** Documentos que crearon deuda: precio de soya aprobado, compra recibida y liquidaciones aprobadas de fletes y estiba. */
export function documentosPorPagar({ lotes, compras, fletes, estiba, pagos, apertura = [], aplicados = {} }: {
  lotes: Doc[]; compras: Doc[]; fletes: Doc[]; estiba: Doc[]; pagos: { origen_id: string | null; estado: string; monto: number }[];
  /** F2: documentos que entraron con la apertura y anticipos aplicados a cada documento. */
  apertura?: { id: string; tercero_id: string; documento: string; fecha: string; vence: string | null; moneda: string; total: number }[]; aplicados?: Record<string, number>;
}): DocumentoPorPagar[] {
  const pagadoDe = (id: string) => pagos.filter((p) => p.origen_id === id && p.estado === 'pagado').reduce((a, p) => a + n(p.monto), 0);
  const armar = (d: Doc, origen: OrigenDeuda, titulo: string, detalle: string, enlace: string, moneda: Moneda, importe: number, pagado: number, vence: string | null): DocumentoPorPagar => ({
    id: d.id, origen, tercero_id: d.tercero_id, titulo, detalle, enlace, fecha: (d.fecha ?? d.hasta ?? null)?.slice(0, 10) ?? null, vence, moneda,
    importe: r2(importe), pagado: r2(pagado + n(aplicados[d.id])), saldo: r2(importe - pagado - n(aplicados[d.id])),
  });
  return [
    ...lotes.filter((d) => d.estado === 'aprobado').map((d) => armar(d, 'soya', `Soya L-${d.numero}`, `${d.producto ?? 'Soya'} · ${n(d.camiones)} camiones`, '/erp/soya', mon(d.moneda), n(d.monto), n(d.pagado), null)),
    ...compras.filter((d) => d.estado === 'recibida' || d.estado === 'parcial').map((d) => armar(d, 'compra', `Compra ${d.numero}`,
      d.estado === 'parcial' ? 'Recibida en parte' : 'Recibida', `/erp/compras/${d.id}`, mon(d.moneda), n(d.recibido ?? d.total), n(d.pagado),
      d.fecha ? sumarDias(d.fecha.slice(0, 10), n(d.plazo_dias)) : null)),
    ...fletes.filter((d) => d.estado === 'aprobada').map((d) => armar(d, 'flete', `Fletes F-${d.numero}`, `${n(d.viajes)} viajes`, '/erp/fletes', 'BOB', n(d.total), pagadoDe(d.id), null)),
    ...estiba.filter((d) => d.estado === 'aprobada').map((d) => armar(d, 'estiba', `Estiba E-${d.numero}`, `${d.cuadrilla ?? 'Cuadrilla'} · ${n(d.cargas)} cargas`, '/erp/estiba', 'BOB', n(d.total), pagadoDe(d.id), null)),
    ...apertura.map((d) => armar({ ...d, numero: 0, estado: 'registrada' }, 'apertura', d.documento, 'Saldo inicial', `/erp/documento?tipo=apertura&id=${d.id}`, mon(d.moneda), n(d.total), pagadoDe(d.id), d.vence)),
  ];
}

const ordenar = (filas: FilaCartera[]) => filas.sort((a, b) => MONEDAS_CARTERA.indexOf(a.moneda) - MONEDAS_CARTERA.indexOf(b.moneda)
  || b.vencido - a.vencido || b.saldo - a.saldo || a.nombre.localeCompare(b.nombre, 'es'));

export function totalCartera(filas: FilaCartera[], moneda: Moneda): TotalCartera {
  const suyas = filas.filter((f) => f.moneda === moneda);
  const suma = (k: 'saldo' | 'vencido' | 'porVencer' | 'sinFecha' | 'anticipo' | 'documentos') => r2(suyas.reduce((a, f) => a + f[k], 0));
  return { saldo: suma('saldo'), vencido: suma('vencido'), porVencer: suma('porVencer'), sinFecha: suma('sinFecha'), anticipo: suma('anticipo'), documentos: suma('documentos'), terceros: suyas.length };
}

export type FiltroCartera = { q?: string; moneda?: string; estado?: string; origen?: string };
export const ESTADOS_CARTERA: [string, string][] = [['', 'Todos'], ['vencido', 'Con vencido'], ['por_vencer', 'Por vencer'], ['sin_fecha', 'Sin fecha'], ['anticipo', 'Con anticipo']];

const plano = (t: string) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();

/** Los totales se calculan sobre lo filtrado: lo que se ve es lo que suma. */
export function filtrarCartera(filas: FilaCartera[], f: FiltroCartera): FilaCartera[] {
  const q = plano((f.q ?? '').trim());
  return filas.filter((x) => (!q || plano(x.nombre).includes(q))
    && (f.moneda !== 'BOB' && f.moneda !== 'USD' ? true : x.moneda === f.moneda)
    && (f.estado === 'vencido' ? x.vencido > 0 : f.estado === 'por_vencer' ? x.porVencer > 0 : f.estado === 'sin_fecha' ? x.sinFecha > 0 : f.estado === 'anticipo' ? x.anticipo > 0 : true)
    && (!f.origen || x.origenes.includes(f.origen)));
}

/** Dirección con los filtros puestos (sin los vacíos), para volver a la misma vista. */
export function conFiltros(base: string, f: Record<string, string | undefined>): string {
  const p = new URLSearchParams();
  for (const [k, v] of Object.entries(f)) if (v) p.set(k, v);
  const t = p.toString();
  return t ? `${base}?${t}` : base;
}

const VOLVER = /^\/erp(\/(cobros|proveedores|tesoreria|pagos|cuentas|ventas|ventas-locales|terceros)(\/[\w-]+)*)?$/;
const CLAVES_VOLVER = ['cliente', 'q', 'moneda', 'estado', 'origen', 'vista', 'id', 'cuenta'];

/**
 * A dónde se vuelve después de registrar un cobro o un pago: solo pantallas del ERP y con los filtros conocidos (el
 * cliente, la búsqueda, la moneda…). Cualquier otra dirección se descarta y se usa la de por defecto.
 */
export function volverSeguro(v: string | null | undefined, defecto: string): string {
  if (!v || !v.startsWith('/') || v.startsWith('//')) return defecto;
  const [ruta, consulta] = v.split('?', 2);
  if (!ruta || !VOLVER.test(ruta)) return defecto;
  const p = new URLSearchParams(consulta ?? '');
  return conFiltros(ruta, Object.fromEntries(CLAVES_VOLVER.map((k) => [k, p.get(k)?.slice(0, 80) || undefined])));
}
