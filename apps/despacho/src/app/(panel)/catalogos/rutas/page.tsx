import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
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
  const vencidos = activas.filter((r) => r.trazado_vencido).length;
  const sinDias = conDias ? activas.filter((r) => r.estado === 'aprobada' && r.dias_transito == null).length : 0;
  const cifras = [
    { titulo: 'Trayectos', valor: String(trayectos.size), detalle: trayectos.size ? `${activas.length} ${activas.length === 1 ? 'ruta activa' : 'rutas activas'}` : 'aún sin rutas', destacada: true },
    { titulo: 'Con ruta aprobada', valor: String(conAprobada.size), detalle: trayectos.size ? `${Math.round((conAprobada.size / trayectos.size) * 100)} % de los trayectos` : 'miden avance y desvíos' },
    { titulo: 'Por aprobar', valor: String(sinAprobar), detalle: sinAprobar ? 'sin alerta de desvío hasta aprobar' : 'todo aprobado', alerta: sinAprobar > 0 },
    conDias
      ? { titulo: 'Sin días de viaje', valor: String(sinDias), detalle: sinDias ? 'anótelos para la fecha estimada' : 'todas con días anotados', alerta: sinDias > 0 }
      : { titulo: 'Trazado vencido', valor: String(vencidos), detalle: vencidos ? 'se muestra en línea recta' : 'todos al día', alerta: vencidos > 0 },
  ];
  // Si la migración de rutas aún no se aplicó, la función no existe (PGRST202).
  const sinMigracion = error?.code === 'PGRST202' || error?.code === '42883';

  return (
    <>
    <AvisoLectura />
    <div className="pagina-catalogos">
      <CabeceraCatalogo activa="rutas" titulo="Rutas" descripcion="El camino aprobado de cada trayecto. Se dibuja en el mapa de las misiones y sirve para medir el avance y avisar desvíos." />
      {sinMigracion ? (
        <div className="mensaje-error">Esta función todavía no está habilitada. Avise al administrador del sistema.</div>
      ) : error ? (
        <div className="mensaje-error">No se pudieron cargar las rutas: {detalleError(error)}</div>
      ) : (
        <>
          <div className="franja-cifras">
            {cifras.map((c) => (
              <div key={c.titulo} className={c.destacada ? 'destacada' : c.alerta ? 'alerta' : undefined}>
                <span>{c.titulo}</span>
                <strong>{c.valor}</strong>
                <small>{c.detalle}</small>
              </div>
            ))}
          </div>
          <section className="tarjeta tarjeta-rutas-catalogo">
            <div className="cabeza-tarjeta-catalogo">
              <div>
                <h2>Rutas de referencia</h2>
                <p className="ayuda">Elija un trayecto para verlo en el mapa. Una ruta en borrador se dibuja, pero no mide avance ni avisa desvíos hasta aprobarla.</p>
              </div>
            </div>
            <PanelRutas
              rutas={(rutasData ?? []) as RutaMapa[]}
              ubicaciones={(ubicacionesData ?? []) as UbicacionRuta[]}
              puedeEditar={puedeEditar}
            />
          </section>
        </>
      )}
    </div>
    </>
  );
}
