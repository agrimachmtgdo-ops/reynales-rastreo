import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarHojasEmpaque } from '@/lib/empaqueServidor';
import ListaEmpaque from '@/componentes/ListaEmpaque';
import BotonImprimir from '@/componentes/BotonImprimir';

export const dynamic = 'force-dynamic';

/** Lista de empaque de un camión (Fase C2b): para imprimir o guardar en PDF. */
export default async function PaginaEmpaqueCamion({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const { data } = await supabase.from('asignaciones').select('mision_id, tramo').eq('id', id).maybeSingle();
  if (!data || (data.tramo ?? 1) !== 1) notFound();
  const hoja = (await cargarHojasEmpaque(supabase, data.mision_id)).find((h) => h.asignacion_id === id);
  if (!hoja) notFound();
  return (
    <>
    <AvisoLectura />
    <section className="pagina-empaque">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/almacen/${id}`}>‹ Volver al camión</Link>
        <div className="acciones-empaque">
          <Link className="boton secundario" href={`/misiones/${data.mision_id}/empaque`}>Todos los camiones</Link>
          <BotonImprimir principal texto="Imprimir / PDF" />
        </div>
      </div>
      {!hoja.salida && <p className="alerta no-imprimir">La carga de este camión todavía no está cerrada: la hoja puede cambiar.</p>}
      <ListaEmpaque h={hoja} firmas />
    </section>
    </>
  );
}
