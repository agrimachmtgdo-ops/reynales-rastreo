import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { hoyLaPaz } from '@/lib/erp';
import { Encabezado } from '../../../(panel)/erp/Pestanas';
import { quienSoy } from '../../datos';
import CompararSin from './CompararSin';

export const dynamic = 'force-dynamic';

/** El reporte de ventas del SIN contra las facturas registradas. Compara y no guarda: todavía no es evidencia fiscal. */
export default async function PaginaSin() {
  const yo = await quienSoy();
  if (!yo.ve_todo) redirect('/expedientes');
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Comparar con el SIN" ayuda="El reporte de ventas del SIN contra las facturas registradas, por NIT y CUF." />
      <p><Link href="/expedientes/ventas">Volver a ventas facturadas</Link></p>
      <p className="erp-aviso espera">Solo compara: no guarda el reporte, no confirma ni anula facturas. Gerencia aún no lo autorizó como evidencia fiscal.</p>
      <CompararSin mes={hoyLaPaz().slice(0, 7)} />
    </>
  );
}
