import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import { empresaCompleta } from '@/lib/empresa';
import { crearClienteServidor } from '@/lib/supabase/server';
import { leerContadoRechazados } from '@/lib/contadoImpagoServidor';
import { NotaImpresa, type NotaParaImprimir } from './NotaImpresa';
import '../../ventaLocal.css';

export const dynamic = 'force-dynamic';

/** Nota de venta impresa (diseño Subframe «04 Nota de venta impresa», revisada 20-dic-2026): hoja carta, original y copia. */
export default async function PaginaNotaImpresa({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!/^[0-9a-f-]{36}$/i.test(id)) notFound();
  const supabase = await crearClienteServidor();
  const [{ data }, empresa, contado] = await Promise.all([supabase.rpc('vl_nota_detalle', { p_id: id }), empresaCompleta(supabase), leerContadoRechazados(supabase)]);
  const n = data as NotaParaImprimir | null;
  if (!n) notFound();
  const anulada = ['anulada', 'rechazada'].includes(n.estado);
  return (
    <>
    <AvisoLectura />
    <section className="pagina-documento carta vl-impresa">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/erp/ventas-locales?id=${n.id}`}>‹ Volver a la nota</Link>
        <div className="acciones-empaque"><BotonImprimir principal texto="Imprimir o guardar PDF" /></div>
      </div>
      {anulada && <p className="clave-aviso no-imprimir">Esta nota está {n.estado === 'anulada' ? 'anulada' : 'rechazada'}: no la entregue.</p>}
      <NotaImpresa n={n} empresa={empresa} impreso={new Date()} impaga={contado.some((c) => c.id === n.id)} />
    </section>
    </>
  );
}
