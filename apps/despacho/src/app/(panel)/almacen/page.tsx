import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarInspecciones } from '@/lib/inspeccionServidor';
import { estadoCarga, type EstadoCarga } from '@/lib/inspeccion';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarInspeccionObligatoria } from './acciones';
import { consultarPermisos } from '@/lib/permisosServidor';

import TarjetaCamionAlmacen, { type CamionFabrica } from '@/componentes/TarjetaCamionAlmacen';

export const dynamic = 'force-dynamic';

const ORDEN: EstadoCarga[] = ['rechazado', 'sin_inspeccion', 'liberado', 'cargando', 'cerrada'];

/** Grupos para los contadores y el filtro. */
const GRUPOS = {
  pendientes: { titulo: 'Por inspeccionar', estados: ['sin_inspeccion', 'rechazado'] as EstadoCarga[] },
  cargando: { titulo: 'Cargando', estados: ['cargando', 'liberado'] as EstadoCarga[] },
  listos: { titulo: 'Listos para salir', estados: ['cerrada'] as EstadoCarga[] },
};
type Grupo = keyof typeof GRUPOS;

/** Almacén (celular): camiones en fábrica por inspeccionar, cargando y listos para salir. */
export default async function PaginaAlmacen({ searchParams }: { searchParams: Promise<{ ver?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('asignaciones')
      .select('id, mision_id, kg_lotes, toneladas_cargadas, ticket_balanza, peso_bruto_kg, mision:misiones(codigo, cliente:clientes(razon_social), destino:ubicaciones!misiones_destino_id_fkey(nombre)), vehiculo:vehiculos(placa), conductor:conductores(nombre), transportista:transportistas(razon_social)')
      .eq('etapa', 'programado').eq('tramo', 1).order('creado_en').limit(200),
  ]);
  const camiones = (data ?? []) as unknown as CamionFabrica[];
  const { inspecciones, cierres, obligatoria } = await cargarInspecciones(supabase, camiones.map((c) => c.id));
  const estadoDe = (id: string) => {
    const c = cierres.find((x) => x.id === id);
    return c ? estadoCarga(c, inspecciones.filter((i) => i.asignacion_id === id)) : 'sin_inspeccion';
  };
  const ver: Grupo | null = sp.ver && sp.ver in GRUPOS ? (sp.ver as Grupo) : null;
  const cuenta = (g: Grupo) => camiones.filter((c) => GRUPOS[g].estados.includes(estadoDe(c.id))).length;
  const ordenados = [...camiones]
    .filter((c) => !ver || GRUPOS[ver].estados.includes(estadoDe(c.id)))
    .sort((a, b) => ORDEN.indexOf(estadoDe(a.id)) - ORDEN.indexOf(estadoDe(b.id)));
  const puedeVer = permisos.registraCarga;

  return (
    <section className="tarjeta pagina-almacen">
      <div className="almacen-cabecera">
        <div>
          <h1>Almacén</h1>
          <p>Camiones en fábrica. Cada uno pasa por cuatro pasos: inspección, lotes, balanza y precinto.</p>
        </div>
      </div>

      <div className={`modo-carga ${obligatoria ? 'bloqueo' : 'alerta'}`} role="status">
        <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          {obligatoria
            ? <><rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V7a4 4 0 0 1 8 0v4" /></>
            : <><path d="M12 3l9.5 17h-19z" /><path d="M12 10v4M12 17.5v.01" /></>}
        </svg>
        <div className="modo-texto">
          <strong>{obligatoria ? 'Bloqueo activo' : 'Modo alerta'}</strong>
          <span>{obligatoria
            ? 'Sin inspección aprobada no se carga, y sin carga cerrada el chofer no puede iniciar el viaje.'
            : 'El chofer puede iniciar el viaje sin carga cerrada; queda una alerta en la misión y en Cumplimiento.'}</span>
        </div>
        {permisos.esAdmin && (
          <FormularioAccion
            accion={fijarInspeccionObligatoria}
            boton={obligatoria ? 'Pasar a modo alerta' : 'Activar el bloqueo'}
            claseBoton={obligatoria ? 'boton secundario' : 'boton'}
            clase="modo-accion"
            confirmar={obligatoria
              ? '¿Pasar a modo alerta? Los choferes podrán iniciar el viaje sin carga cerrada; quedará una alerta.'
              : `¿Activar el bloqueo? Desde ahora ningún chofer podrá iniciar el viaje sin carga cerrada.${camiones.length ? ` Hay ${camiones.length} camión(es) en fábrica que quedarán esperando a almacén.` : ''} El administrador puede liberar un camión por excepción, con motivo.`}
          >
            <input type="hidden" name="valor" value={obligatoria ? 'false' : 'true'} />
          </FormularioAccion>
        )}
      </div>

      {!puedeVer && <p className="nota-estimado">Esta sección es de almacén, logística y el administrador. Usted puede ver la lista sin cambiar nada.</p>}

      {camiones.length > 0 && (
        <nav className="filtro-almacen" aria-label="Filtrar camiones">
          <Link href="/almacen" className={!ver ? 'activo' : undefined} aria-current={!ver ? 'page' : undefined}>
            Todos <span className="cuenta">{camiones.length}</span>
          </Link>
          {(Object.keys(GRUPOS) as Grupo[]).map((g) => (
            <Link key={g} href={`/almacen?ver=${g}`} className={`${ver === g ? 'activo' : ''} grupo-${g}`} aria-current={ver === g ? 'page' : undefined}>
              {GRUPOS[g].titulo} <span className="cuenta">{cuenta(g)}</span>
            </Link>
          ))}
        </nav>
      )}

      {camiones.length === 0 ? (
        <p className="vacio-almacen">No hay camiones esperando en fábrica. Aparecen aquí cuando despacho agrega un camión a una misión.</p>
      ) : ordenados.length === 0 ? (
        <p className="vacio-almacen">Ningún camión en «{GRUPOS[ver!].titulo}». <Link href="/almacen">Ver todos</Link></p>
      ) : (
        <ul className="lista-almacen">
          {ordenados.map((c) => {
            const estado = estadoDe(c.id);
            return <TarjetaCamionAlmacen key={c.id} camion={c} estado={estado} cierre={cierres.find((x) => x.id === c.id)}
              aprobada={inspecciones.some((i) => i.asignacion_id === c.id && i.resultado === 'aprobado')} />;
          })}
        </ul>
      )}
    </section>
  );
}
