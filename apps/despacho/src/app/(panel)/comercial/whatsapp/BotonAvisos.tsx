'use client';
import { useEffect, useState } from 'react';

/**
 * Bandeja v3: «Activar avisos» una sola vez, en la cabecera, y solo si este navegador todavía no los permite.
 * v4: en escritorio se ve solo la campana (el texto queda para lectores de pantalla y celular).
 * Pide el permiso de notificaciones del navegador (los de la bandeja y los de Pendientes usan el mismo).
 */
export default function BotonAvisos() {
  const [permiso, setPermiso] = useState<NotificationPermission | 'no'>('no');
  useEffect(() => { setPermiso('Notification' in window ? Notification.permission : 'no'); }, []);
  if (permiso !== 'default') return null;
  return (
    <button type="button" className="wa-boton-cabecera wa4-campana" title="Activar avisos en este navegador" onClick={() => void Notification.requestPermission().then(setPermiso)}>
      <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
        <path d="M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z" /><path d="M10 20.5a2 2 0 0 0 4 0" />
      </svg>
      <span className="wa4-campana-texto">Activar avisos</span>
    </button>
  );
}
