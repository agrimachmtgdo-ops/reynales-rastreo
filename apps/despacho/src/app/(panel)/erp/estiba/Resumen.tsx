'use client';
import { useEffect, useRef, useState } from 'react';
import { monto } from '@/lib/tesoreria';
import { netoCuadrilla, SECCIONES_LIQUIDACION, type ResumenCuadrilla, type SeccionLiquidacion } from '@/lib/estibaLocal';

/** Resumen de lo marcado de una cuadrilla, por origen, con su saldo anterior, sus anticipos y el neto. Se actualiza al marcar. */
export default function Resumen({ cuenta }: { cuenta: ResumenCuadrilla }) {
  const ref = useRef<HTMLUListElement>(null);
  const [marcado, setMarcado] = useState<Partial<Record<SeccionLiquidacion, number>>>({});
  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const leer = () => {
      const s: Partial<Record<SeccionLiquidacion, number>> = {};
      form.querySelectorAll<HTMLInputElement>('input[type="checkbox"][name="carga"]:checked').forEach((c) => {
        const k = c.dataset.seccion as SeccionLiquidacion;
        s[k] = (s[k] ?? 0) + (Number(c.dataset.monto) || 0);
      });
      setMarcado(s);
    };
    leer();
    form.addEventListener('change', leer);
    return () => form.removeEventListener('change', leer);
  }, []);
  const linea = (texto: string, valor: number, ayuda?: string, fuerte = false) => (
    <li key={texto}><span>{fuerte ? <strong>{texto}</strong> : texto}{ayuda ? <span className="erp-secundario">{ayuda}</span> : null}</span><strong className="num">{valor < 0 ? `− ${monto(-valor, 'BOB')}` : monto(valor, 'BOB')}</strong></li>
  );
  return (
    <ul ref={ref} className="erp-lista-simple" aria-label="Resumen de la cuadrilla" aria-live="polite" style={{ padding: '4px 14px 8px' }}>
      {linea('Saldo anterior', cuenta.saldo_anterior, 'Liquidaciones aprobadas que faltan pagar')}
      {SECCIONES_LIQUIDACION.map((s) => linea(s.nombre, marcado[s.id] ?? 0))}
      {linea('Anticipos pendientes de descontar', cuenta.anticipos > 0 ? -cuenta.anticipos : 0)}
      {cuenta.pagado > 0 ? linea('Pagos anteriores', cuenta.pagado, 'Ya restados del saldo anterior') : null}
      {cuenta.por_aprobar > 0 ? linea('En liquidaciones por aprobar', cuenta.por_aprobar, 'No entra en el neto hasta que se apruebe') : null}
      {linea('Total neto', netoCuadrilla(cuenta, marcado), 'Con lo que marque abajo', true)}
    </ul>
  );
}
