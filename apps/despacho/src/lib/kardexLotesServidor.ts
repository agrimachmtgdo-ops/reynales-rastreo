import { detalleError } from '@/lib/errores';
import 'server-only';
import type { crearClienteServidor } from '@/lib/supabase/server';
import { hastaKardex, type FiltrosKardex, type MovimientoKardex, type OperacionKardex, type UbicacionKardex } from './kardexLotes';
import { TIPOS_MOVIMIENTO } from './lotesProducidos';

type Cliente = Awaited<ReturnType<typeof crearClienteServidor>>;
const PAGINA = 1000;

const SELECT_MOV = `id, lote_id, tipo, motivo_tipo, unidades, kg, motivo, creado_en, registrado_por, corrige_id,
  usuario:usuarios!movimientos_lote_registrado_por_fkey(nombre),
  lote:lotes_producidos!movimientos_lote_lote_id_fkey!inner(codigo, presentacion, clase, producto_id, nave, silo:silos(codigo), producto:productos(nombre)),
  nota:vl_notas!movimientos_lote_nota_venta_id_fkey(codigo),
  asignacion:asignaciones!movimientos_lote_asignacion_id_fkey(mision:misiones!asignaciones_mision_id_fkey(codigo, etapa)),
  evento:eventos_turno!movimientos_lote_evento_turno_id_fkey(turno:turnos_planta!eventos_turno_turno_id_fkey(fecha,
    plantilla:turnos_plantilla!turnos_planta_turno_id_fkey(nombre), linea:lineas_planta!turnos_planta_linea_id_fkey(nombre)))`;

export interface OpcionesKardex {
  productos: { id: string; nombre: string; base: string | null; clase: string }[];
  usuarios: { id: string; nombre: string }[];
  tipos: { id: string; nombre: string }[];
  /** Silos y sectores para elegir el lugar. */
  lugares: { id: string; nombre: string; grupo: 'Sectores' | 'Silos' }[];
}

const SELECT_UBI = `movimiento_id, sector_id, kg, unidades, sector:alm_sectores(nave, sector),
  operacion:alm_operaciones(documento, tipo, metodo, estado, modalidad, posicion, ocurrido_en, anulada_en, motivo_anulacion,
    entrego:usuarios!alm_operaciones_entregado_por_fkey(nombre), recibio:usuarios!alm_operaciones_recibido_por_fkey(nombre), anulo:usuarios!alm_operaciones_anulada_por_fkey(nombre))`;
type FilaUbi = Omit<UbicacionKardex, 'lugar' | 'operacion'> & { sector: { nave: string; sector: string } | null;
  operacion: (Omit<OperacionKardex, 'entrego' | 'recibio' | 'anulo'> & Record<'entrego' | 'recibio' | 'anulo', { nombre: string | null } | null>) | null };
/** La base todavía no tiene las tablas de Almacenes: el Kardex sigue como antes. */
const sinTabla = (e: { code?: string | null } | null) => e?.code === 'PGRST205' || e?.code === '42P01' || e?.code === 'PGRST200';

async function cargarUbicaciones(supabase: Cliente, movs: MovimientoKardex[]): Promise<{ message: string } | null> {
  const porMov = new Map(movs.map((m) => [m.id, m]));
  for (let desde = 0; desde < 20000; desde += PAGINA) {
    const { data, error } = await supabase.from('alm_ubicaciones').select(SELECT_UBI).order('id').range(desde, desde + PAGINA - 1);
    if (error) return sinTabla(error) ? null : error;
    const filas = (data ?? []) as unknown as FilaUbi[];
    for (const { sector, operacion: o, ...u } of filas) {
      const m = porMov.get(u.movimiento_id);
      if (m) (m.lugares ??= []).push({ ...u, lugar: sector ? `${sector.nave} · ${sector.sector}` : null,
        operacion: o ? { ...o, entrego: o.entrego?.nombre ?? null, recibio: o.recibio?.nombre ?? null, anulo: o.anulo?.nombre ?? null } : null });
    }
    if (filas.length < PAGINA) break;
  }
  return null;
}

/**
 * Movimientos de los lotes del alcance (clase, producto con sus variantes, lote) hasta el fin del período.
 * Trae también los anteriores al período: hacen falta para el saldo del lote después de cada movimiento.
 */
export async function cargarKardex(supabase: Cliente, f: FiltrosKardex): Promise<{ movs: MovimientoKardex[]; opciones: OpcionesKardex; error: string | null }> {
  const { data: prods } = await supabase.from('productos').select('id, nombre, producto_base_id, tipo_material').order('nombre');
  const productos = ((prods ?? []) as { id: string; nombre: string; producto_base_id: string | null; tipo_material: string | null }[])
    .map((p) => ({ id: p.id, nombre: p.nombre, base: p.producto_base_id, clase: p.tipo_material ?? 'terminado' }));
  const ids = f.producto ? [f.producto, ...productos.filter((p) => p.base === f.producto).map((p) => p.id)] : null;
  const pagina = (desde: number) => {
    let c = supabase.from('movimientos_lote').select(SELECT_MOV)
      .lt('creado_en', hastaKardex(f)).order('creado_en', { ascending: true }).order('id').range(desde, desde + PAGINA - 1);
    if (f.clase === 'terminado') c = c.eq('lote.clase', 'terminado');
    else if (f.clase === 'materia') c = c.neq('lote.clase', 'terminado');
    if (ids) c = c.in('lote.producto_id', ids);
    if (f.lote) c = c.ilike('lote.codigo', `${f.lote}%`);
    return c;
  };
  // La API entrega hasta 1.000 filas por consulta: se lee por páginas (tope 20.000 movimientos).
  const movs: MovimientoKardex[] = [];
  let error: { message: string } | null = null;
  for (let desde = 0; desde < 20000; desde += PAGINA) {
    const r = await pagina(desde);
    if (r.error) { error = r.error; break; }
    const filas = ((r.data ?? []) as unknown as (MovimientoKardex & { lote: { nave: string | null; silo: { codigo: string } | null } | null })[])
      .map((m) => ({ ...m, nave: m.lote?.nave ?? null, silo: m.lote?.silo?.codigo ?? null }));
    movs.push(...filas);
    if (filas.length < PAGINA) break;
  }
  if (!error && movs.length) error = await cargarUbicaciones(supabase, movs);
  const { data: sectores } = await supabase.from('alm_sectores').select('id, nave, sector').order('nave').order('sector');
  const silos = [...new Set(movs.map((m) => m.silo).filter((x): x is string => !!x))].sort();
  const usuarios = new Map<string, string>();
  for (const m of movs) if (m.registrado_por) usuarios.set(m.registrado_por, m.usuario?.nombre || 'Sin nombre');
  const tipos = [...new Set(movs.map((m) => m.tipo))].map((id) => ({ id, nombre: TIPOS_MOVIMIENTO[id] ?? id }))
    .sort((a, b) => a.nombre.localeCompare(b.nombre, 'es'));
  return {
    movs,
    opciones: {
      productos: productos.filter((p) => f.clase === 'todos' || (f.clase === 'terminado' ? p.clase === 'terminado' : p.clase !== 'terminado')),
      usuarios: [...usuarios].map(([id, nombre]) => ({ id, nombre })).sort((a, b) => a.nombre.localeCompare(b.nombre, 'es')),
      tipos,
      lugares: [...((sectores ?? []) as { id: string; nave: string; sector: string }[]).map((x) => ({ id: `sector:${x.id}`, nombre: `${x.nave} · ${x.sector}`, grupo: 'Sectores' as const })),
        ...silos.map((x) => ({ id: `silo:${x}`, nombre: `Silo ${x}`, grupo: 'Silos' as const }))],
    },
    error: error ? detalleError(error) : null,
  };
}

/** «Del 29/11/2026 al 05/12/2026 · Producto terminado · Soya en grano · lote SG-0112 · solo ajustes». */
export function textoFiltrosKardex(f: FiltrosKardex, o: OpcionesKardex): string {
  const fecha = (d: string) => `${d.slice(8)}/${d.slice(5, 7)}/${d.slice(0, 4)}`;
  const partes = [`Del ${fecha(f.desde)}${f.desdeHora ? ` ${f.desdeHora}` : ''} al ${fecha(f.hasta)}${f.hastaHora ? ` ${f.hastaHora}` : ''}`,
    f.clase === 'terminado' ? 'Producto terminado' : f.clase === 'materia' ? 'Materia prima, aditivos y subproductos' : 'Todos los lotes'];
  if (f.producto) partes.push(o.productos.find((p) => p.id === f.producto)?.nombre ?? 'Producto');
  if (f.lote) partes.push(`lote ${f.lote}`);
  if (f.ubicacion) partes.push(f.ubicacion === 'sin' ? 'ubicación por confirmar' : o.lugares.find((x) => x.id === f.ubicacion)?.nombre ?? f.ubicacion.replace(/^silo:/, 'Silo '));
  if (f.referencia) partes.push(`referencia «${f.referencia}»`);
  if (f.tipo) partes.push(TIPOS_MOVIMIENTO[f.tipo] ?? f.tipo);
  if (f.soloAjustes) partes.push('solo ajustes');
  if (f.usuario) partes.push(`registró ${o.usuarios.find((u) => u.id === f.usuario)?.nombre ?? '—'}`);
  return partes.join(' · ');
}
