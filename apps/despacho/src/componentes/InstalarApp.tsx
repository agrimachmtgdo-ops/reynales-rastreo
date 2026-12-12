'use client';
import { useEffect, useId, useState } from 'react';

interface EventoInstalar extends Event {
  prompt: () => Promise<void>;
  userChoice: Promise<{ outcome: 'accepted' | 'dismissed' }>;
}

/**
 * Botón «Instalar app» del encabezado. Aparece solo cuando el navegador permite instalar
 * (Chrome de Android, Chrome o Edge de computadora). En iPhone explica cómo agregarla a inicio.
 * No aparece si ya se abrió como app.
 */
export default function InstalarApp() {
  const [evento, setEvento] = useState<EventoInstalar | null>(null);
  const [iphone, setIphone] = useState(false);
  const [ayuda, setAyuda] = useState(false);
  // El botón aparece dos veces (barra lateral y hoja «Más»): cada copia con su propio id.
  const idAyuda = useId();

  useEffect(() => {
    const instalada = window.matchMedia('(display-mode: standalone)').matches
      || (navigator as Navigator & { standalone?: boolean }).standalone === true;
    if (instalada) return;
    const ua = navigator.userAgent;
    setIphone(/iPhone|iPad|iPod/.test(ua) && !/CriOS|FxiOS|EdgiOS/.test(ua));
    const alOfrecer = (e: Event) => { e.preventDefault(); setEvento(e as EventoInstalar); };
    const alInstalar = () => { setEvento(null); setIphone(false); };
    window.addEventListener('beforeinstallprompt', alOfrecer);
    window.addEventListener('appinstalled', alInstalar);
    return () => {
      window.removeEventListener('beforeinstallprompt', alOfrecer);
      window.removeEventListener('appinstalled', alInstalar);
    };
  }, []);

  if (!evento && !iphone) return null;

  async function instalar() {
    if (!evento) { setAyuda((v) => !v); return; }
    await evento.prompt();
    const { outcome } = await evento.userChoice;
    if (outcome === 'accepted') setEvento(null);
  }

  return (
    <div className="instalar-app">
      <button type="button" className="boton-instalar" aria-label="Instalar app" onClick={instalar} aria-expanded={evento ? undefined : ayuda} aria-controls={evento ? undefined : idAyuda}>
        <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
          <path d="M12 3v12M7 10l5 5 5-5M5 21h14" />
        </svg>
        <span>Instalar app</span>
      </button>
      {!evento && ayuda && (
        <p className="ayuda-instalar" id={idAyuda} role="note">
          En iPhone: toque <strong>Compartir</strong> (el cuadrado con la flecha) y luego <strong>«Agregar a inicio»</strong>.
        </p>
      )}
    </div>
  );
}
