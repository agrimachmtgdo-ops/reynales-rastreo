'use client';
import { useEffect, useState } from 'react';
import { formatoEspera, minutosEntre, semaforo } from '@/lib/patio';

/** Tiempo en planta que avanza solo cada minuto, con el color del semáforo. */
export default function RelojEspera({ desde, hasta, amarilla, roja, clase = '' }: { desde: string; hasta?: string; amarilla: number; roja: number; clase?: string }) {
  const [ahora, setAhora] = useState(() => Date.now());
  useEffect(() => {
    if (hasta) return;
    const t = setInterval(() => setAhora(Date.now()), 60_000);
    return () => clearInterval(t);
  }, [hasta]);
  const min = minutosEntre(desde, hasta ?? ahora);
  return <span className={`reloj-espera espera-${semaforo(min, amarilla, roja)} ${clase}`} suppressHydrationWarning>{formatoEspera(min)}</span>;
}
