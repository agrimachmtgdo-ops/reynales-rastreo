/** Lo propio de Materiales y abastecimiento, sobre el caso ficticio del Resumen. Ningún nombre, código ni cantidad sale del ERP. */
import type { DatosAbasto, DatosAlmacen, RecepcionAbasto, TurnoAbasto } from '../../src/lib/panel/almacen.ts';
import type { DatosPanel } from '../../src/lib/panel/vistas.ts';
import { mas } from './panelFicticio.ts';
import { resumenFicticio } from './resumenFicticio.ts';

export function materialesFicticio(hoy: string) {
  const r = resumenFicticio(hoy), { P, almacen } = r, H = r.x.c.ids.H, L = r.x.c.ids.L, dias = Array.from({ length: 30 }, (_, i) => mas(hoy, -i - 1)), prov = (n: number) => `00000000-0000-4000-9000-0000000009${String(n).padStart(2, '0')}`;
  const usos = almacen.consumos!.map((c) => ({ ...c, clase: 'materia_prima', turno_id: c.linea_id === H ? `tH-${c.fecha}` : `tL-${c.fecha}`, en: `${c.fecha}T20:00:00Z` }));
  const turnos: TurnoAbasto[] = dias.flatMap((fecha, i) => [{ id: `tH-${fecha}`, fecha, linea_id: H, estado: i ? 'aprobado' : 'cerrado', turno: 'Noche', jefe: 'Jefatura de ejemplo', producido: 33000, lotes: ['EJ-H1'] }, { id: `tL-${fecha}`, fecha, linea_id: L, estado: 'aprobado', turno: 'Día', jefe: 'Jefatura de ejemplo 2', producido: 13720, lotes: [] }]);
  const rec = (n: number, producto_id: string, p: number, neto: number | null, y: Partial<RecepcionAbasto> = {}): RecepcionAbasto => ({ id: `r${n}`, fecha: `${mas(hoy, -n)}T14:00:00Z`, producto_id, proveedor_id: prov(p), proveedor: `Proveedor de ejemplo ${p}`, tercero_id: `ter-${p}`, neto, estado: 'cerrada', decision: 'aceptada', guia: `G-EJ-${n}`, lote_id: null, resultados: [], ...y });
  const abasto: DatosAbasto = {
    usos, turnos, lineas: [{ id: H, nombre: 'Harina integral', producto_id: P.harina, materia_id: P.soyaA, porDia: false, nominal: 2000, factor: 0.8, rendimiento: 97, rechazo: null }, { id: L, nombre: 'Soya para leche', producto_id: P.leche, materia_id: P.soyaB, porDia: true, nominal: 1000, factor: null, rendimiento: 98, rechazo: 2 }],
    arribos: [{ producto_id: P.soyaA, fecha: mas(hoy, 9), kg: 90000, proveedor: 'Proveedor de ejemplo 1' }, { producto_id: P.sesamo, fecha: mas(hoy, -2), kg: 5000, proveedor: null }],
    ordenes: [{ id: 'o1', numero: 'OC-EJ-1', proveedor: 'Proveedor de ejemplo 1', tercero_id: 'ter-1', categoria: 'soya', fecha: mas(hoy, -20), espera: mas(hoy, -3), estado: 'aprobada', aprobada: `${mas(hoy, -19)}T15:00:00Z`, lineas: [{ texto: 'Soya a granel', unidad: 't', pedido: 100, recibido: 60, productos: [P.soyaA] }], ultima: mas(hoy, -5) }, { id: 'o2', numero: 'OC-EJ-2', proveedor: 'Proveedor de ejemplo 2', tercero_id: 'ter-2', categoria: 'aditivos', fecha: mas(hoy, -15), espera: mas(hoy, -6), estado: 'cerrada', aprobada: null, lineas: [{ texto: 'Sésamo', unidad: 't', pedido: 20, recibido: 20, productos: [P.sesamo] }], ultima: mas(hoy, -7) }],
    recepciones: [rec(2, P.soyaA, 1, 30000, { lote_id: r.de('EJ-A1').id, resultados: [{ que: 'Humedad', valor: 12.5 }] }), rec(4, P.soyaA, 1, 30000), rec(6, P.soyaA, 2, 20000, { decision: 'rechazada', estado: 'rechazada' }), rec(8, P.soyaA, 2, null, { decision: null, estado: 'en_planta' }), rec(7, P.sesamo, 2, 20000, { decision: null })],
    his: { producto_id: P.ext, movimientos: dias.flatMap((fecha) => [{ fecha, tipo: 'produccion', kg: 200 }, { fecha, tipo: 'consumo', kg: -150 }, { fecha, tipo: 'anulacion_consumo', kg: 50 }]), pendiente: { total: 6000, tope: 6000, silo: 'EXT-1', silo_soya: 'SOYA-A', soya: 260000, turnos: [{ id: 'p1', fecha: mas(hoy, -1), turno: 'Noche', responsable: 'Jefatura de ejemplo', kg: 6000 }] } },
    internos: [{ producto_id: P.ext, movimientos: dias.flatMap((fecha) => [{ fecha, tipo: 'produccion', kg: 200 }]) }, { producto_id: P.desc, movimientos: [{ fecha: mas(hoy, -1), tipo: 'produccion', kg: 300 }, { fecha: mas(hoy, -2), tipo: 'anulacion_produccion', kg: -30 }] }],
    precios: [{ producto_id: P.soyaA, precio_t: 3000, moneda: 'BOB', tipo: 'aprobado', de: 'Compra 1', revisar: null }], veCostos: true, limites: [{ producto_id: P.soyaA, nombre: 'Humedad', unidad: '%', minimo: null, maximo: 13, retiene: true }], resultados: new Map(), bultos: [],
  };
  const panel = (y: Partial<DatosAbasto> = {}, a: Partial<DatosAlmacen> = {}, z: Partial<DatosPanel> = {}) => r.panel({ almacen: { ...almacen, ...a, abasto: { ...abasto, ...y } }, ...z });
  return { ...r, abasto, panel, H, L };
}
