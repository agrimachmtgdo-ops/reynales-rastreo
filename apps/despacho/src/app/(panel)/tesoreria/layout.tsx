import { redirect } from 'next/navigation';

/**
 * Fase 0 (aprobada 18-12-2026): Tesorería (pantalla anterior) se retiró. El dinero se registra solo en el ERP; las funciones de la base que
 * usaba esta pantalla quedaron cerradas (migración 20280402000100). Cualquier enlace viejo lleva a /erp.
 */
export default function LayoutRetirado(): never {
  redirect('/erp');
}
