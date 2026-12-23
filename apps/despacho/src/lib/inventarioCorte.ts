import { TIPOS_MOVIMIENTO, nombreEstadoLote } from './lotesProducidos.ts';

/** Inventario al corte (inventario_al_corte): una fila por lote con saldo o con movimientos por regularizar. */
export interface LoteCorte {
  silo: string | null; nave: string | null; producto: string; clase: string; presentacion: string; lote: string; estado: string;
  saldo_kg: number; unidades: number | null; ultimo_en: string; ultimo_tipo: string;
  consumo_auto_kg: number; consumo_manual_kg: number; ingreso_estimado_kg: number; por_regularizar: number; por_regularizar_kg: number;
}
export interface TurnoCorte {
  fecha: string; linea: string; turno: string | null; cerrado_en: string;
  consumo_auto_kg: number; consumo_manual_kg: number; faltante_kg: number; his_ext_pendiente_kg: number;
}
export interface InventarioCorte { corte: string; lotes: LoteCorte[]; turnos: TurnoCorte[] }

/** Orden del inventario físico: lo que Gerencia pidió contar primero; después el resto, por ubicación. */
export const PRIORIDAD_CONTEO = ['HIS-01', 'SI-01', 'SI-04', 'SI-02', 'DES-01', 'GL-01', 'GL-02', 'GL-03', 'EX-01', 'EX-02', 'EX-03', 'EX-04'];
const puesto = (x: LoteCorte) => {
  const i = PRIORIDAD_CONTEO.indexOf(x.silo ?? '');
  return i >= 0 ? i : x.silo ? 100 : 50; // producto terminado en almacén va después de los silos pedidos
};
export const ordenarCorte = (l: LoteCorte[]) => [...l].sort((a, b) => puesto(a) - puesto(b) || (a.silo ?? '').localeCompare(b.silo ?? '') || a.producto.localeCompare(b.producto) || a.lote.localeCompare(b.lote));
export const ubicacionCorte = (x: LoteCorte) => x.silo ?? (x.nave ? `Almacén · ${x.nave}` : 'Almacén de producto terminado');

/** «2026-12-23T18:00» (hora de La Paz) → instante. Null si está mal escrita. */
export function leerCorte(v: string | null | undefined): Date | null {
  if (!v || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(v)) return null;
  const d = new Date(`${v}:00-04:00`);
  return Number.isNaN(d.getTime()) ? null : d;
}
/** Instante → «DD/MM/AAAA HH:MM» en hora de La Paz. */
export function corteTexto(iso: string | Date): string {
  const d = new Date(new Date(iso).getTime() - 4 * 3_600_000).toISOString();
  return `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)} ${d.slice(11, 16)}`;
}
/** Valor para un campo datetime-local, en hora de La Paz. */
export const corteCampo = (d: Date) => new Date(d.getTime() - 4 * 3_600_000).toISOString().slice(0, 16);

export function hojasInventario(inv: InventarioCorte, empresa: string, provisionales: Set<string> = new Set()) {
  const n = Number;
  const corte = `Corte: ${corteTexto(inv.corte)} (hora de La Paz)`;
  const lotes = ordenarCorte(inv.lotes);
  const situacion = (silo: string | null) => (silo && provisionales.has(silo) ? 'Provisional: HIS-EXT por declarar' : 'Según registros, sin confirmar en físico');
  const ubic = new Map<string, { productos: Set<string>; lotes: number; kg: number; auto: number; manual: number; pend: number }>();
  for (const x of lotes) {
    const u = ubicacionCorte(x);
    const g = ubic.get(u) ?? { productos: new Set<string>(), lotes: 0, kg: 0, auto: 0, manual: 0, pend: 0 };
    if (n(x.saldo_kg)) { g.productos.add(x.producto); g.lotes += 1; }
    g.kg += n(x.saldo_kg); g.auto += n(x.consumo_auto_kg); g.manual += n(x.consumo_manual_kg); g.pend += n(x.por_regularizar);
    ubic.set(u, g);
  }
  const r = (v: number) => Math.round(v * 10) / 10;
  return [
    {
      nombre: 'Por lote', titulo: [`${empresa} · Conciliación de inventario`, corte],
      encabezado: ['Ubicación', 'Producto', 'Lote', 'Estado de Calidad (actual)', 'Saldo ERP', 'Unidad', 'Situación del saldo', 'Sacos o big bags', 'Último movimiento', 'Tipo del último movimiento',
        'Consumos automáticos (kg)', 'Consumos manuales (kg)', 'Ingresos estimados (kg)', 'Movimientos por regularizar', 'Neto por regularizar (kg)', 'Conteo físico (kg)', 'Observación'],
      anchos: [28, 34, 20, 18, 14, 8, 34, 12, 18, 22, 16, 16, 16, 14, 16, 16, 30],
      filas: lotes.map((x) => [ubicacionCorte(x), x.producto, x.lote, nombreEstadoLote(x.estado), n(x.saldo_kg), 'kg', situacion(x.silo), x.unidades == null ? null : n(x.unidades), corteTexto(x.ultimo_en),
        TIPOS_MOVIMIENTO[x.ultimo_tipo] ?? x.ultimo_tipo.replaceAll('_', ' '), n(x.consumo_auto_kg), n(x.consumo_manual_kg), n(x.ingreso_estimado_kg), n(x.por_regularizar), n(x.por_regularizar_kg), null, null]),
    },
    {
      nombre: 'Por ubicación', titulo: ['Saldo por ubicación', corte],
      encabezado: ['Ubicación', 'Productos', 'Lotes con saldo', 'Saldo ERP (kg)', 'Situación del saldo', 'Consumos automáticos (kg)', 'Consumos manuales (kg)', 'Movimientos por regularizar', 'Conteo físico (kg)', 'Observación'],
      anchos: [30, 46, 12, 16, 34, 16, 16, 16, 16, 30],
      filas: [...ubic].map(([u, g]) => [u, [...g.productos].join(', ') || 'Sin saldo', g.lotes, r(g.kg), situacion(u), r(g.auto), r(g.manual), g.pend, null, null]),
    },
    {
      nombre: 'Turnos por aprobar', titulo: ['Turnos cerrados sin aprobar al corte', corte],
      encabezado: ['Fecha', 'Línea', 'Turno', 'Cerrado', 'Consumo automático (kg)', 'Consumo registrado (kg)', 'Faltante de materia prima (kg)', 'HIS-EXT por declarar (kg)'],
      anchos: [12, 24, 18, 18, 16, 16, 18, 16],
      filas: inv.turnos.map((t) => [t.fecha.split('-').reverse().join('/'), t.linea, t.turno, corteTexto(t.cerrado_en), n(t.consumo_auto_kg), n(t.consumo_manual_kg), n(t.faltante_kg), n(t.his_ext_pendiente_kg)]),
    },
    {
      nombre: 'Cómo leerlo', titulo: ['Cómo leer este reporte'], encabezado: ['Columna', 'Significado'], anchos: [34, 110],
      filas: [
        ['Saldo ERP', 'Suma de los movimientos registrados hasta la hora del corte. No incluye los conteos semanales, que son históricos y se consultan aparte.'],
        ['Situación del saldo', '«Provisional»: hay un turno con HIS-EXT por declarar y el saldo cambiará al declararlo. En ningún caso es existencia física confirmada: para eso está el conteo.'],
        ['Estado de Calidad (actual)', 'El estado de hoy, aunque el corte sea de una fecha anterior.'],
        ['Consumos automáticos', 'Los calculó el sistema por receta al cerrar un turno. No prueban un consumo físico.'],
        ['Consumos manuales', 'Los registró una persona: planta, envasado u otro proceso.'],
        ['Ingresos estimados', 'Producción calculada por horas de máquina, no pesada.'],
        ['Movimientos por regularizar', 'Movimientos de turnos cerrados que todavía no se aprobaron: pueden corregirse.'],
        ['HIS-EXT por declarar', 'Pudo usarse y nadie lo registró ni confirmó que no se usó. No salió de ningún silo.'],
        ['Conteo físico y Observación', 'En blanco, para llenar en planta.'],
      ],
    },
  ];
}
