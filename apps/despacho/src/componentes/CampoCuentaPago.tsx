'use client';
import { cuentasDelMedio, nombreCuentaPago, type CuentaPago, type Moneda } from '@/lib/tesoreria';

/**
 * E2b · «Sale de (cuenta o caja)» en los pagos de Acopio y Estiba (diseño «E2b de dónde sale el dinero»).
 * Solo ofrece cuentas de la moneda del pago: cajas para efectivo y bancos para lo demás. El pago llega al libro de
 * Tesorería «Por revisar» hasta compararlo con el banco o la caja.
 */
export default function CampoCuentaPago({ cuentas, moneda, medio, inicio, name = 'cuenta_id', className, valor, alCambiar }: {
  cuentas: CuentaPago[]; moneda: Moneda; medio: string;
  /** Fecha (texto) desde la que la cuenta es obligatoria, si el libro todavía no empezó; null = ya es obligatoria. */
  inicio: string | null; name?: string; className?: string;
  /** Modo controlado (formularios sin FormData). */
  valor?: string; alCambiar?: (id: string) => void;
}) {
  const lista = cuentasDelMedio(cuentas, moneda, medio);
  const clase = medio === 'efectivo' ? 'caja' : 'banco';
  const moTxt = moneda === 'USD' ? 'dólares' : 'bolivianos';
  return (
    <div className={`campo-cuenta-pago ${className ?? ''}`}>
      <label>
        <span>Sale de (cuenta o caja){inicio ? '' : ' *'}</span>
        {alCambiar ? (
          <select name={name} value={lista.some((c) => c.id === valor) ? valor : ''} onChange={(e) => alCambiar(e.target.value)}>
            <option value="">{lista.length ? 'Elija…' : `No hay ${clase === 'caja' ? 'cajas' : 'bancos'} en ${moTxt}`}</option>
            {lista.map((c) => <option key={c.id} value={c.id}>{nombreCuentaPago(c)}</option>)}
          </select>
        ) : (
        <select name={name} defaultValue="" key={`${moneda}-${clase}`}>
          <option value="">{lista.length ? 'Elija…' : `No hay ${clase === 'caja' ? 'cajas' : 'bancos'} en ${moTxt}`}</option>
          {lista.map((c) => <option key={c.id} value={c.id}>{nombreCuentaPago(c)}</option>)}
        </select>
        )}
      </label>
      <small>
        {clase === 'caja' ? 'Efectivo: solo cajas' : 'Transferencia, QR o cheque: solo bancos'} en {moTxt}.
        {' '}Llega a Tesorería «Por revisar» hasta compararlo con el {clase === 'caja' ? 'arqueo de la caja' : 'banco'}.
        {inicio ? ` Obligatorio para pagos desde el ${inicio}.` : ''}
        {!lista.length && ' Créela en Tesorería → Cuentas y cajas.'}
      </small>
    </div>
  );
}
