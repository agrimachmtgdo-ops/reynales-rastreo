import { detalleError } from '@/lib/errores';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyBolivia } from '@/lib/reportes';
import { fechaHoraBolivia } from '@/lib/programa';
import { estadoDe, lunesDe, sumaDiferencias, TEXTO_ESTADO, TEXTO_MEDIO, textoAjuste, textoSemana, textoTrabajos, type CamionEstiba, type CuadrillaLiquidacion, type Liquidacion, type Unidades } from '@/lib/estiba';

export const dynamic = 'force-dynamic';

// Excel en español usa ";" como separador; el BOM hace que lea bien las tildes.
const celda = (v: unknown) => {
  const t = v === null || v === undefined ? '' : String(v);
  return /[";\n\r]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
};
const num = (n: number | null | undefined) => (n === null || n === undefined ? '' : (Math.round(Number(n) * 1000) / 1000).toString().replace('.', ','));
const linea = (xs: unknown[]) => xs.map(celda).join(';');
const estado = (c: CuadrillaLiquidacion) => {
  if (c.tipo === 'planta') return 'No cobra';
  const e = estadoDe(c);
  if (e === 'pagada') return c.pagada_en ? `Pagada ${fechaHoraBolivia(c.pagada_en)}` : 'Pagada';
  if (e === 'aprobada') return `Aprobada${c.aprobada_por ? ` por ${c.aprobada_por}` : ''}`;
  if (e === 'cerrada') return `Cerrada${c.cerrada_por ? ` por ${c.cerrada_por}` : ''} · falta aprobar`;
  return TEXTO_ESTADO[e];
};
const origen = (d: CamionEstiba) => (d.origen === 'venta_local' ? 'Venta local' : d.origen === 'interno' ? 'Trabajo interno' : 'Camión');
const u = (x: Unidades) => [num(x.saco_50 ?? 0), num(x.saco_40 ?? 0), num(x.big_bag_1200 ?? 0), num(x.granel ?? 0)];

/** Liquidación semanal de estiba para pagar: resumen por cuadrilla y detalle por camión (solo quien ve costos). */
async function generar(peticion: Request) {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.manejaDineroEstiba) return new Response('Sin permiso.', { status: 403 });
  const pedida = new URL(peticion.url).searchParams.get('semana');
  const semana = lunesDe(pedida && /^\d{4}-\d{2}-\d{2}$/.test(pedida) ? pedida : hoyBolivia());
  const { data, error } = await supabase.rpc('liquidacion_estiba', { p_semana: semana });
  if (error) return new Response(`No se pudo exportar: ${detalleError(error)}`, { status: 500 });
  const liq = data as Liquidacion;
  const filas: string[] = [
    linea([`Liquidación de estiba · semana del ${textoSemana(semana)}`]),
    '',
    linea(['Cuadrilla', 'Tipo', 'Jefe', 'Camiones', 'Trabajos locales', 'Sacos 50 kg', 'Sacos 40 kg', 'Big bags', 'Granel (t)', 'Carga y trabajos (Bs)', 'De ello trabajos (Bs)', 'Ajustes (Bs)', 'Diferencias semanas anteriores (Bs)', 'Saldo anterior (Bs)', 'Anticipos (Bs)', 'A pagar (Bs)', 'Saldo en contra (Bs)', 'Estado', 'Pagada por', 'Cambios después del cierre (Bs)', 'Recibo N.º', 'Fecha de pago', 'Medio', 'Referencia', 'Recibió', 'C.I.']),
    ...liq.cuadrillas.map((c) => linea([
      c.nombre, c.tipo === 'planta' ? 'Planta (no cobra)' : 'Externa', c.jefe, c.camiones, c.locales ?? 0, ...u(c.unidades), num(c.monto), num(c.monto_trabajos ?? 0), num((c.ajustes ?? []).reduce((s, a) => s + Number(a.monto), 0)), num(sumaDiferencias(c)), num(c.saldo_anterior ?? 0), num(c.anticipos_bs ?? 0), num(c.total), c.saldo ? num(c.saldo) : '',
      estado(c), c.pagada_por ?? '', c.cambios_despues ? num(c.cambios_despues) : '',
      c.pago?.numero ?? '', c.pago?.fecha_pago ? c.pago.fecha_pago.split('-').reverse().join('/') : '', c.pago?.medio ? TEXTO_MEDIO[c.pago.medio] : '',
      c.pago?.referencia ?? '', c.pago?.recibio ?? '', c.pago?.recibio_ci ?? '',
    ])),
    '',
    linea(['Ajustes']),
    linea(['Cuadrilla', 'Monto (Bs)', 'Motivo']),
    ...liq.cuadrillas.flatMap((c) => (c.ajustes ?? []).map((a) => linea([c.nombre, num(a.monto), textoAjuste(a)]))),
    ...liq.cuadrillas.flatMap((c) => (c.diferencias ?? []).map((d) => linea([c.nombre, num(d.monto),
      `Diferencia de la semana del ${textoSemana(d.semana_origen)} · ${d.placa ?? 'camión'}${d.mision ? ` · ${d.mision}` : ''}`]))),
    ...liq.cuadrillas.flatMap((c) => (c.anulados ?? []).map((a) => linea([c.nombre, num(a.total), `Pago ${a.numero ?? ''} anulado ${fechaHoraBolivia(a.anulado_en)}${a.anulado_por ? ` por ${a.anulado_por}` : ''}: ${a.motivo ?? ''}`]))),
    '',
    linea(['Anticipos']),
    linea(['Cuadrilla', 'Recibo N.º', 'Fecha', 'Monto (Bs)', 'Medio', 'Referencia', 'Recibió', 'C.I.', 'Sobre el tope', 'Estado']),
    ...liq.cuadrillas.flatMap((c) => (c.anticipos ?? []).map((a) => linea([c.nombre, a.numero, a.fecha.split('-').reverse().join('/'), num(a.monto), TEXTO_MEDIO[a.medio],
      a.referencia ?? '', a.recibio, a.recibio_ci, a.supera_tope ? 'Sí' : '', a.anulado_en ? `Anulado: ${a.motivo_anulacion ?? ''}` : 'Vigente']))),
    '',
    linea(['Detalle por trabajo']),
    linea(['Cuadrilla', 'Origen', 'Fecha de carga', 'Placa', 'Misión o documento', 'Sacos 50 kg', 'Sacos 40 kg', 'Big bags', 'Granel (t)', 'Base (Bs)', 'Trabajos adicionales', 'Trabajos (Bs)', 'Monto (Bs)', 'Compartido con']),
    ...liq.cuadrillas.flatMap((c) => c.detalle.map((d) => linea([c.nombre, origen(d), fechaHoraBolivia(d.fin_carga), d.placa ?? '', d.mision, ...u(d.unidades), num(d.base ?? d.monto), textoTrabajos(d.trabajos), num(d.monto_trabajos ?? 0), num(d.monto), d.compartido_con ?? '']))),
    ...liq.sin_cuadrilla.map((d) => linea(['(sin cuadrilla)', origen(d), fechaHoraBolivia(d.fin_carga), d.placa ?? '', d.mision, ...u(d.unidades), '', textoTrabajos(d.trabajos), '', d.monto != null ? `${num(d.monto)} (estimado)` : '', ''])),
  ];
  return new Response('﻿' + filas.join('\r\n'), {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="estiba-${semana}.csv"`,
      'Cache-Control': 'no-store',
    },
  });
}

export const GET = descarga(generar);
