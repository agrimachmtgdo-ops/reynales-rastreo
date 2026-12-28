import { nombreAutor } from '@/lib/despachosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { PARTES_INV, terminadosPT } from '@/lib/panel/inventarios';
import { saldosOcultos } from '@/lib/panel/inventario';
import { accesoPanel, leerPanel } from '@/lib/panel/panelServidor';
import { leerPeriodo } from '@/lib/panel/periodo';
import { filtrosPT, hojasPT, leerFiltroPT, leerTramo, textoTramoPT } from '@/lib/panel/tablasPT';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { respuestaXlsx } from '@/lib/recepcionesExportar';
import { hoyBolivia } from '@/lib/reportes';
import { crearClienteServidor, descarga } from '@/lib/supabase/server';
import { libroXlsx } from '@/lib/xlsx';

export const dynamic = 'force-dynamic';
export const runtime = 'nodejs';

const no = (texto: string, status: number) => new Response(texto, { status, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
/** Excel de Terminados: el producto y los filtros que están en pantalla, con el mismo permiso, la misma protección del conteo y la misma cuenta. Solo lee. */
async function generar(peticion: Request) {
  const q = new URL(peticion.url).searchParams, supabase = await crearClienteServidor(), { data: permisos } = await consultarPermisosYModulos(supabase), acceso = await accesoPanel(supabase, permisos);
  if (!acceso) return no('Sin acceso al panel gerencial.', 403);
  const hoy = hoyBolivia(), [d, autor, { data: empresa }] = await Promise.all([leerPanel(supabase, acceso, leerPeriodo({}, hoy), hoy, PARTES_INV.terminados), nombreAutor(supabase), supabase.from('empresa').select('ciudad').maybeSingle()]);
  if (!d.inventario || saldosOcultos(d.inventario)) return no('No se entregan saldos: hay un conteo físico abierto o no se pudo comprobar.', 403);
  const t = terminadosPT(d); if (!t) return no('No se pudieron leer los lotes: vuelva a intentar.', 503);
  const pedido = q.get('producto') ?? '', f = t.filas.find((x) => x.id === pedido); if (pedido && !f) return no('Ese producto no está en el catálogo.', 404);
  const enT = q.get('unidad') === 't', de = (c: string) => q.get(c) ?? undefined, tramo = leerTramo(de, t.hoy), filtro = leerFiltroPT(de), planta = (empresa as { ciudad: string | null } | null)?.ciudad?.split(',')[0]?.trim() || 'Planta';
  const cab = [`Terminados, planta ${planta}. ${f?.nombre ?? 'Todos los productos'}`, `Libros al ${fechaHoraBo(t.corte)}, hora de Bolivia. Cantidades en ${enT ? 'toneladas' : 'kilos'}. Emitido por ${autor}`, `Filtros: ${filtrosPT(filtro).join('; ') || 'ninguno'}`, `Período de la proyección: ${textoTramoPT(t, tramo)}`, ...(t.sinLeer.length ? [`Fuentes sin leer: ${t.sinLeer.join(', ')}`] : []), 'Según libros: no reemplaza un conteo ni un dictamen. Uso privado de Gerencia'];
  return respuestaXlsx(libroXlsx(hojasPT(t, f?.id ?? '', cab, enT, tramo, filtro)), `terminados-${t.hoy}.xlsx`);
}

export const GET = descarga(generar);
