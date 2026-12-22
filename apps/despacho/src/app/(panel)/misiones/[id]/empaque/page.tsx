import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarHojasEmpaque } from '@/lib/empaqueServidor';
import ListaEmpaque from '@/componentes/ListaEmpaque';
import BotonImprimir from '@/componentes/BotonImprimir';

export const dynamic = 'force-dynamic';

/** Listas de empaque de todos los camiones de una misión, una por hoja al imprimir. */
export default async function PaginaEmpaqueMision({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const hojas = await cargarHojasEmpaque(supabase, id);
  if (!hojas.length) notFound();
  const abiertas = hojas.filter((h) => !h.salida).length;
  return (
    <>
    <AvisoLectura />
    <section className="pagina-empaque">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/misiones/${id}`}>‹ Volver a la misión {hojas[0]?.mision ?? ''}</Link>
        <div className="acciones-empaque"><BotonImprimir principal texto="Imprimir / PDF" /></div>
      </div>
      {abiertas > 0 && (
        <p className="nota-estimado no-imprimir">{abiertas === 1 ? 'Un camión aún no cerró' : `${abiertas} camiones aún no cerraron`} la carga: su hoja puede cambiar.</p>
      )}
      <div className="lista-empaques">{hojas.map((h) => <ListaEmpaque key={h.asignacion_id} h={h} firmas />)}</div>
    </section>
    </>
  );
}
