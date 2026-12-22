import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { periodoMes } from '@/lib/tendencia';
import { TEXTO_MEDIO } from '@/lib/estiba';
import { mesValido, rangoSemana } from '@/lib/estibaHistorial';
import { cargarMovimientosEstiba } from '@/lib/estibaServidor';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number) => (Math.round(n * 100) / 100).toString().replace('.', ',');
const linea = (xs: unknown[]) => xs.map(celda).join(';');
const dia = (f: string) => f.split('-').reverse().join('/');
const uuid = (x: string | null) => (x && /^[0-9a-f-]{36}$/i.test(x) ? x : undefined);

/** P5 · Pagos de estiba del mes para contabilidad (opcional: una sola cuadrilla). Solo quien ve costos. */
async function generar(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.manejaDineroEstiba) return new Response('Sin permiso.', { status: 403 });
  const url = new URL(peticion.url);
  const hoy = hoyBolivia();
  const mes = mesValido(url.searchParams.get('mes'), hoy);
  const cuadrilla = uuid(url.searchParams.get('cuadrilla'));
  const { desde, hasta, nombre } = periodoMes(mes, hoy);
  const { error, lista } = await cargarMovimientosEstiba(supabase, desde, hasta, cuadrilla);
  if (error) return new Response(`No se pudo exportar: ${error}`, { status: 500 });
  const base = url.origin;
  const filas = [
    linea([`Pagos de estiba · ${nombre}${cuadrilla && lista[0] ? ` · ${lista[0].cuadrilla}` : ''}`]),
    linea([`Del ${dia(desde)} al ${dia(hasta)}. Los anulados no suman.`]),
    '',
    linea(['Fecha', 'Tipo', 'Recibo N.º', 'Cuadrilla', 'Jefe', 'Semana trabajada', 'Monto (Bs)', 'Medio', 'Referencia', 'Recibió', 'C.I.', 'Comprobante', 'Nota', 'Registró', 'Estado']),
    ...lista.map((m) => linea([
      dia(m.fecha), m.tipo === 'anticipo' ? 'Anticipo' : 'Pago de semana', m.numero ?? '', m.cuadrilla, m.jefe, rangoSemana(m.semana),
      num(m.monto), m.medio ? TEXTO_MEDIO[m.medio] : '', m.referencia ?? '', m.recibio ?? '', m.recibio_ci ?? '',
      m.comprobante ? `${base}/almacen/estiba/comprobante/${m.id}` : (m.monto > 0 ? 'FALTA' : ''), m.nota ?? '', m.registro ?? '',
      m.anulado ? `Anulado: ${m.motivo_anulacion ?? ''}` : m.supera_tope ? 'Vigente · sobre el tope' : 'Vigente',
    ])),
    '',
    linea(['Total vigente (Bs)', '', '', '', '', '', num(lista.filter((m) => !m.anulado).reduce((s, m) => s + m.monto, 0))]),
  ];
  return new Response('﻿' + filas.join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="pagos-estiba-${mes}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
