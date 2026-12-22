import { erpGruposPara, MENU_ANTERIOR } from '@/lib/menu';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import NavErp from './NavErp';
import './erp.css';

/**
 * Marco del ERP (rediseño dic-2026): pestañas agrupadas en Bandeja, Por pagar, Por cobrar, Caja y bancos, Posición y
 * cierre y Terceros, filtradas por el cargo del usuario (plan de menú v2). Ocultar una pestaña no es seguridad: la base
 * decide qué hace cada cargo.
 */
export default async function LayoutErp({ children }: { children: React.ReactNode }) {
  // F1: las secciones salen del menú por módulos (MarcoPanel). Las pestañas anteriores quedan para la reversión.
  const anteriores = MENU_ANTERIOR ? erpGruposPara((await consultarPermisosYModulos()).data) : null;
  return (
    <div className="erp">
      {anteriores ? <NavErp grupos={anteriores} /> : null}
      <div className="erp-contenido">{children}</div>
    </div>
  );
}
