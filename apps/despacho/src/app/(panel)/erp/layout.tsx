import { erpGruposPara } from '@/lib/menu';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import NavErp from './NavErp';
import './erp.css';

/**
 * Marco del ERP (rediseño dic-2026): pestañas agrupadas en Bandeja, Por pagar, Por cobrar, Caja y bancos, Posición y
 * cierre y Terceros, filtradas por el cargo del usuario (plan de menú v2). Ocultar una pestaña no es seguridad: la base
 * decide qué hace cada cargo.
 */
export default async function LayoutErp({ children }: { children: React.ReactNode }) {
  const { data: permisos } = await consultarPermisosYModulos();
  return (
    <div className="erp">
      <NavErp grupos={erpGruposPara(permisos)} />
      <div className="erp-contenido">{children}</div>
    </div>
  );
}
