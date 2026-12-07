import { crearClienteServidor } from '@/lib/supabase/server';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import PanelRutas, { type RutaMapa, type UbicacionRuta } from '@/componentes/PanelRutas';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

export default async function PaginaRutas() {
  const supabase = await crearClienteServidor();
  const [{ data: rutasBase, error }, { data: ubicacionesData }, { data: permisos }, { data: diasData }] = await Promise.all([
    supabase.rpc('rutas_para_mapa', { p_tolerancia_m: 60 }),
    supabase.from('ubicaciones').select('id, nombre, ciudad, pais, tipo, lat, lon, activo').order('activo', { ascending: false }).order('nombre'),
    consultarPermisos(supabase),
    // Días reales de viaje (Nuevo pedido · paso 3); si falta la migración queda vacío.
    supabase.from('rutas').select('id, dias_transito'),
  ]);
  const diasDe = new Map(((diasData ?? []) as { id: string; dias_transito: number | null }[]).map((x) => [x.id, x.dias_transito]));
  const conDias = diasData != null;
  const rutasData = ((rutasBase ?? []) as RutaMapa[]).map((r) => ({ ...r, dias_transito: conDias ? diasDe.get(r.id) ?? null : undefined }));
  const puedeEditar = permisos.editaOperacion;
  const activas = rutasData.filter((r) => r.activo);
  const trayectos = new Set(activas.map((r) => `${r.origen_id}>${r.destino_id}`));
  const conAprobada = new Set(activas.filter((r) => r.estado === 'aprobada').map((r) => `${r.origen_id}>${r.destino_id}`));
  const sinAprobar = trayectos.size - conAprobada.size;
  const resumen = trayectos.size
    ? `${trayectos.size} ${trayectos.size === 1 ? 'trayecto' : 'trayectos'} · ${conAprobada.size} con ruta aprobada${sinAprobar ? ` · ${sinAprobar} por aprobar` : ''}`
    : '';
  // Si la migración de rutas aún no se aplicó, la función no existe (PGRST202).
  const sinMigracion = error?.code === 'PGRST202' || error?.code === '42883';

  return (
    <>
      <CabeceraCatalogo activa="rutas" titulo="Rutas" descripcion="El camino aprobado de cada trayecto. Se dibuja en el mapa de las misiones y sirve para medir el avance y avisar desvíos." />
      <section className="tarjeta">
        <div className="cabecera-catalogo">
          <div>
            <h2>Rutas de referencia</h2>
            {resumen && <p className="resumen-rutas">{resumen}</p>}
          </div>
        </div>
        {sinMigracion ? (
          <div className="mensaje-error">Falta aplicar en Supabase la migración de rutas de referencia (20261229000100_rutas_referencia.sql).</div>
        ) : error ? (
          <div className="mensaje-error">No se pudieron cargar las rutas: {error.message}</div>
        ) : (
          <PanelRutas
            rutas={(rutasData ?? []) as RutaMapa[]}
            ubicaciones={(ubicacionesData ?? []) as UbicacionRuta[]}
            puedeEditar={puedeEditar}
          />
        )}
      </section>
    </>
  );
}
