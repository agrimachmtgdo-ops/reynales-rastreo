import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import CamposProspecto from '../CamposProspecto';
import { crearProspecto } from '../acciones';
import { opcionesProspecto } from '../opciones';

export const dynamic = 'force-dynamic';

/** Nuevo prospecto (W3a): empresa, contacto principal y lo que se sabe del interés. */
export default async function PaginaNuevoProspecto() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Nuevo prospecto</h1><p>Solo administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const { productos, lugares } = await opcionesProspecto(supabase);
  return (
    <>
    <AvisoLectura />
    <div className="pros-pagina">
      <div>
        <p className="wa-migas"><Link href="/comercial/prospectos">Prospectos</Link> › Nuevo</p>
        <h1>Nuevo prospecto</h1>
        <p className="wa-subtitulo">Anote lo que ya sabe; lo demás se completa después en su ficha. Si la empresa ya existe como cliente o prospecto, la ficha lo avisará.</p>
      </div>
      <section className="tarjeta pros-tarjeta pros-nuevo">
        <FormularioAccion accion={crearProspecto} boton="Guardar prospecto">
          <CamposProspecto productos={productos} lugares={lugares} conContacto />
        </FormularioAccion>
      </section>
    </div>
    </>
  );
}
