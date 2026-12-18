import { redirect } from 'next/navigation';

/**
 * Fase 0 (aprobada 18-12-2026): El anticipo de estiba desde Almacén se retiró. El dinero se registra solo en el ERP; las funciones de la base que
 * usaba esta pantalla quedaron cerradas (migración 20280401000100). Cualquier enlace viejo lleva a /erp/estiba.
 */
export default function LayoutRetirado(): never {
  redirect('/erp/estiba');
}
