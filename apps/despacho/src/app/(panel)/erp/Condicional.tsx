'use client';
import { useEffect, useRef, useState } from 'react';

/** Muestra sus campos solo cuando el campo `campo` del formulario tiene uno de los `valores` (p. ej. datos del cheque). */
export default function Condicional({ campo, valores, children }: { campo: string; valores: string[]; children: React.ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  const [ver, setVer] = useState(false);
  useEffect(() => {
    const form = ref.current?.closest('form');
    if (!form) return;
    const leer = () => {
      const el = form.elements.namedItem(campo);
      let v = '';
      if (el instanceof RadioNodeList) v = el.value;
      else if (el instanceof HTMLInputElement && el.type === 'checkbox') v = el.checked ? el.value : '';
      else if (el && 'value' in el) v = String((el as unknown as { value: string }).value);
      setVer(valores.includes(v));
    };
    leer();
    form.addEventListener('change', leer);
    return () => form.removeEventListener('change', leer);
  }, [campo, valores]);
  // Oculto con `hidden` + `disabled` para que los campos ocultos no se envíen ni bloqueen el envío.
  return <fieldset ref={ref as never} className="erp-condicional" hidden={!ver} disabled={!ver}>{children}</fieldset>;
}
