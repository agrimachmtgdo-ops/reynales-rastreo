/**
 * Lista de cotizaciones: qué se lee, qué filtra y qué suma. La usan la pantalla y su Excel, para que no puedan separarse.
 */
import type { SupabaseClient } from '@supabase/supabase-js';
import { dinero } from './comercial.ts';
import { codigoCotizacion, diaDeCierre, estadoVisible, precioNeto, type Cotizacion, type EstadoCotizacion } from './cotizaciones.ts';
import { exactamenteTodas, todasLasFilas } from './paginar.ts';
import { sumarDias } from './pedidos.ts';

export type FilaCotizacion = Cotizacion & {
  cliente: { razon_social: string; pais: string | null } | null;
  producto: { nombre: string } | null;
  lugar: { nombre: string } | null;
  lineas: { orden: number; toneladas: number; precio_base: number; precio_piso: number | null; producto: { nombre: string } | null; descuentos: { tipo: 'monto_t' | 'pct'; valor: number }[] }[];
};
export type Moneda = Cotizacion['moneda'];

export const FILTROS_COTIZACION: [string, string][] = [['', 'Abiertas'], ['semana', 'Vencen esta semana'], ['aprobadas', 'Aprobadas'], ['cerradas', 'Perdidas y vencidas'], ['todas', 'Todas']];
const ABIERTAS: EstadoCotizacion[] = ['borrador', 'pendiente_aprobacion', 'enviada'];

export interface FiltrosCotizaciones { ver?: string; q?: string; comercial?: string }

/** Todas las que puede ver el usuario (la base entrega a cada comercial las de sus clientes). `exacta`: para un archivo. */
export async function leerCotizaciones(supabase: SupabaseClient, exacta = false): Promise<{ filas: FilaCotizacion[]; error?: string; codigo?: string }> {
  const consulta = (d: number, h: number) => supabase.from('cotizaciones')
    .select('*, cliente:clientes(razon_social, pais), producto:productos(nombre), lugar:ubicaciones!cotizaciones_lugar_id_fkey(nombre), lineas:cotizacion_lineas!cotizacion_lineas_cotizacion_id_fkey(orden, toneladas, precio_base, precio_piso, producto:productos(nombre), descuentos:cotizacion_descuentos(tipo, valor))')
    .neq('estado', 'reemplazada').order('creado_en', { ascending: false }).order('id').range(d, h);
  const r = exacta
    ? await exactamenteTodas(consulta, () => supabase.from('cotizaciones').select('id', { count: 'exact', head: true }).neq('estado', 'reemplazada'))
    : await todasLasFilas(consulta);
  return { ...r, filas: (r.filas as unknown as FilaCotizacion[]).map((c) => ({ ...c, lineas: [...(c.lineas ?? [])].sort((a, b) => a.orden - b.orden) })) };
}

const r2 = (n: number) => Math.round(n * 100) / 100;
export const netoLinea = (l: FilaCotizacion['lineas'][number]) => precioNeto(Number(l.precio_base), l.descuentos.map((d) => ({ ...d, valor: Number(d.valor) })));
/** Neto por tonelada del primer producto. */
export const netoCotizacion = (c: FilaCotizacion) => (c.lineas[0] ? netoLinea(c.lineas[0]) : Number(c.precio_base));
/** Precio por toneladas al centavo, en enteros: 394,34 × 10,25 da 4.041,99 y no 4.041,98 por los decimales de la máquina. */
export const importeDe = (precio: number, toneladas: number) => Math.round((Math.round(precio * 100) * Math.round(toneladas * 100)) / 100) / 100;
/** Importe en la moneda de la cotización. */
export const valorCotizacion = (c: FilaCotizacion) =>
  (c.lineas.length ? r2(c.lineas.reduce((s, l) => s + importeDe(netoLinea(l), Number(l.toneladas)), 0)) : importeDe(netoCotizacion(c), Number(c.toneladas)));
export const productosCotizacion = (c: FilaCotizacion) => (c.lineas.length ? c.lineas.map((l) => l.producto?.nombre ?? '—') : [c.producto?.nombre ?? '—']);

export interface TotalMoneda { moneda: Moneda; cotizaciones: number; toneladas: number; importe: number }
/** Totales de cada moneda por separado: nunca se suman bolivianos con dólares. */
export function totalesPorMoneda(filas: FilaCotizacion[]): TotalMoneda[] {
  return (['USD', 'BOB'] as const).map((moneda) => {
    const suyas = filas.filter((c) => c.moneda === moneda);
    return { moneda, cotizaciones: suyas.length, toneladas: r2(suyas.reduce((t, c) => t + Number(c.toneladas), 0)), importe: r2(suyas.reduce((t, c) => t + valorCotizacion(c), 0)) };
  }).filter((t) => t.cotizaciones > 0);
}
/** «USD 1.200 · Bs 3.400»; sin cotizaciones, «USD 0». */
export const textoPorMoneda = (t: TotalMoneda[]) => (t.length ? t.map((x) => dinero(x.importe, x.moneda)).join(' · ') : dinero(0, 'USD'));

/** Lo que muestra la lista con esos filtros, en su orden, y las cifras de las tarjetas. */
export function listaCotizaciones(todas: FilaCotizacion[], f: FiltrosCotizaciones, hoy: string) {
  const estado = (c: FilaCotizacion) => estadoVisible(c, hoy);
  const finSemana = sumarDias(hoy, 7);
  const venceEnSemana = (c: FilaCotizacion) => estado(c) === 'enviada' && !!c.vence_el && c.vence_el <= finSemana;
  const esAbierta = (c: FilaCotizacion) => ABIERTAS.includes(estado(c));
  const ver = f.ver ?? '';
  const q = f.q?.trim().toLowerCase() ?? '';
  const filas = todas
    .filter((c) => ver === 'todas' ? true
      : ver === 'semana' ? venceEnSemana(c)
      : ver === 'aprobadas' ? estado(c) === 'aprobada'
      : ver === 'cerradas' ? ['perdida', 'vencida'].includes(estado(c))
      : esAbierta(c))
    .filter((c) => !f.comercial || c.comercial_id === f.comercial)
    .filter((c) => !q || [codigoCotizacion(c), c.cliente?.razon_social, c.producto?.nombre, c.lineas.map((l) => l.producto?.nombre ?? '').join(' '), c.contacto].some((t) => t?.toLowerCase().includes(q)));

  const abiertas = todas.filter(esAbierta);
  const enviadas = abiertas.filter((c) => estado(c) === 'enviada');
  const mes = hoy.slice(0, 7);
  const cerradasMes = todas.filter((c) => diaDeCierre(c, hoy)?.slice(0, 7) === mes);
  const aprobadasMes = cerradasMes.filter((c) => c.estado === 'aprobada');
  const toneladas = (l: FilaCotizacion[]) => r2(l.reduce((t, c) => t + Number(c.toneladas), 0));
  return {
    filas, abiertas, enviadas, estado,
    borradores: abiertas.filter((c) => estado(c) === 'borrador').length,
    esperanGerencia: abiertas.filter((c) => estado(c) === 'pendiente_aprobacion').length,
    venceHoy: enviadas.filter((c) => c.vence_el === hoy).length,
    nSemana: todas.filter(venceEnSemana).length,
    tnAbiertas: toneladas(abiertas), importeAbiertas: totalesPorMoneda(abiertas),
    tnFilas: toneladas(filas), importeFilas: totalesPorMoneda(filas),
    aprobadasMes: aprobadasMes.length, tnAprobadasMes: toneladas(aprobadasMes), tnCerradasMes: toneladas(cerradasMes),
  };
}
