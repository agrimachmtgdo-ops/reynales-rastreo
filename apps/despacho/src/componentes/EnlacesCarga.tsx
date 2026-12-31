'use client';
import Link from 'next/link';
import { usePathname, useSearchParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import type { Circuito } from '@/lib/circuitosCarga';

const CLAVE = 'carga-circuito:';

/** Al volver a un circuito se conserva lo que estaba elegido en él (planta, grupo de camiones). */
export default function EnlacesCarga({ circuitos, activa }: { circuitos: Circuito[]; activa: Circuito['id'] }) {
  const ruta = usePathname(), consulta = useSearchParams(), [previas, setPrevias] = useState<Record<string, string>>({});
  useEffect(() => {
    const q = new URLSearchParams(consulta);
    q.delete('ok'); q.delete('error');
    try {
      sessionStorage.setItem(CLAVE + activa, q.toString());
      setPrevias(Object.fromEntries(circuitos.map((c) => [c.id, sessionStorage.getItem(CLAVE + c.id) ?? ''])));
    } catch { /* Sin almacenamiento, cada pestaña abre en su vista inicial. */ }
  }, [ruta, consulta, activa, circuitos]);
  return (<nav className="pestanas no-imprimir" aria-label="Preparación y carga">
    {circuitos.map((c) => <Link key={c.id} href={previas[c.id] ? `${c.href}?${previas[c.id]}` : c.href} className={c.id === activa ? 'activa' : undefined} aria-current={c.id === activa ? 'page' : undefined}>{c.texto}</Link>)}
  </nav>);
}
