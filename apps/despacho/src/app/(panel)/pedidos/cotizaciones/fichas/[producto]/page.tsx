import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import BotonImprimir from '@/componentes/BotonImprimir';
import HojaFicha from '@/componentes/HojaFicha';
import { crearClienteServidor } from '@/lib/supabase/server';
import { COLUMNAS_FICHA, type FichaEspecificacion } from '@/lib/fichas';

export const dynamic = 'force-dynamic';

/** V1b · ficha técnica imprimible de un producto (vigente, o ?version=N). */
export default async function PaginaFichaImpresa({ params, searchParams }: {
  params: Promise<{ producto: string }>;
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const { producto } = await params;
  const { version } = await searchParams;
  if (!/^[0-9a-f-]{36}$/i.test(producto)) notFound();
  const supabase = await crearClienteServidor();
  let consulta = supabase.from('fichas_especificacion').select(COLUMNAS_FICHA).eq('producto_id', producto);
  consulta = typeof version === 'string' && /^\d+$/.test(version) ? consulta.eq('version', Number(version)) : consulta.eq('vigente', true);
  const [{ data: ficha }, { data: prod }, { data: exportador }] = await Promise.all([
    consulta.maybeSingle(),
    supabase.from('productos').select('nombre, partida_arancelaria').eq('id', producto).maybeSingle(),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
  ]);
  if (!ficha || !prod) notFound();
  const f = ficha as FichaEspecificacion;
  return (
    <>
    <AvisoLectura />
    <section className="pagina-documento">
      <div className="no-imprimir barra-empaque">
        <Link className="volver-empaque" href={`/pedidos/cotizaciones/fichas?producto=${producto}`}>‹ Volver a Fichas técnicas</Link>
        <div className="acciones-empaque"><BotonImprimir principal texto="Descargar PDF" /></div>
      </div>
      {!f.vigente && <p className="clave-aviso no-imprimir">Esta es la versión {f.version}, que ya fue reemplazada.</p>}
      <HojaFicha ficha={f} producto={prod as { nombre: string; partida_arancelaria: string | null }} exportador={(exportador ?? null) as Record<string, string> | null} />
    </section>
    </>
  );
}
