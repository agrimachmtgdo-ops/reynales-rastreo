import FranjaPantallaAnterior from '@/componentes/FranjaPantallaAnterior';

/** Pantalla anterior a ERP Finanzas: sigue abierta, con una franja que lleva al ERP (plan de menú v2). */
export default function LayoutAnterior({ children }: { children: React.ReactNode }) {
  return (
    <>
      <FranjaPantallaAnterior />
      {children}
    </>
  );
}
