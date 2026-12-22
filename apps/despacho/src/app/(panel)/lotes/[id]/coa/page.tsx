import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaHoraBo } from '@/lib/fechas';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import HojaCoa from '@/componentes/HojaCoa';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarCoa } from '@/lib/coaServidor';

export const dynamic = 'force-dynamic';

/** Fase 3 de la ficha técnica · certificado de análisis (COA) imprimible del lote. */
export default async function PaginaCoa({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const datos = await cargarCoa(supabase, id);
  if (!datos) notFound();
  return (
    <>
    <AvisoLectura />
    <section className="pagina-documento">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/lotes/${id}`}>‹ Volver al lote {datos.lote.codigo}</Link>
        <div className="acciones-empaque"><BotonImprimir principal texto="Descargar PDF" /></div>
      </div>
      {datos.cambiosPosteriores && (
        <p className="mensaje-aviso no-imprimir">
          Este certificado es el que se emitió{datos.congeladoEn ? ` el ${fechaHoraBo(datos.congeladoEn)}` : ''}.
          Los análisis del lote cambiaron después: si el cambio corresponde, vuelva a liberar el lote para emitir uno nuevo.
        </p>
      )}
      <HojaCoa datos={datos} />
    </section>
    </>
  );
}
