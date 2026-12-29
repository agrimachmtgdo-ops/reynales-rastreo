import '../../erp/erp.css';

/** Salidas por regularizar: mismo formato de tarjetas y campos que el ERP. */
export default function LayoutSalidas({ children }: { children: React.ReactNode }) {
  return <div className="erp"><div className="erp-contenido">{children}</div></div>;
}
