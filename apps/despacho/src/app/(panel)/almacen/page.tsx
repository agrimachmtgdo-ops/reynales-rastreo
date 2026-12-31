import { redirect } from 'next/navigation';
import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import PaginaCarga from './v22/PaginaCarga';

export const dynamic = 'force-dynamic';

export default async function PaginaAlmacen({ searchParams }: { searchParams: Promise<{ ver?: string; doc?: string }> }) {
  const aviso = await avisoSinAcceso('/almacen');
  if (aviso) return aviso;
  const { ver, doc } = await searchParams;
  // Enlaces guardados del tablero anterior.
  if (ver && ['pendientes', 'cargando', 'listos', 'salieron'].includes(ver)) redirect(`/almacen/camiones?ver=${ver}`);
  return <PaginaCarga vista={ver === 'historial' || ver === 'porteria' || ver === 'local' ? ver : 'exportacion'} abrir={doc} />;
}
