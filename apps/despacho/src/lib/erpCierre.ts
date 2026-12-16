import type { Hoja } from '@/lib/xlsx';
import type { Moneda } from '@/lib/erp';

/** ERP · Fase 4 · Paquete de cierre para la contadora (lo arma erp_cierre_ver en la base). */
export interface PaqueteCierre {
  mes: string; desde: string; hasta: string; tc_cierre: number | null; generado_en: string; dif_cambio_bs: number;
  cuentas: { nombre: string; clase: string; moneda: Moneda; caja_chica: boolean; inicio: number; entradas: number; salidas: number; fin: number }[];
  compras: { numero: number; fecha: string; proveedor: string; con_factura: boolean; factura_numero: string | null; moneda: Moneda; total: number; estado: string }[];
  ventas: { numero: string; fecha: string; cliente: string; moneda: Moneda; total: number; tc: number | null; total_bs: number }[];
  notas_credito: { numero: number; fecha: string; cliente: string; factura: string; moneda: Moneda; monto: number; motivo: string }[];
  conciliaciones: { cuenta: string; moneda: Moneda; estado: string; saldo_extracto: number | null; diferencia: number | null; nota: string | null; saldo_sistema: number }[];
  arqueos: { numero: number; caja: string; fecha: string; contado: number; saldo_sistema: number; diferencia: number; estado: string }[];
  nos_deben: { cliente: string; moneda: Moneda; saldo: number; vencido: number; saldo_bs: number }[];
  debemos: { tercero: string; moneda: Moneda; saldo: number }[];
  ajustes: { numero: number; fecha: string; corrige: string; mes_original: string; moneda: Moneda; monto: number; motivo: string }[];
}

export interface ControlCierre { orden: number; clave: string; titulo: string; cantidad: number; detalle: string; bloquea: boolean; enlace: string }

export interface MesCierre {
  mes: string; estado: 'abierto' | 'firmado_jefe' | 'devuelto' | 'cerrado'; en_curso: boolean; limite: string; atrasado: boolean;
  mes_previo_abierto: string | null; bloqueos: number;
  firma_jefe: string | null; firma_jefe_en: string | null; nota_jefe: string | null;
  firma_gg: string | null; firma_gg_en: string | null; nota_gg: string | null; devuelto_motivo: string | null;
  control: ControlCierre[]; paquete: PaqueteCierre | null;
  puedo_firmar_jefe: boolean; puedo_firmar_gg: boolean; puedo_devolver: boolean;
}

export const ESTADOS_MES: Record<string, string> = {
  abierto: 'Abierto', firmado_jefe: 'Firmado por el Jefe', devuelto: 'Devuelto', cerrado: 'Cerrado',
};

const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
/** «noviembre 2026» a partir de AAAA-MM-DD. */
export const nombreMes = (iso: string) => { const [a, m] = iso.split('-'); return `${MESES[Number(m) - 1] ?? ''} ${a ?? ''}`; };

const tipoCuenta = (c: { clase: string; caja_chica: boolean }) => (c.clase === 'banco' ? 'Banco' : c.caja_chica ? 'Caja chica' : 'Caja');
const n = (v: unknown) => (v === null || v === undefined || v === '' ? 0 : Number(v));

/** Hojas del Excel del paquete. Antes de la segunda firma, cada hoja lleva «BORRADOR» en el título. */
export function hojasCierre(p: PaqueteCierre, empresa: string, cerrado: boolean): Hoja[] {
  const marca = cerrado ? 'Mes cerrado' : 'BORRADOR: el mes todavía no está cerrado';
  const titulo = (que: string) => [`${empresa} · ${que} · ${nombreMes(p.mes)}`, `Del ${p.desde} al ${p.hasta} · ${marca}`];
  return [
    { nombre: 'Saldos', titulo: [...titulo('Saldos de las cuentas'), `TC al cierre: ${p.tc_cierre ?? 'sin dato'} · diferencia de cambio del mes: Bs ${n(p.dif_cambio_bs)}`],
      encabezado: ['Cuenta', 'Tipo', 'Moneda', 'Saldo inicial', 'Entradas', 'Salidas', 'Saldo final'], anchos: [32, 12, 8, 16, 16, 16, 16],
      filas: p.cuentas.map((c) => [c.nombre, tipoCuenta(c), c.moneda, n(c.inicio), n(c.entradas), n(c.salidas), n(c.fin)]) },
    { nombre: 'Compras', titulo: titulo('Compras del mes'), encabezado: ['N°', 'Fecha', 'Proveedor', 'Factura', 'Moneda', 'Total', 'Estado'],
      anchos: [8, 12, 32, 16, 8, 16, 12],
      filas: p.compras.map((k) => [k.numero, k.fecha, k.proveedor, k.con_factura ? (k.factura_numero ?? 'Con factura') : 'Sin factura', k.moneda, n(k.total), k.estado]) },
    { nombre: 'Ventas', titulo: titulo('Facturas del mes'), encabezado: ['Factura', 'Fecha', 'Cliente', 'Moneda', 'Total', 'TC', 'Total Bs'],
      anchos: [14, 12, 32, 8, 16, 8, 16],
      filas: p.ventas.map((f) => [f.numero, f.fecha, f.cliente, f.moneda, n(f.total), f.tc, n(f.total_bs)]) },
    { nombre: 'Notas de crédito', titulo: titulo('Notas de crédito aprobadas'), encabezado: ['N°', 'Fecha', 'Cliente', 'Factura', 'Moneda', 'Monto', 'Motivo'],
      anchos: [8, 12, 28, 14, 8, 14, 40],
      filas: p.notas_credito.map((x) => [x.numero, x.fecha, x.cliente, x.factura, x.moneda, n(x.monto), x.motivo]) },
    { nombre: 'Conciliaciones', titulo: titulo('Conciliaciones bancarias'), encabezado: ['Cuenta', 'Moneda', 'Estado', 'Saldo extracto', 'Saldo sistema', 'Diferencia', 'Nota'],
      anchos: [32, 8, 12, 16, 16, 14, 40],
      filas: p.conciliaciones.map((c) => [c.cuenta, c.moneda, c.estado, c.saldo_extracto === null ? null : n(c.saldo_extracto), n(c.saldo_sistema),
        c.diferencia === null ? null : n(c.diferencia), c.nota]) },
    { nombre: 'Arqueos', titulo: titulo('Arqueos de caja chica'), encabezado: ['N°', 'Caja', 'Fecha', 'Contado', 'Según sistema', 'Diferencia', 'Estado'],
      anchos: [8, 28, 12, 14, 14, 14, 12],
      filas: p.arqueos.map((a) => [a.numero, a.caja, a.fecha, n(a.contado), n(a.saldo_sistema), n(a.diferencia), a.estado]) },
    { nombre: 'Nos deben', titulo: [...titulo('Cuentas por cobrar al último día'), 'Dólares también en bolivianos al TC del último día, solo para consulta'],
      encabezado: ['Cliente', 'Moneda', 'Saldo', 'Vencido', 'Saldo en Bs'], anchos: [32, 8, 16, 16, 16],
      filas: p.nos_deben.map((d) => [d.cliente, d.moneda, n(d.saldo), n(d.vencido), n(d.saldo_bs)]) },
    { nombre: 'Debemos', titulo: titulo('Deudas con terceros al último día'), encabezado: ['Tercero', 'Moneda', 'Saldo (negativo = anticipo dado)'],
      anchos: [32, 8, 22], filas: p.debemos.map((d) => [d.tercero, d.moneda, n(d.saldo)]) },
    { nombre: 'Ajustes de cierre', titulo: titulo('Ajustes de cierre aprobados en el mes'), encabezado: ['N°', 'Fecha', 'Corrige', 'Mes original', 'Moneda', 'Monto', 'Motivo'],
      anchos: [8, 12, 28, 12, 8, 14, 40],
      filas: p.ajustes.map((j) => [j.numero, j.fecha, j.corrige, j.mes_original, j.moneda, n(j.monto), j.motivo]) },
  ];
}
