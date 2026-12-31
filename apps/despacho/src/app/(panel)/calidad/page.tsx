import { redirect } from 'next/navigation';

/** /calidad abre la primera vista del módulo. */
export default function PaginaCalidad() {
  redirect('/calidad/recepcion');
}
