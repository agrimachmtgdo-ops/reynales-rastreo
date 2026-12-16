import NavErp from './NavErp';
import './erp.css';

/** Marco del ERP (rediseño dic-2026): menú propio agrupado en Bandeja, Por pagar, Por cobrar y Catálogos. */
export default function LayoutErp({ children }: { children: React.ReactNode }) {
  return (
    <div className="erp">
      <NavErp />
      <div className="erp-contenido">{children}</div>
    </div>
  );
}
