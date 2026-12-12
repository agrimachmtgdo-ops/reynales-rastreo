import 'server-only';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { libroXlsx, type Hoja } from '@/lib/xlsx';
import {
  agrupar, camionesFaltantes, diaBolivia, horaMin, leerFiltros, nombreEstado, nombrePais, textoFiltros, textoPresentacion,
  type FilaDespacho, type FiltrosDespacho, type Totales,
} from './despachos';
import { cargarReporteDespachos, nombreAutor } from './despachosServidor';
import { empresaPublica } from './empresa';

/** Lo que usan el Excel y el PDF: permisos, filtros de la URL, filas, totales, autor y fecha de emisión. */
export async function datosDespachosExportar(url: string): Promise<
  { ok: false; respuesta: Response } |
  { ok: true; f: FiltrosDespacho; filas: FilaDespacho[]; t: Totales; programado: number; filtros: string; autor: string; emitido: string; empresa: string }
> {
  const sp = new URL(url).searchParams;
  const p: Record<string, string | string[]> = {};
  for (const k of new Set(sp.keys())) p[k] = ['prod', 'cli', 'dest'].includes(k) ? sp.getAll(k) : sp.get(k)!;
  const f = { ...leerFiltros(p, hoyBolivia()), todos: true };
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veReportesPlanta && !permisos.esComercial) return { ok: false, respuesta: new Response('Sin acceso a este reporte.', { status: 403 }) };
  const [r, autor] = await Promise.all([cargarReporteDespachos(supabase, f), nombreAutor(supabase)]);
  if (r.error) return { ok: false, respuesta: new Response(`No se pudo leer: ${r.error}`, { status: 500 }) };
  const emitido = new Intl.DateTimeFormat('es-BO', { timeZone: 'America/La_Paz', dateStyle: 'short', timeStyle: 'short' }).format(new Date());
  return { ok: true, f, filas: r.filas, t: r.t, programado: r.programado, filtros: textoFiltros(f, r.opciones), autor, emitido, empresa: (await empresaPublica()).nombre_corto };
}

const r2 = (n: number | null) => (n == null ? null : Math.round(n * 100) / 100);
const fecha = (iso: string) => { const d = diaBolivia(iso); return `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)} ${horaMin(iso)}`; };

/** Libro con dos hojas: Resumen (cifras y agrupaciones) y Detalle (una fila por producto de cada camión). Sin costos. */
export function libroDespachos(d: Extract<Awaited<ReturnType<typeof datosDespachosExportar>>, { ok: true }>): Buffer {
  const titulo = [`${d.empresa} · Despachos de planta`, d.filtros, `Emitido ${d.emitido} por ${d.autor} · toneladas de balanza; sin ticket = previsto`];
  const faltan = camionesFaltantes(d.t.toneladas, d.programado);
  const resumen: (string | number | null)[][] = [
    ['Camiones despachados', d.t.camiones, null, null],
    ['Toneladas despachadas', r2(d.t.toneladas), null, null],
    ['· pesadas en balanza', r2(d.t.pesadas), null, null],
    ['· previstas (sin ticket)', r2(d.t.previstas), `${d.t.sinTicket} camiones`, null],
    ['Programado en el rango (t)', r2(d.programado), null, null],
    ['Despachado ÷ programado (%)', d.programado > 0 ? r2((100 * d.t.toneladas) / d.programado) : null, faltan ? `faltaron ${faltan} camiones` : null, null],
    ['Sacos', d.t.sacos, null, null],
    ['Granel (t)', r2(d.t.granelT), null, null],
    ['Clientes', d.t.clientes, null, null],
    ['Destinos', d.t.destinos, null, null],
    ...d.t.fuera.map((x) => [`Fuera del filtro, no suma: ${x.producto}`, r2(x.toneladas), `${x.sacos} sacos`, x.misiones.join(', ')]),
  ];
  for (const [por, nombre] of [['producto', 'Por producto'], ['cliente', 'Por cliente'], ['destino', 'Por destino'], ['dia', 'Por día']] as const) {
    resumen.push([null, null, null, null], [nombre, 'Toneladas', 'Camiones', 'Sacos']);
    for (const g of agrupar(d.filas, por)) resumen.push([g.nombre, r2(g.toneladas), g.camiones, g.sacos]);
  }
  const hojaResumen: Hoja = { nombre: 'Resumen', titulo, encabezado: ['Concepto', 'Valor', 'Detalle', 'Misiones'], anchos: [38, 14, 18, 30], filas: resumen };
  const hojaDetalle: Hoja = {
    nombre: 'Detalle',
    titulo,
    encabezado: ['Salida de planta', 'Misión', 'Pedido', 'Orden de compra', 'Cliente', 'Destino', 'País', 'Incoterm', 'Transbordo', 'Sigue en',
      'Producto', 'Presentación', 'Lote', 'Sacos', 'Toneladas (línea)', 'Suma al total', 'Toneladas del camión', 'Peso', 'Bruto (kg)', 'Tara (kg)', 'Ticket',
      'Placa', 'Transportista', 'Chofer', 'Precinto', 'Factura', 'Guía', 'DEX', 'Estado del viaje'],
    anchos: [17, 13, 13, 13, 26, 18, 9, 9, 10, 14, 26, 11, 12, 8, 11, 9, 11, 10, 11, 10, 12, 11, 24, 22, 12, 12, 12, 14, 16],
    filas: d.filas.flatMap((x) => x.lineas.map((l) => [
      fecha(x.salida), x.mision, x.pedido, x.orden_compra, x.cliente, x.destino, nombrePais(x.pais), x.incoterm, x.transbordo ? 'Sí' : 'No', x.sigueEn.join(', ') || null,
      l.producto, textoPresentacion(l.presentacion) || null, l.lote, l.unidades, r2(l.toneladas), l.suma ? 'Sí' : 'No', r2(x.toneladas), x.pesado ? 'Balanza' : 'Previsto (sin ticket)',
      x.peso_bruto_kg, x.tara_kg, x.ticket_balanza, x.placa, x.transportista, x.chofer, x.precinto, x.factura, x.guia, x.dex,
      x.diasFrontera != null ? `${nombreEstado(x.estado)} · ${Math.floor(x.diasFrontera)} días` : nombreEstado(x.estado),
    ])),
  };
  return libroXlsx([hojaResumen, hojaDetalle]);
}
