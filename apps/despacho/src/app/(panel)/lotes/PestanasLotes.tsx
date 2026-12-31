import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';

type Pestana = 'inventario' | 'resumen' | 'movimientos' | 'ajustes';

/** Pestañas de Lotes: inventario, resumen por producto, kardex general (L2), ajustes por aprobar (L1/L3) y plantillas de análisis. */
export default async function PestanasLotes({ activa }: { activa: Pestana }) {
  const supabase = await crearClienteServidor();
  const { count } = await supabase.from('ajustes_lote_solicitudes').select('id', { count: 'exact', head: true }).eq('estado', 'pendiente');
  const pestana = (id: Pestana, href: string, texto: string) => (
    <Link href={href} className={activa === id ? 'activa' : undefined} aria-current={activa === id ? 'page' : undefined}>{texto}</Link>
  );
  return (
    <nav className="pestanas pestanas-lotes no-imprimir" aria-label="Secciones de Lotes">
      {pestana('inventario', '/lotes', 'Inventario')}
      {pestana('resumen', '/lotes/resumen', 'Resumen por producto')}
      {pestana('movimientos', '/lotes/movimientos/general', 'Kardex')}
      {pestana('ajustes', '/lotes/ajustes', `Por aprobar${count ? ` (${count})` : ''}`)}
      <Link href="/lotes/plantillas">Plantillas de análisis</Link>
    </nav>
  );
}
