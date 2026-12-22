import { createHash } from 'node:crypto';

/** F2 · Consolidado por planta. Las cifras las calcula la base (20280430000100_f2_apertura_consolidacion.sql); aquí se ordenan y se juntan paquetes. */

export type Moneda = 'BOB' | 'USD';
export type Saldo = { unidad_id: string | null; unidad: string; rubro: string; lado: 'activo' | 'pasivo'; moneda: Moneda; importe: number | string; titulares: number };
export type Control = { clave: string; titulo: string; cantidad: number; bloquea: boolean; enlace: string | null };
export type LineaApertura = {
  rubro: string; moneda: Moneda; sistema: number; documentado: number | null; diferencia: number | null; fuente: string | null; responsable: string | null;
  estado: 'sin_documentar' | 'con_diferencia' | 'conforme';
};
export type Apertura = {
  id: string; unidad_id: string; unidad: string; corte: string; estado: 'borrador' | 'presentada' | 'validada' | 'anulada'; motivo: string | null;
  preparada_por: string | null; validada_por: string | null; validada_en: string | null; puedo_validar: boolean; cuadro: LineaApertura[];
};

export const RUBROS: Record<string, string> = {
  caja: 'Cajas', bancos: 'Bancos', cheques: 'Cheques por acreditar', por_cobrar: 'Cuentas por cobrar', anticipos_proveedores: 'Anticipos a proveedores',
  anticipos_productores: 'Anticipos a productores', por_pagar: 'Proveedores', productores: 'Productores de acopio', anticipos_clientes: 'Anticipos de clientes',
};
const ORDEN = Object.keys(RUBROS);
export const ESTADOS_APERTURA: Record<Apertura['estado'], string> = { borrador: 'En preparación', presentada: 'Por validar', validada: 'Validada', anulada: 'Anulada' };

export type FilaRubro = { rubro: string; lado: 'activo' | 'pasivo'; BOB: number | null; USD: number | null };
export type GrupoPlanta = { unidad: string; filas: FilaRubro[] };

/** Una tabla por planta: cada rubro con sus dos monedas en columnas separadas. Sin dato queda null, no cero. */
export function porPlanta(saldos: Saldo[]): GrupoPlanta[] {
  const grupos: GrupoPlanta[] = [];
  for (const s of saldos) {
    let g = grupos.find((x) => x.unidad === s.unidad);
    if (!g) { g = { unidad: s.unidad, filas: [] }; grupos.push(g); }
    let f = g.filas.find((x) => x.rubro === s.rubro);
    if (!f) { f = { rubro: s.rubro, lado: s.lado, BOB: null, USD: null }; g.filas.push(f); }
    f[s.moneda] = Number(s.importe);
  }
  for (const g of grupos) g.filas.sort((a, b) => ORDEN.indexOf(a.rubro) - ORDEN.indexOf(b.rubro));
  return grupos;
}

export type Paquete = {
  esquema: number; empresa: string | null; corte: string; aperturas: string[]; pendientes: number; huella: string; texto: string;
  saldos: { unidad: string; rubro: string; lado: string; moneda: string; importe: string }[];
};
export type TotalGerencial = { rubro: string; lado: string; moneda: string; centavos: bigint; plantas: string[] };

const centavos = (t: string) => {
  const m = /^(-?)(\d+)(?:\.(\d{1,2}))?$/.exec(t);
  if (!m) throw new Error(`Importe no válido en el paquete: ${t}`);
  const v = BigInt(m[2]!) * 100n + BigInt((m[3] ?? '').padEnd(2, '0'));
  return m[1] ? -v : v;
};

/**
 * Junta los paquetes de varias bases para la vista gerencial. Se detiene si un archivo cambió, si las fechas de corte no
 * coinciden o si una planta viene en dos paquetes: sumarla dos veces duplicaría sus obligaciones. Nunca suma dos monedas.
 */
export function consolidarPaquetes(paquetes: Paquete[]): TotalGerencial[] {
  if (!paquetes.length) throw new Error('No hay paquetes para consolidar.');
  const corte = paquetes[0]!.corte;
  const vistas = new Map<string, number>();
  const totales = new Map<string, TotalGerencial>();
  paquetes.forEach((p, i) => {
    if (p.esquema !== 1) throw new Error('El paquete es de otra versión.');
    if (createHash('sha256').update(p.texto, 'utf8').digest('hex') !== p.huella) throw new Error('El paquete fue modificado o está incompleto.');
    // Las cifras se leen del texto firmado por la huella, no de la copia legible.
    const d = JSON.parse(p.texto) as Paquete;
    if (d.corte !== corte) throw new Error('Los paquetes tienen fechas de corte distintas.');
    for (const s of d.saldos) {
      if (s.unidad === 'Sin planta') throw new Error('Hay saldos sin planta: asígnelos antes de consolidar.');
      const previo = vistas.get(s.unidad);
      if (previo !== undefined && previo !== i) throw new Error(`La planta ${s.unidad} viene en dos paquetes.`);
      vistas.set(s.unidad, i);
      const k = `${s.rubro}|${s.lado}|${s.moneda}`;
      const t = totales.get(k) ?? { rubro: s.rubro, lado: s.lado, moneda: s.moneda, centavos: 0n, plantas: [] };
      t.centavos += centavos(s.importe);
      if (!t.plantas.includes(s.unidad)) t.plantas.push(s.unidad);
      totales.set(k, t);
    }
  });
  return [...totales.values()].sort((a, b) => ORDEN.indexOf(a.rubro) - ORDEN.indexOf(b.rubro) || a.moneda.localeCompare(b.moneda));
}

/** «-123456» centavos → «-1.234,56». */
export function textoCentavos(c: bigint): string {
  const a = c < 0n ? -c : c;
  return `${c < 0n ? '-' : ''}${(a / 100n).toString().replace(/\B(?=(\d{3})+$)/g, '.')},${(a % 100n).toString().padStart(2, '0')}`;
}
