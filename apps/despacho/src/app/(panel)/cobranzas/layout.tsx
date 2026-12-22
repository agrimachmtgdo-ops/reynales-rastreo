import FranjaPantallaAnterior from '@/componentes/FranjaPantallaAnterior';

/**
 * Fase 0 (aprobada 18-12-2026): Cobranzas (anterior) queda solo de consulta. Sus funciones de escritura están cerradas
 * en la base (migración 20280402000100); los cobros se registran en Finanzas › Tesorería. Se retira del todo cuando las 4
 * deudas estén cargadas como saldo inicial por cobrar en el ERP.
 */
export default function LayoutCobranzasConsulta({ children }: { children: React.ReactNode }) {
  return (
    <>
      <FranjaPantallaAnterior destino="/erp/cobros" nombre="Finanzas › Cuentas por cobrar"
        texto="Solo consulta: los cobros se registran en Finanzas › Tesorería y el saldo inicial, en Cuentas por cobrar." />
      {children}
    </>
  );
}
