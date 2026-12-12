import { costosPor, resumirCostos, textoAjuste, textoTarifa, type CamionCosto, type GrupoCosto } from './costos';
import type { Hoja } from './xlsx';

const r2 = (n: number | null | undefined) => (n === null || n === undefined || !Number.isFinite(n) ? null : Math.round(n * 100) / 100);
const fechaHora = (iso: string) => new Intl.DateTimeFormat('es-BO', { dateStyle: 'short', timeStyle: 'short', timeZone: 'America/La_Paz' }).format(new Date(iso));

const grupo = (nombre: string, primera: string, viajes: string, grupos: GrupoCosto[], titulo: string[]): Hoja => ({
  nombre, titulo,
  encabezado: [primera, viajes, 'Toneladas', 'Costo total (Bs)', 'Costo por TN (Bs)', 'Camiones sin costo'],
  filas: grupos.map((g) => [g.nombre, g.viajes, r2(g.toneladas), r2(g.costo), r2(g.costoPorTn), g.sinCosto]),
});

/** Detalle por camión (también es la hoja «Costos» del Excel del reporte del mes). */
export function hojaCamiones(camiones: CamionCosto[], titulo: string[], nombre = 'Camiones'): Hoja {
  return {
    nombre, titulo,
    encabezado: ['Misión', 'Tramo', 'Salida', 'Entrega', 'Cliente', 'Origen', 'Destino', 'Transportista', 'Placa', 'Toneladas', 'Tarifa',
      'Origen de la tarifa', 'Tarifa (Bs)', 'Ajuste', 'Ajuste (Bs)', 'Costo (Bs)', 'Referencia ($us)', 'T/C del viaje', 'Sin tarifa'],
    filas: camiones.map((c) => [c.mision_codigo, c.tramo, fechaHora(c.salida), c.entrega ? fechaHora(c.entrega) : 'En camino', c.cliente, c.origen, c.destino, c.transportista, c.placa,
      r2(c.toneladas), textoTarifa(c), c.origen_tarifa === 'directo' ? 'Camión' : c.origen_tarifa === 'solicitud' ? 'Solicitud' : null,
      r2(c.costo_tarifa_bs), textoAjuste(c), r2(c.ajuste_bs), r2(c.costo_bs), r2(c.costo_usd), c.tipo_cambio ?? null, c.sin_tarifa]),
  };
}

export function hojasCostos(camiones: CamionCosto[], titulo: string[]): Hoja[] {
  const r = resumirCostos(camiones);
  return [
    {
      nombre: 'Resumen', titulo,
      encabezado: ['Indicador', 'Valor', 'Sobre'],
      filas: [
        ['Costo total del flete (Bs)', r2(r.total), `${r.camiones} camiones de ${r.misiones} misiones`],
        ['Costo total del flete ($us)', r2(r.totalUsd), 'solo referencia: tipo de cambio del día de cada viaje'],
        ['Costo por tonelada ($us)', r2(r.costoPorTnUsd), 'solo referencia'],
        ['Costo por tonelada (Bs)', r2(r.costoPorTn), `${r.misionesCompletas} misiones con costo en todos sus camiones · ${r2(r.toneladasCompletas)} TN`],
        ['Costo promedio por camión (Bs)', r2(r.costoPorViaje), `${r.camiones - r.sinCosto} camiones con costo`],
        ['Camiones sin tarifa (%)', r.pctSinTarifa === null ? null : Math.round(r.pctSinTarifa * 1000) / 10, `${r.sinTarifa} de ${r.camiones}`],
        ['Toneladas entregadas', r2(r.toneladas), 'peso de balanza del tramo 1'],
      ],
      anchos: [34, 16, 70],
    },
    grupo('Por ruta', 'Ruta', 'Misiones', costosPor(camiones, 'ruta'), titulo),
    grupo('Por transportista', 'Transportista', 'Camiones', costosPor(camiones, 'transportista'), titulo),
    grupo('Por cliente', 'Cliente', 'Misiones', costosPor(camiones, 'cliente'), titulo),
    hojaCamiones(camiones, titulo),
  ];
}
