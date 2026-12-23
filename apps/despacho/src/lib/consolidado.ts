/** F2 · Consolidado por planta. Las cifras las calcula la base (20280430000100_f2_apertura_consolidacion.sql); aquí se ordenan. */

export type Moneda = 'BOB' | 'USD';
export type Saldo = { unidad_id: string | null; unidad: string; rubro: string; lado: 'activo' | 'pasivo'; moneda: Moneda; importe: number | string; titulares: number };
export type Control = { clave: string; titulo: string; cantidad: number; bloquea: boolean };
export type FilaControl = { tipo: string; id: string | null; titulo: string; detalle: string | null; fecha: string | null; moneda: Moneda | null; importe: number | null; enlace: string; asignable: boolean };
export type Cuenta = {
  cuenta_id: string; unidad_id: string | null; unidad: string; clase: 'caja' | 'banco'; nombre: string; moneda: Moneda; saldo: number; con_apertura: boolean;
  conciliada_hasta: string | null; en_proceso: boolean; ultimo_arqueo: string | null;
};
export type EstadoPlanta = { unidad_id: string; unidad: string; apertura_id: string | null; apertura: string | null; corte: string | null; diferencias: number; provisional: boolean; motivo: string | null };

export const RUBROS: Record<string, string> = {
  caja: 'Cajas', bancos: 'Bancos', cheques: 'Cheques por acreditar', por_cobrar: 'Cuentas por cobrar', anticipos_proveedores: 'Anticipos a proveedores',
  anticipos_productores: 'Anticipos a productores', por_pagar: 'Cuentas por pagar', productores: 'Productores de acopio', anticipos_clientes: 'Anticipos de clientes',
  prestamos: 'Préstamos recibidos (capital)',
};

/** Bloques de la pantalla. Cada uno se suma solo: no se restan anticipos, cheques ni lo que se debe. */
export const BLOQUES: { clave: string; titulo: string; rubros: string[]; subtotal?: string }[] = [
  { clave: 'disponible', titulo: 'Efectivo disponible', rubros: ['caja', 'bancos'], subtotal: 'Total disponible' },
  { clave: 'cheques', titulo: 'Pendiente de acreditar', rubros: ['cheques'] },
  { clave: 'cobrar', titulo: 'Por cobrar', rubros: ['por_cobrar'] },
  { clave: 'pagar', titulo: 'Por pagar', rubros: ['por_pagar', 'productores'], subtotal: 'Total por pagar' },
  { clave: 'prestamos', titulo: 'Préstamos', rubros: ['prestamos'] },
  { clave: 'anticipos', titulo: 'Anticipos sin aplicar', rubros: ['anticipos_clientes', 'anticipos_proveedores', 'anticipos_productores'] },
];

export type Cifras = { BOB: number | null; USD: number | null };
export type FilaRubro = Cifras & { rubro: string };
export type Bloque = { clave: string; titulo: string; filas: FilaRubro[]; subtotal: (Cifras & { titulo: string }) | null };
export type GrupoPlanta = { unidad_id: string | null; unidad: string; bloques: Bloque[] };

const sumar = (a: number | null, b: number | string) => Math.round(((a ?? 0) + Number(b)) * 100) / 100;

function bloquesDe(saldos: Saldo[]): Bloque[] {
  return BLOQUES.map((b) => {
    const filas = b.rubros.flatMap((rubro) => {
      const suyos = saldos.filter((s) => s.rubro === rubro);
      if (!suyos.length) return [];
      const f: FilaRubro = { rubro, BOB: null, USD: null };
      for (const s of suyos) f[s.moneda] = sumar(f[s.moneda], s.importe);
      return [f];
    });
    const total = (m: Moneda) => filas.reduce<number | null>((a, f) => (f[m] === null ? a : sumar(a, f[m])), null);
    return { clave: b.clave, titulo: b.titulo, filas, subtotal: b.subtotal && filas.length > 1 ? { titulo: b.subtotal, BOB: total('BOB'), USD: total('USD') } : null };
  }).filter((b) => b.filas.length > 0);
}

/** Una tabla por planta, con las dos monedas en columnas separadas. Sin dato queda null, no cero. */
export function porPlanta(saldos: Saldo[]): GrupoPlanta[] {
  const plantas = [...new Map(saldos.map((s) => [s.unidad_id, s.unidad])).entries()];
  return plantas.map(([unidad_id, unidad]) => ({ unidad_id, unidad, bloques: bloquesDe(saldos.filter((s) => s.unidad_id === unidad_id)) }));
}

/** Todas las plantas que se están viendo, incluido lo que no tiene planta. */
export const totalPlantas = (saldos: Saldo[]): Bloque[] => bloquesDe(saldos);
