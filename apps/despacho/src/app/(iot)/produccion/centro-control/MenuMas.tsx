'use client';
import { useEffect, useRef } from 'react';
import { usePathname } from 'next/navigation';

/** «Más» de la barra inferior del celular: abre la lista del resto de pantallas y se cierra al cambiar de pantalla. */
export default function MenuMas({ icono, children }: { icono: React.ReactNode; children: React.ReactNode }) {
  const ref = useRef<HTMLDetailsElement>(null);
  const ruta = usePathname();
  useEffect(() => { if (ref.current) ref.current.open = false; }, [ruta]);
  return (
    <details ref={ref} className="iot-mas">
      <summary>{icono}Más</summary>
      <div className="iot-mas-lista">{children}</div>
    </details>
  );
}
