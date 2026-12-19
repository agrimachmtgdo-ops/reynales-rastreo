import FranjaPantallaAnterior from '@/componentes/FranjaPantallaAnterior';

/**
 * Fase 0 (aprobada 18-12-2026): Cobranzas (anterior) queda solo de consulta. Sus funciones de escritura están cerradas
 * en la base (migración 20280402000100); los cobros se registran en ERP › Cobros. Se retira del todo cuando las 4
 * deudas estén cargadas como saldo inicial por cobrar en el ERP.
 */
export default function LayoutCobranzasConsulta({ children }: { children: React.ReactNode }) {
  return (
    <>
      <FranjaPantallaAnterior destino="/erp/cobros" nombre="ERP › Cobros"
        texto="Solo consulta: los cobros y el saldo inicial por cobrar se registran en ERP › Cobros." />
      {children}
    </>
  );
}
