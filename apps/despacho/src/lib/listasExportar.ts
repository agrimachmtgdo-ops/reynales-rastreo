import 'server-only';
import type { CalculoPedido } from './cartera';
import { codigoCotizacion, diaDeCierre, ESTADOS_COTIZACION, nombreMotivoPerdida, revisarPiso } from './cotizaciones';
import { FILTROS_COTIZACION, importeDe, netoCotizacion, netoLinea, productosCotizacion, totalesPorMoneda, valorCotizacion, type FilaCotizacion, type FiltrosCotizaciones, type listaCotizaciones } from './cotizacionesLista';
import { textoFaltaCarga } from './documentosCarga';
import { fechaHoraBo } from './fechas';
import { nombrePais } from './paises';
import { nombreEstadoPedido, plural } from './pedidos';
import { FILTROS_PEDIDO, pedidoAbierto, totalesPedidos, type FilaPedido, type FiltrosPedidos, type ListaPedidos } from './pedidosLista';
import { celdaFecha, celdaFechaHora, libroXlsx, type CeldaExcel, type Hoja } from './xlsx';

/** Excel de las listas de Pedidos y Cotizaciones: las mismas filas, en el mismo orden y con los mismos totales que la pantalla. */

const r2 = (n: number) => Math.round(n * 100) / 100;
const MONEDA = { USD: 'USD', BOB: 'Bs' } as const;

function encabezado(empresa: string, nombre: string, filtros: (string | false | undefined)[], registros: number, uno: string, varios: string, emitido: Date): string[] {
  return [
    `${empresa} · ${nombre}`,
    `Filtros: ${filtros.filter(Boolean).join(' · ')}`,
    `Emitido el ${fechaHoraBo(emitido.toISOString())} (hora de Bolivia) · ${plural(registros, uno, varios)}`,
  ];
}
const busqueda = (q: string | undefined) => q?.trim() && `Búsqueda: «${q.trim()}»`;

export interface CondicionPedido { pedido_id: string; precio_t: number; moneda: 'USD' | 'BOB' }
export interface DatosLibroPedidos {
  empresa: string; emitido: Date; filtros: FiltrosPedidos; cliente: string | null; lista: ListaPedidos;
  /** Precio de cada pedido que el usuario puede ver; null si su perfil no ve precios (el archivo sale sin esas columnas). */
  condiciones: Map<string, CondicionPedido> | null;
}

export function libroPedidos({ empresa, emitido, filtros, cliente, lista, condiciones }: DatosLibroPedidos): Buffer {
  const { pedidos, abiertos, calc, enRiesgo, faltaCarga } = lista;
  const titulo = encabezado(empresa, 'Pedidos', [
    `Estado: ${FILTROS_PEDIDO.find(([v]) => v === (filtros.estado ?? ''))?.[1] ?? filtros.estado}`,
    filtros.cliente ? `Cliente: ${cliente ?? filtros.cliente}` : 'Todos los clientes', busqueda(filtros.q),
  ], pedidos.length, 'pedido', 'pedidos', emitido);
  const importe = (p: FilaPedido) => { const k = condiciones?.get(p.id); return k ? importeDe(Number(k.precio_t), Number(p.toneladas)) : null; };
  const fila = (p: FilaPedido): CeldaExcel[] => {
    const c: CalculoPedido = calc(p);
    const k = condiciones?.get(p.id);
    return [
      p.codigo, p.orden_compra, p.cliente?.razon_social, p.producto, p.incoterm, p.destino?.nombre, p.destino?.pais ? nombrePais(p.destino.pais) : null,
      nombreEstadoPedido(p.estado, p.cerrado_en), pedidoAbierto(p) && p.prioridad && p.prioridad !== 'normal' ? p.prioridad.charAt(0).toUpperCase() + p.prioridad.slice(1) : null,
      r2(c.pedidas), r2(c.sinProgramar), r2(c.enviadas), r2(c.entregadas), r2(c.enCamino), r2(c.saldo),
      c.pedidas > 0 ? Math.min(100, Math.round((c.enviadas / c.pedidas) * 100)) : 0, c.estimados > 0,
      celdaFecha(p.entrega_hasta), celdaFecha(c.proximaCarga), enRiesgo(p), enRiesgo(p) ? c.riesgos.join('; ') : null,
      textoFaltaCarga(faltaCarga.get(p.id) ?? []) || null, celdaFechaHora(p.creado_en),
      ...(condiciones ? [k ? MONEDA[k.moneda] : null, k ? Number(k.precio_t) : null, importe(p)] : []),
    ];
  };
  const totales = (nombre: string, filas: FilaPedido[]): CeldaExcel[] => {
    const t = totalesPedidos(lista, filas);
    return [nombre, t.pedidos, r2(t.pedidas), r2(t.sinProgramar), r2(t.enviadas), r2(t.entregadas), r2(t.saldo)];
  };
  const porMoneda: CeldaExcel[][] = condiciones ? [
    [], ['Importe de los pedidos del archivo, por moneda'], ['Moneda', 'Pedidos', 'Toneladas', 'Importe'],
    ...(['USD', 'BOB'] as const).flatMap((m) => {
      const suyos = pedidos.filter((p) => condiciones.get(p.id)?.moneda === m);
      return suyos.length ? [[MONEDA[m], suyos.length, r2(suyos.reduce((t, p) => t + Number(p.toneladas), 0)), r2(suyos.reduce((t, p) => t + importe(p)!, 0))]] : [];
    }),
    ...(pedidos.some((p) => !condiciones.has(p.id)) ? [['Sin precio registrado o que usted no puede ver', pedidos.filter((p) => !condiciones.has(p.id)).length]] : []),
  ] : [];
  return libroXlsx([
    {
      nombre: 'Pedidos', titulo, filtro: true,
      encabezado: ['Pedido', 'Orden de compra', 'Cliente', 'Producto', 'Incoterm', 'Destino', 'País', 'Estado', 'Prioridad', 'Pedidas (t)', 'Sin programar (t)', 'Despachadas (t)', 'Entregadas (t)',
        'En camino (t)', 'Saldo por enviar (t)', 'Avance %', 'Con peso estimado', 'Fecha límite', 'Próxima carga', 'En riesgo', 'Motivo del riesgo', 'Falta para cargar', 'Creado',
        ...(condiciones ? ['Moneda', 'Precio neto por t', 'Importe'] : [])],
      anchos: [14, 16, 30, 26, 9, 22, 12, 17, 10, 12, 12, 13, 13, 12, 13, 9, 10, 12, 12, 9, 40, 26, 17, 8, 13, 15],
      filas: pedidos.map(fila),
    },
    {
      nombre: 'Totales', titulo, anchos: [44, 10, 14, 16, 16, 14, 18],
      encabezado: ['Grupo', 'Pedidos', 'Pedidas (t)', 'Sin programar (t)', 'Despachadas (t)', 'Entregadas (t)', 'Saldo por enviar (t)'],
      filas: [totales('Pedidos del archivo', pedidos), totales('Abiertos (tarjetas y pie de la pantalla)', abiertos), ...porMoneda],
    },
  ]);
}

export interface DatosLibroCotizaciones {
  empresa: string; emitido: Date; hoy: string; filtros: FiltrosCotizaciones; comerciales: Map<string, string>; lista: ReturnType<typeof listaCotizaciones>;
}

export function libroCotizaciones({ empresa, emitido, hoy, filtros, comerciales, lista }: DatosLibroCotizaciones): Buffer {
  const { filas, abiertas, estado } = lista;
  const titulo = encabezado(empresa, 'Cotizaciones', [
    `Estado: ${FILTROS_COTIZACION.find(([v]) => v === (filtros.ver ?? ''))?.[1] ?? FILTROS_COTIZACION[0]![1]}`,
    filtros.comercial ? `Comercial: ${comerciales.get(filtros.comercial) ?? 'Sin nombre'}` : 'Todos los comerciales', busqueda(filtros.q),
  ], filas.length, 'cotización', 'cotizaciones', emitido);
  const fila = (c: FilaCotizacion): CeldaExcel[] => {
    const e = estado(c);
    const tc = c.tipo_cambio != null ? Number(c.tipo_cambio) : null;
    return [
      codigoCotizacion(c), ESTADOS_COTIZACION[e], c.cliente?.razon_social, c.cliente?.pais ? nombrePais(c.cliente.pais) : null, productosCotizacion(c).join('; '), r2(Number(c.toneladas)),
      c.incoterm, c.lugar?.nombre, celdaFecha(c.despacho_desde), celdaFecha(c.despacho_hasta),
      MONEDA[c.moneda], c.lineas.length > 1 ? null : netoCotizacion(c), valorCotizacion(c), tc,
      c.lineas.some((l) => l.precio_piso != null && revisarPiso(netoLinea(l), Number(l.precio_piso), c.moneda, tc).bajo),
      celdaFechaHora(c.emitida_en), celdaFecha(c.vence_el), celdaFecha(c.aprobada_en), celdaFecha(diaDeCierre(c, hoy)),
      nombreMotivoPerdida(c.perdida_motivo), c.perdida_detalle, celdaFechaHora(c.proximo_seguimiento), c.contacto,
      c.comercial_id ? comerciales.get(c.comercial_id) ?? null : null, Boolean(c.pedido_id), celdaFechaHora(c.creado_en), celdaFechaHora(c.actualizado_en),
    ];
  };
  const totales = (nombre: string, l: FilaCotizacion[]): CeldaExcel[][] => totalesPorMoneda(l).map((t) => [nombre, MONEDA[t.moneda], t.cotizaciones, t.toneladas, t.importe]);
  const hojas: Hoja<CeldaExcel>[] = [
    {
      nombre: 'Cotizaciones', titulo, filtro: true,
      encabezado: ['Proforma', 'Estado', 'Cliente', 'País', 'Productos', 'Toneladas', 'Incoterm', 'Lugar de entrega', 'Despacho desde', 'Despacho hasta', 'Moneda', 'Precio neto por t', 'Importe',
        'Tipo de cambio', 'Bajo el piso', 'Emitida', 'Vence el', 'Aprobada', 'Fecha de cierre', 'Motivo de pérdida', 'Detalle', 'Próximo seguimiento', 'Contacto', 'Comercial', 'Con pedido', 'Creada', 'Modificada'],
      anchos: [12, 17, 30, 12, 34, 11, 9, 22, 12, 12, 8, 13, 15, 10, 9, 17, 12, 12, 13, 22, 30, 17, 22, 22, 9, 17, 17],
      filas: filas.map(fila),
    },
    {
      nombre: 'Totales', titulo, encabezado: ['Grupo', 'Moneda', 'Cotizaciones', 'Toneladas', 'Importe'], anchos: [44, 9, 13, 14, 18],
      filas: [
        ...totales('Total de la lista', filas),
        ...totales('Abiertas (tarjetas de la pantalla)', abiertas),
      ],
    },
  ];
  return libroXlsx(hojas);
}
