import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { hoyLaPaz } from '@/lib/cotizaciones';
import { leerEstado, type Bitacora, type DiaTipoCambio, type Lectura, type RevisionTipoCambio } from '@/lib/tipoCambio';
import VistaTipoCambio from './VistaTipoCambio';

export const dynamic = 'force-dynamic';

/** Módulo Tipo de cambio: valor oficial del BCB leído solo cada día, carga manual con motivo, revisión y bitácora. */
export default async function PaginaTipoCambio({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const verTodo = sp.ver === 'todo';
  const [{ data: permisos }, { data: est }, { data: diasData, error }, { data: revData }, { data: bitData }, { data: lecData }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.rpc('estado_tipo_cambio'),
    supabase.from('tipos_cambio').select('fecha, bs_por_usd, fuente, fecha_corte, valor_bcb, motivo, actualizado_por').order('fecha'),
    supabase.from('tipos_cambio_revision').select('fecha, bs_por_usd, anterior, variacion_pct').order('fecha'),
    supabase.from('tipos_cambio_bitacora').select('id, fecha, accion, valor_anterior, valor_nuevo, fuente, motivo, usuario_id, registrado_en')
      .order('registrado_en', { ascending: false }).order('id', { ascending: false }).limit(verTodo ? 300 : 60),
    supabase.from('tipos_cambio_lecturas').select('id, leido_en, ok, valor, fecha_vigencia, dias_nuevos, dias_revision, mensaje')
      .order('leido_en', { ascending: false }).limit(verTodo ? 60 : 20),
  ]);
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Tipo de cambio</h1><div className="mensaje-error">No se pudo leer el tipo de cambio: {detalleError(error)}</div></section></>;
  }
  const esAdmin = permisos.esAdmin;
  const estado = leerEstado(est);
  const hoy = estado?.hoy || hoyLaPaz();
  const dias = ((diasData ?? []) as DiaTipoCambio[]).map((d) => ({ ...d, bs_por_usd: Number(d.bs_por_usd), valor_bcb: d.valor_bcb == null ? null : Number(d.valor_bcb) }));
  const revision = ((revData ?? []) as RevisionTipoCambio[]).map((r) => ({ ...r, bs_por_usd: Number(r.bs_por_usd), anterior: r.anterior == null ? null : Number(r.anterior) }));
  const bitacora = (bitData ?? []) as Bitacora[];
  const lecturas = (lecData ?? []) as Lectura[];

  // Nombres de quien cargó o cambió.
  const ids = [...new Set([...bitacora.map((b) => b.usuario_id), ...dias.map((d) => d.actualizado_por)].filter(Boolean))] as string[];
  const { data: usData } = ids.length ? await supabase.from('usuarios').select('id, nombre').in('id', ids) : { data: [] };
  const nombres = new Map(((usData ?? []) as { id: string; nombre: string | null }[]).map((u) => [u.id, u.nombre || 'Usuario']));

  return <><AvisoLectura /><VistaTipoCambio estado={estado} hoy={hoy} dias={dias} revision={revision} bitacora={bitacora} lecturas={lecturas} nombres={nombres} esAdmin={esAdmin} sp={sp} ahora={new Date()} /></>;
}
