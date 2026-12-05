'use client';
import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';
import { usePathname } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { sonar } from './AvisosWhatsApp';

type Aviso = { id: string; nivel: 'urgente' | 'decidir' | 'escalada'; titulo: string; detalle: string | null };
const CLAVE = 'alarmas-avisadas';

function leerAvisadas(): Set<string> {
  try { return new Set(JSON.parse(sessionStorage.getItem(CLAVE) ?? '[]') as string[]); } catch { return new Set(); }
}
function guardarAvisadas(s: Set<string>) {
  try { sessionStorage.setItem(CLAVE, JSON.stringify([...s].slice(-200))); } catch { /* sin almacenamiento: puede repetir un sonido */ }
}

/**
 * Campana del centro de alarmas (E1) en todo el panel, para gerencia y administración: cada minuto
 * cuenta lo que espera su intervención. Lo nuevo suena (urgente con tres tonos) y, si se permitió,
 * sale como notificación del navegador. Solo con el panel abierto: el aviso al celular llega en E3.
 */
export default function AvisosAlarmas() {
  const ruta = usePathname();
  const [avisos, setAvisos] = useState<Aviso[]>([]);
  const [permiso, setPermiso] = useState<NotificationPermission | 'no'>('no');
  const avisadas = useRef<Set<string> | null>(null);

  const leer = useCallback(async () => {
    const supabase = crearClienteNavegador();
    const { data, error } = await supabase
      .from('alarmas')
      .select('id, nivel, titulo, detalle')
      .eq('estado', 'abierta')
      .in('nivel', ['urgente', 'decidir', 'escalada'])
      .order('desde')
      .limit(100);
    if (error) return; // sin la migración E1, o sin señal: no se muestra nada
    const lista = (data ?? []) as Aviso[];
    setAvisos(lista);
    avisadas.current ??= leerAvisadas();
    const nuevas = lista.filter((a) => !avisadas.current!.has(a.id));
    if (nuevas.length === 0) return;
    nuevas.forEach((a) => avisadas.current!.add(a.id));
    guardarAvisadas(avisadas.current);
    const urgente = nuevas.find((a) => a.nivel === 'urgente');
    sonar(Boolean(urgente));
    const primera = urgente ?? nuevas[0]!;
    if ('Notification' in window && Notification.permission === 'granted') {
      try {
        const n = new Notification(primera.nivel === 'urgente' ? `Urgente: ${primera.titulo}` : primera.titulo, {
          body: primera.detalle ?? (nuevas.length > 1 ? `y ${nuevas.length - 1} más en Pendientes` : 'Abra Pendientes para atenderla.'),
          tag: `alarma-${primera.id}`, icon: '/iconos/icono-192.png',
        });
        n.onclick = () => { window.focus(); window.location.href = '/pendientes'; };
      } catch { /* algunos celulares solo permiten notificaciones desde el service worker */ }
    }
  }, []);

  useEffect(() => {
    setPermiso('Notification' in window ? Notification.permission : 'no');
    void leer();
    const id = setInterval(() => { void leer(); }, 60_000);
    return () => clearInterval(id);
  }, [leer]);

  if (avisos.length === 0 || ruta.startsWith('/pendientes')) return null;
  const urgentes = avisos.filter((a) => a.nivel === 'urgente');
  const primera = urgentes[0] ?? avisos[0]!;
  return (
    <div className={`alr-campana${urgentes.length ? ' urgente' : ''}`} role="status">
      <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
        <path d="M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z" /><path d="M10 20.5a2 2 0 0 0 4 0" />
      </svg>
      <span className="alr-campana-numero" aria-hidden="true">{avisos.length}</span>
      <span className="alr-campana-texto">
        <strong>{avisos.length === 1 ? '1 pendiente espera su intervención' : `${avisos.length} pendientes esperan su intervención`}</strong>
        {' · '}{urgentes.length ? `Urgente: ${primera.titulo}` : primera.titulo}
      </span>
      <Link href="/pendientes">Ver pendientes</Link>
      {permiso === 'default' && (
        <button type="button" className="boton-texto" onClick={() => void Notification.requestPermission().then(setPermiso)}>
          Activar avisos del navegador
        </button>
      )}
    </div>
  );
}
