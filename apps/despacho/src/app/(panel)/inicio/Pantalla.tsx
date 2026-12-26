'use client';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';

const CLASE = 'pg-ampliada', MIN = 60_000;
/** Pantalla completa con salida por botón y Escape. Si el navegador no la permite, amplía el panel dentro de la ventana y lo dice. */
export function PantallaCompleta() {
  const [modo, setModo] = useState<'no' | 'completa' | 'ampliada'>('no'), { refresh } = useRouter();
  useEffect(() => {
    const cambio = () => setModo((m) => (document.fullscreenElement ? 'completa' : m === 'completa' ? 'no' : m));
    const tecla = (e: KeyboardEvent) => { if (e.key === 'Escape' && !document.fullscreenElement && !document.querySelector('dialog[open]')) setModo('no'); };
    document.addEventListener('fullscreenchange', cambio); document.addEventListener('keydown', tecla);
    return () => { document.removeEventListener('fullscreenchange', cambio); document.removeEventListener('keydown', tecla); };
  }, []);
  useEffect(() => {
    document.documentElement.classList.toggle(CLASE, modo !== 'no');
    // Una pantalla que queda prendida vuelve a leer sola. Es la misma lectura: no guarda ni envía nada.
    const t = modo === 'no' ? undefined : setInterval(refresh, 10 * MIN);
    return () => { clearInterval(t); document.documentElement.classList.remove(CLASE); };
  }, [modo, refresh]);
  const pulsar = async () => {
    if (document.fullscreenElement) return void document.exitFullscreen();
    if (modo !== 'no') return setModo('no');
    try { await document.documentElement.requestFullscreen(); setModo('completa'); } catch { setModo('ampliada'); }
  };
  return <button type="button" className="boton secundario rg-grande-solo" onClick={pulsar}>{modo === 'no' ? 'Pantalla completa' : modo === 'completa' ? 'Salir de pantalla completa' : 'Salir de vista ampliada'}</button>;
}

/** Cuánto hace que se leyeron los datos. Pasados 15 minutos avisa y ofrece volver a leer. */
export function Frescura({ leido, hora }: { leido: string; hora: string }) {
  const [min, setMin] = useState(0), { refresh } = useRouter();
  useEffect(() => { const c = () => setMin(Math.max(0, Math.floor((Date.now() - Date.parse(leido)) / MIN))); c(); const t = setInterval(c, MIN / 2); return () => clearInterval(t); }, [leido]);
  return min < 15 ? <span>Leído a las {hora}</span> : <span className="rg-vencido" role="status">Datos de hace {min < 120 ? `${min} minutos` : `${Math.floor(min / 60)} horas`} <button type="button" className="boton secundario" onClick={refresh}>Actualizar</button></span>;
}
