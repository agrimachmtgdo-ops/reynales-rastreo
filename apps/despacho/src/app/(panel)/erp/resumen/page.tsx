import { redirect } from 'next/navigation';

/** Dirección corta del Resumen financiero. La pantalla conserva su ruta de siempre, /erp/posicion. */
export default function ResumenFinanciero() {
  redirect('/erp/posicion');
}
