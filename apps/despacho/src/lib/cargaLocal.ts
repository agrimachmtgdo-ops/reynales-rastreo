/**
 * Carga de ventas locales con todos los lotes que hagan falta por producto. La regla vive en la base (vl_cargar vuelve a
 * medir al confirmar); aquí se revisa lo mismo mientras se escribe, con lo que entrega vl_carga_lotes, para avisar antes.
 */
import { leerMonto } from './erp.ts';
import { unidadVenta } from './ventaLocal.ts';
import { leerUltimo, type Declaracion } from './ultimoSaco.ts';

/** Kilos por unidad de cada presentación (a granel se cuentan kilos). */
const KG_UNIDAD: Record<string, number> = { saco_50: 50, saco_40: 40, big_bag_1200: 1200, granel: 1 };

export type LineaCarga = { linea_id: string; producto_id: string; producto: string; presentacion: string; sacos: number };
/**
 * Un lote con saldo, visto desde una nota (vl_carga_lotes). «cupo»: lo que esa nota puede cargar, en sacos o en kilos a
 * granel, sin lo retenido ni lo reservado para otra venta. «impedimento»: por qué no se carga (null si está liberado).
 */
export type LoteCarga = {
  nota_id: string; id: string; codigo: string; producto_id: string; presentacion: string; vence: string | null; impedimento: string | null;
  saldo_unidades: number | null; saldo_kg: number; retenido_kg: number; reservado_kg: number; cupo: number;
};
export type CargaLeida = { linea_id: string; lote_id: string; sacos: number } & Partial<Declaracion>;
export type FilaCarga = { lote: string; cantidad: string };

const miles = (n: number) => n.toLocaleString('es-BO');
/** «1 saco», «131 sacos», «2.500 kg». */
export const cuantos = (n: number, presentacion: string) => (n === 1 && presentacion !== 'granel' ? '1 saco' : `${miles(n)} ${unidadVenta(presentacion)}`);
/** Equivalencia en kilos: «6.550 kg». Vacío a granel, que ya va en kilos. */
export function enKilos(n: number, presentacion: string): string {
  const kg = KG_UNIDAD[presentacion];
  return kg && presentacion !== 'granel' ? `${miles(n * kg)} kg` : '';
}

/** Lotes que sirven para una línea: mismo producto y presentación, como exige la base. */
export const lotesDeLinea = (l: LineaCarga, lotes: LoteCarga[]) => lotes.filter((x) => x.producto_id === l.producto_id && x.presentacion === l.presentacion);
/** Lo que se puede cargar de un lote. */
export const cupoLote = (l: LoteCarga) => (l.impedimento ? 0 : Math.max(0, Number(l.cupo)));

/** Por qué no se puede usar todo lo que hay en el lote. Vacío si está todo disponible. */
export function motivoCupo(l: LoteCarga): string {
  if (l.impedimento) return l.impedimento;
  const unidad = KG_UNIDAD[l.presentacion] ?? 1;
  const partes: string[] = [];
  if (Number(l.retenido_kg) > 0) partes.push(`${cuantos(Math.ceil(Number(l.retenido_kg) / unidad), l.presentacion)} en retención de Calidad`);
  if (Number(l.reservado_kg) > 0) partes.push(`${cuantos(Math.ceil(Number(l.reservado_kg) / unidad), l.presentacion)} en reserva para otra venta`);
  if (partes.length === 0 && l.presentacion !== 'granel' && Number(l.saldo_unidades ?? 0) > cupoLote(l)) {
    partes.push(`figura con ${cuantos(Number(l.saldo_unidades), l.presentacion)}, pero sus ${miles(Number(l.saldo_kg))} kg no alcanzan`);
  }
  return partes.join(' · ');
}

/** Entero mayor a cero, o null si no sirve. */
const entero = (v: string) => {
  const n = leerMonto(v);
  return n !== null && n > 0 && Number.isInteger(n) ? n : null;
};

export type RevisionLinea = { total: number; falta: number; avisos: (string | null)[] };

/**
 * Revisa lo escrito en una nota. Una fila sin cantidad no cuenta. «completa» solo si cada producto suma exactamente lo de
 * la nota y ninguna fila tiene aviso. Lo que se saca de un lote se suma en toda la nota, aunque esté en dos productos iguales.
 */
export function revisarCarga(lineas: LineaCarga[], filas: Record<string, FilaCarga[]>, lotes: LoteCarga[]): { lineas: Record<string, RevisionLinea>; completa: boolean } {
  const usado = new Map<string, number>();
  const salida: Record<string, RevisionLinea> = {};
  let completa = lineas.length > 0;
  for (const l of lineas) {
    const opciones = lotesDeLinea(l, lotes);
    const vistos = new Set<string>();
    let total = 0;
    const avisos = (filas[l.linea_id] ?? []).map((f) => {
      if (f.cantidad.trim() === '') return null;
      const n = entero(f.cantidad);
      if (n === null) return l.presentacion === 'granel' ? 'Escriba los kilos en número entero.' : 'Escriba los sacos en número entero.';
      total += n;
      const lote = opciones.find((x) => x.id === f.lote);
      if (!lote) return 'Elija el lote de esta cantidad.';
      if (vistos.has(lote.id)) return `El lote ${lote.codigo} ya está en otra fila: junte la cantidad en una sola.`;
      vistos.add(lote.id);
      const suma = (usado.get(lote.id) ?? 0) + n;
      usado.set(lote.id, suma);
      if (lote.impedimento) return `El lote ${lote.codigo} no se puede cargar: ${lote.impedimento.toLowerCase()}.`;
      return suma > cupoLote(lote) ? `Del lote ${lote.codigo} solo hay ${cuantos(cupoLote(lote), l.presentacion)} para esta nota.` : null;
    });
    const falta = Number(l.sacos) - total;
    salida[l.linea_id] = { total, falta, avisos };
    if (falta !== 0 || avisos.some(Boolean)) completa = false;
  }
  return { lineas: salida, completa };
}

/** Lotes de los que esta nota se lleva todos los bultos que quedan. */
export function lotesEnteros(lineas: LineaCarga[], filas: Record<string, FilaCarga[]>, lotes: LoteCarga[]): LoteCarga[] {
  const usado = new Map<string, number>();
  for (const l of lineas) for (const f of filas[l.linea_id] ?? []) usado.set(f.lote, (usado.get(f.lote) ?? 0) + (entero(f.cantidad) ?? 0));
  return lotes.filter((x) => x.presentacion !== 'granel' && Number(x.saldo_unidades) > 0 && usado.get(x.id) === Number(x.saldo_unidades));
}

const fefo = (a: LoteCarga, b: LoteCarga) => (a.vence ?? '9999').localeCompare(b.vence ?? '9999');

/**
 * Reparto sugerido por FEFO: primero el lote que vence antes y, si vencen el mismo día, el orden de la base (producción).
 * Solo reparte lo disponible: si no alcanza, el resto queda pendiente. Almacén lo confirma con los sacos contados.
 */
export function sugerirFefo(lineas: LineaCarga[], lotes: LoteCarga[]): Record<string, FilaCarga[]> {
  const usado = new Map<string, number>();
  return Object.fromEntries(lineas.map((l) => {
    let falta = Number(l.sacos);
    const filas: FilaCarga[] = [];
    for (const x of lotesDeLinea(l, lotes).sort(fefo)) {
      const n = Math.min(falta, cupoLote(x) - (usado.get(x.id) ?? 0));
      if (n <= 0) continue;
      filas.push({ lote: x.id, cantidad: String(n) });
      usado.set(x.id, (usado.get(x.id) ?? 0) + n);
      falta -= n;
    }
    return [l.linea_id, filas];
  }));
}

/** Lo disponible para un producto y lo que no se puede completar hoy, contando lo que piden los productos iguales de la nota. */
export function existenciaDeLinea(l: LineaCarga, lineas: LineaCarga[], lotes: LoteCarga[]): { disponible: number; faltante: number } {
  const disponible = lotesDeLinea(l, lotes).reduce((s, x) => s + cupoLote(x), 0);
  const pedido = lineas.filter((x) => x.producto_id === l.producto_id && x.presentacion === l.presentacion).reduce((s, x) => s + Number(x.sacos), 0);
  return { disponible, faltante: Math.max(0, pedido - disponible) };
}

/** Las filas que llegan del formulario: por cada línea, sus lotes y cantidades en el mismo orden (lote_<línea>, sacos_<línea>). */
export function cargasDeFormulario(lineas: string[], leer: (campo: string) => string[]):
  { ok: true; cargas: CargaLeida[] } | { ok: false; error: string } {
  const uuid = /^[0-9a-f-]{36}$/i;
  // Lo sugerido no vale hasta que Almacén confirma que es lo que contó.
  if (leer('sugerida')[0] === 'si' && leer('confirmada')[0] !== 'si') return { ok: false, error: 'Confirme que las cantidades sugeridas son las que contó en el camión.' };
  const cargas: CargaLeida[] = [];
  for (const linea of lineas) {
    if (!uuid.test(linea)) continue;
    const lotes = leer(`lote_${linea}`);
    const cantidades = leer(`sacos_${linea}`);
    for (let k = 0; k < cantidades.length; k++) {
      const escrito = cantidades[k]!.trim();
      if (escrito === '') continue;
      const lote = lotes[k] ?? '';
      if (!uuid.test(lote)) return { ok: false, error: 'Elija el lote de cada cantidad.' };
      const sacos = entero(escrito);
      if (sacos === null) return { ok: false, error: 'Escriba lo contado o pesado de cada lote (número entero).' };
      cargas.push({ linea_id: linea, lote_id: lote, sacos });
    }
  }
  if (cargas.length === 0) return { ok: false, error: 'Indique el lote y la cantidad de cada producto.' };
  // El último bulto sale con las últimas unidades del lote: si el lote está en dos productos iguales, va con la segunda fila.
  for (const lote of new Set(cargas.map((c) => c.lote_id))) {
    const u = leerUltimo((campo) => leer(campo)[0], `_${lote}`);
    if (!u.ok) return u;
    if (u.datos) Object.assign(cargas.filter((c) => c.lote_id === lote).at(-1)!, u.datos);
  }
  return { ok: true, cargas };
}
