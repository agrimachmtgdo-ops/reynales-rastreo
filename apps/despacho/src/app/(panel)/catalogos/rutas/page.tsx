import { crearClienteServidor } from '@/lib/supabase/server';
import PestanasCatalogo from '@/componentes/PestanasCatalogo';
import PanelRutas, { type RutaMapa, type UbicacionRuta } from '@/componentes/PanelRutas';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

export default async function PaginaRutas() {
  const supabase = await crearClienteServidor();
  const [{ data: rutasData, error }, { data: ubicacionesData }, { data: permisos }] = await Promise.all([
    supabase.rpc('rutas_para_mapa', { p_tolerancia_m: 60 }),
    supabase.from('ubicaciones').select('id, nombre, ciudad, pais, tipo, lat, lon, activo').order('activo', { ascending: false }).order('nombre'),
    consultarPermisos(supabase),
  ]);
  const puedeEditar = permisos.editaOperacion;
  // Si la migración de rutas aún no se aplicó, la función no existe (PGRST202).
  const sinMigracion = error?.code === 'PGRST202' || error?.code === '42883';

  return (
    <>
      <h1>Catálogos</h1>
      <PestanasCatalogo activa="rutas" />
      <section className="tarjeta">
        <div className="cabecera-catalogo">
          <div>
            <h2>Rutas de referencia</h2>
            <p>
              El camino recomendado para cada trayecto (por ejemplo Fábrica → El Alto), calculado con Google Maps (o con OpenRouteService si no hay clave de Google) y
              revisado por logística. Solo una ruta aprobada vale por trayecto; es la que luego se dibuja en el mapa de las misiones.
            </p>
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
