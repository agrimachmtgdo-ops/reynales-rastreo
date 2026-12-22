import '../erp/erp.css';

/** F5 · Existencias y reservas: mismo formato de tablas y diálogos que el ERP. */
export default function LayoutExistencias({ children }: { children: React.ReactNode }) {
  return <div className="erp"><div className="erp-contenido">{children}</div></div>;
}
