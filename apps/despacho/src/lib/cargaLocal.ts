/**
 * Carga de ventas locales con todos los lotes que hagan falta por producto. La regla vive en la base (vl_cargar): la suma
 * de cada producto debe ser la de la nota y ningún lote puede quedar en negativo. Aquí se revisa lo mismo mientras se
 * escribe, para avisar antes de guardar.
 */
import { leerMonto } from './erp.ts';
import { unidadVenta } from './ventaLocal.ts';

/** Kilos por unidad de cada presentación (a granel se cuentan kilos). */
const KG_UNIDAD: Record<string, number> = { saco_50: 50, saco_40: 40, big_bag_1200: 1200, granel: 1 };

export type LineaCarga = { linea_id: string; producto_id: string; producto: string; presentacion: string; sacos: number };
export type LoteCarga = { id: string; codigo: string; producto_id: string; presentacion: string; saldo_unidades: number | null; saldo_kg: number };
export type FilaCarga = { lote: string; cantidad: string };

const miles = (n: number) => n.toLocaleString('es-BO');
/** «1 saco», «131 sacos», «2.500 kg». */
export const cuantos = (n: number, presentacion: string) => (n === 1 && presentacion !== 'granel' ? '1 saco' : `${miles(n)} ${unidadVenta(presentacion)}`);

/** Lotes que sirven para una línea: mismo producto y presentación, como exige la base. */
export const lotesDeLinea = <T extends LoteCarga>(l: LineaCarga, lotes: T[]) => lotes.filter((x) => x.producto_id === l.producto_id && x.presentacion === l.presentacion);

/**
 * Cuánto se puede cargar de un lote. En sacos manda el menor entre los sacos y los kilos que quedan: un lote con 75 sacos
 * y 3.740 kg solo da 74 sacos de 50 kg, y con 75 la base rechaza la carga.
 */
export function cupoLote(l: LoteCarga): { cupo: number; porKilos: boolean } {
  const kg = Number(l.saldo_kg);
  if (l.presentacion === 'granel') return { cupo: Math.max(0, Math.floor(kg)), porKilos: false };
  const sacos = Number(l.saldo_unidades ?? 0);
  const unidad = KG_UNIDAD[l.presentacion];
  const segunKilos = unidad ? Math.floor(kg / unidad) : sacos;
  return { cupo: Math.max(0, Math.min(sacos, segunKilos)), porKilos: segunKilos < sacos };
}

function avisoCupo(l: LoteCarga): string {
  const { cupo, porKilos } = cupoLote(l);
  return porKilos
    ? `El lote ${l.codigo} figura con ${cuantos(Number(l.saldo_unidades ?? 0), l.presentacion)}, pero sus ${miles(Number(l.saldo_kg))} kg alcanzan para ${miles(cupo)}.`
    : `Del lote ${l.codigo} solo quedan ${cuantos(cupo, l.presentacion)}.`;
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
    let total = 0;
    const avisos = (filas[l.linea_id] ?? []).map((f) => {
      if (f.cantidad.trim() === '') return null;
      const n = entero(f.cantidad);
      if (n === null) return l.presentacion === 'granel' ? 'Escriba los kilos en número entero.' : 'Escriba los sacos en número entero.';
      total += n;
      const lote = opciones.find((x) => x.id === f.lote);
      if (!lote) return 'Elija el lote de esta cantidad.';
      const suma = (usado.get(lote.id) ?? 0) + n;
      usado.set(lote.id, suma);
      return suma > cupoLote(lote).cupo ? avisoCupo(lote) : null;
    });
    const falta = Number(l.sacos) - total;
    salida[l.linea_id] = { total, falta, avisos };
    if (falta !== 0 || avisos.some(Boolean)) completa = false;
  }
  return { lineas: salida, completa };
}

/** «Faltan 131 sacos», «Sobran 5 sacos» o «Completo». */
export function textoFalta(falta: number, presentacion: string): string {
  if (falta === 0) return 'Completo';
  const n = Math.abs(falta);
  return `${falta > 0 ? 'Falta' : 'Sobra'}${n === 1 ? '' : 'n'} ${cuantos(n, presentacion)}`;
}

/** Las filas que llegan del formulario: por cada línea, sus lotes y cantidades en el mismo orden (lote_<línea>, sacos_<línea>). */
export function cargasDeFormulario(lineas: string[], leer: (campo: string) => string[]):
  { ok: true; cargas: { linea_id: string; lote_id: string; sacos: number }[] } | { ok: false; error: string } {
  const uuid = /^[0-9a-f-]{36}$/i;
  const cargas: { linea_id: string; lote_id: string; sacos: number }[] = [];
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
  return { ok: true, cargas };
}
