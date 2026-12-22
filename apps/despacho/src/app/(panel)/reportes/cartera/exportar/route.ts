import { descarga } from '@/lib/supabase/server';
import { celdaCsv } from '@/lib/csv';
import { cargarCartera } from '@/lib/carteraServidor';
import { calcularPedido } from '@/lib/cartera';
import { ESTADO_PEDIDO, formatoFecha } from '@/lib/pedidos';
import { hoyBolivia } from '@/lib/reportes';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes. celdaCsv neutraliza fórmulas (R1, QA-R9).
const celda = celdaCsv;
const num = (n: number) => (Math.round(n * 100) / 100).toString().replace('.', ',');
const uuid = (v: string | null) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : undefined);

/** Exporta la cartera (un renglón por envío) con los mismos filtros de la página. */
async function generar(peticion: Request) {
  const u = new URL(peticion.url).searchParams;
  const { pedidos, error } = await cargarCartera({ cliente: uuid(u.get('cliente')), producto: uuid(u.get('producto')) });
  if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  const hoy = hoyBolivia();
  const encabezado = [
    'Pedido', 'Orden de compra', 'Cliente', 'Producto', 'Destino', 'Incoterm', 'Estado del pedido', 'TN pedidas', 'TN despachadas del pedido',
    'Saldo del pedido', 'Fecha límite', 'Envío', 'Estado del envío', 'TN del envío', 'Carga planificada', 'Entrega vigente',
    'TN despachadas del envío', 'TN entregadas del envío', 'Saldo del envío', 'Camiones necesarios', 'Camiones salidos', 'Atrasado', 'Días de atraso', 'En riesgo',
  ];
  const lineas: string[] = [];
  for (const p of pedidos.map((x) => calcularPedido(x, hoy))) {
    const base = [
      p.pedido.codigo, p.pedido.orden_compra ?? '', p.pedido.cliente, p.pedido.producto, p.pedido.destino, p.pedido.incoterm,
      p.atrasado ? 'Atrasado' : ESTADO_PEDIDO[p.pedido.estado] ?? p.pedido.estado, num(p.pedidas), num(p.enviadas), num(p.saldo),
      formatoFecha(p.pedido.entrega_hasta),
    ];
    const envios = p.envios.length ? p.envios : [null];
    for (const e of envios) {
      lineas.push([...base, ...(e ? [
        e.envio.numero, e.envio.estado, num(e.programadas), formatoFecha(e.envio.fecha_carga_planificada), formatoFecha(e.envio.entrega_vigente),
        num(e.enviadas), num(e.entregadas), num(e.saldo), e.camionesNecesarios, e.camionesSalidos, e.atrasado ? 'Sí' : 'No', e.diasAtraso || '', e.enRiesgo ? 'Sí' : 'No',
      ] : ['Sin envíos', '', '', '', '', '', '', '', '', '', '', '', ''])].map(celda).join(';'));
    }
  }
  return new Response('﻿' + [encabezado.join(';'), ...lineas].join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="cartera-${hoy}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
