'use client';
import { useEffect, useState } from 'react';

/**
 * El calendario de los campos de fecha lo dibuja el navegador con SU idioma: en inglés muestra mes/día/año aunque el
 * panel esté en español. Si pasa eso, se avisa cómo corregirlo, para que nadie lea 03/12 como 12 de marzo.
 */
export default function AvisoFormatoFecha() {
  const [ver, setVer] = useState(false);
  useEffect(() => {
    const partes = new Intl.DateTimeFormat(undefined, { day: '2-digit', month: '2-digit', year: 'numeric' }).formatToParts(new Date());
    setVer(partes[0]?.type !== 'day');
  }, []);
  if (!ver) return null;
  return (
    <p className="ayuda" role="note">
      Este navegador no está en español: los campos de fecha pueden verse como mes/día/año. Cambie su idioma a «Español» para verlos como día/mes/año.
    </p>
  );
}
