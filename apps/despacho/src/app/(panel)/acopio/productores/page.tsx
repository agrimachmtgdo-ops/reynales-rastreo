import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import Link from 'next/link';
import ImportarProductores from '@/componentes/ImportarProductores';
import { importarProductores, revisarProductores } from '../acciones';
import { CabeceraAcopio, contextoAcopio, leerConfiguracion, SinAcopio } from '../comun';

export const dynamic = 'force-dynamic';

type Productor = { id: string; codigo: string; nombre: string; documento: string | null; zona: string | null; municipio: string | null; telefono: string | null; activo: boolean };

/**
 * Fase 1 · A · Productores de maní: los proveedores del tipo elegido en la configuración (con CI o NIT, comunidad,
 * municipio y teléfono) y la carga inicial desde una planilla. Se editan uno por uno en Catálogos → Planta → Proveedores.
 */
export default async function PaginaProductores({ searchParams }: { searchParams: Promise<{ q?: string }> }) {
  const sp = await searchParams;
  const { supabase, permisos, activo, ve } = await contextoAcopio();
  if (!activo || !ve) return <><AvisoLectura /><SinAcopio activo={activo} ve={ve} /></>;
  const config = await leerConfiguracion(supabase);
  const cabecera = (
    <CabeceraAcopio titulo="Productores de maní" seccion="productores" permisos={permisos}
      bajada={`Proveedores del tipo «${config?.tipo?.nombre ?? 'sin configurar'}». Se editan uno por uno en Catálogos → Planta → Proveedores.`} />
  );
  if (!config?.tipo_proveedor_id) {
    return (
      <>
      <AvisoLectura />
      <section className="rp-pagina">{cabecera}
        <div className="mensaje-error">Falta elegir el tipo de proveedor de los productores.
          {permisos.esAdmin ? <> Hágalo en <Link href="/acopio/configuracion">Configuración</Link>.</> : ' Pídaselo al administrador.'}</div>
      </section>
      </>
    );
  }
  const { data, error } = await completas((d, h) => supabase.from('proveedores')
    .select('id, codigo, nombre, documento, zona, municipio, telefono, activo, proveedores_tipos!inner(tipo_id)')
    .eq('proveedores_tipos.tipo_id', config.tipo_proveedor_id).order('nombre').order('id').range(d, h));
  const q = (sp.q ?? '').trim().toLowerCase();
  const todos = (data ?? []) as unknown as Productor[];
  const lista = q ? todos.filter((p) => `${p.codigo} ${p.nombre} ${p.documento ?? ''} ${p.zona ?? ''} ${p.municipio ?? ''}`.toLowerCase().includes(q)) : todos;

  return (
    <>
    <AvisoLectura />
    <section className="rp-pagina">
      {cabecera}
      {permisos.editaPlanta && <ImportarProductores revisar={revisarProductores} importar={importarProductores} />}
      {error && <div className="mensaje-error" role="alert">No se pudieron leer los productores. Vuelva a intentarlo.</div>}
      <form className="rp-filtros" action="/acopio/productores">
        <div className="rp-filtros-derecha">
          <label className="rp-buscar"><span className="solo-lector">Buscar</span>
            <input name="q" defaultValue={sp.q ?? ''} placeholder="Nombre, código, CI o comunidad" /></label>
          <button className="boton secundario boton-chico">Buscar</button>
        </div>
      </form>
      <p className="rp-ayuda">{todos.length.toLocaleString('es-BO')} {todos.length === 1 ? 'productor' : 'productores'}{q ? ` · ${lista.length} coinciden` : ''}.</p>
      <div className="tabla-desplazable">
        <table className="tabla-importar">
          <thead><tr><th>Código</th><th>Nombre</th><th>CI o NIT</th><th>Comunidad</th><th>Municipio</th><th>Teléfono</th><th>Estado</th></tr></thead>
          <tbody>
            {lista.length === 0 && <tr><td colSpan={7} className="vacio-catalogo">{q ? 'Ningún productor coincide.' : 'Todavía no hay productores. Cárguelos con la planilla.'}</td></tr>}
            {lista.slice(0, 1000).map((p) => (
              <tr key={p.id}>
                <td>{p.codigo}</td><td><Link href={`/acopio/microlotes?productor=${p.id}&estado=todos`} title="Ver sus microlotes">{p.nombre}</Link></td><td>{p.documento ?? '—'}</td><td>{p.zona ?? '—'}</td><td>{p.municipio ?? '—'}</td><td>{p.telefono ?? '—'}</td>
                <td>{p.activo ? 'Activo' : <span className="rp-pildora oro">Inactivo</span>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {lista.length > 1000 && <p className="rp-ayuda">Se muestran los primeros 1.000: use el buscador para encontrar a los demás.</p>}
    </section>
    </>
  );
}
