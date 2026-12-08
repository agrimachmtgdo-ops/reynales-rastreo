'use client';
import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';
import { usePathname } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { sonar } from './AvisosWhatsApp';

type Aviso = { id: string; tipo: string; nivel: 'urgente' | 'decidir' | 'escalada'; titulo: string; detalle: string | null };
/** Bandeja v3: los chats por responder viven en la bandeja de WhatsApp; esta barra no los mezcla. */
const TIPOS_CHAT = ['whatsapp_escalada', 'whatsapp_urgente'];
const CLAVE_CERRADA = 'alarmas-barra-cerrada';
const CLAVE = 'alarmas-avisadas';
const CLAVE_RESUMEN = 'alarmas-resumen-avisado';
type Campana = { suena: boolean; fuera_oficina: boolean; silencio?: boolean; resumen: string | null };

function leerAvisadas(): Set<string> {
  try { return new Set(JSON.parse(sessionStorage.getItem(CLAVE) ?? '[]') as string[]); } catch { return new Set(); }
}
function guardarAvisadas(s: Set<string>) {
  try { sessionStorage.setItem(CLAVE, JSON.stringify([...s].slice(-200))); } catch { /* sin almacenamiento: puede repetir un sonido */ }
}

/** Una sola notificación por día cuando sale el resumen (en este navegador). */
function avisarResumen(c: Campana | null) {
  if (!c?.resumen || !c.suena) return;
  try {
    if (localStorage.getItem(CLAVE_RESUMEN) === c.resumen) return;
    localStorage.setItem(CLAVE_RESUMEN, c.resumen);
  } catch { return; }
  if ('Notification' in window && Notification.permission === 'granted') {
    try {
      const n = new Notification('Resumen del día listo', { body: 'Vea cómo está la operación en Pendientes → Resumen del día.', tag: `resumen-${c.resumen}`, icon: '/iconos/icono-192.png' });
      n.onclick = () => { window.focus(); window.location.href = '/pendientes?v=resumen'; };
    } catch { /* algunos celulares solo permiten notificaciones desde el service worker */ }
  }
}

/**
 * Campana del centro de alarmas en todo el panel, para gerencia y administración: cada minuto
 * cuenta lo que espera su intervención. Lo nuevo suena (urgente con tres tonos) y, si se permitió,
 * sale como notificación del navegador. «Por decidir» y «Escaladas» suenan a gerencia, o al
 * administrador cuando gerencia marcó «Fuera de oficina» (E2); las urgentes, a ambos. Solo con el panel abierto: el aviso al celular llega en E3.
 */
export default function AvisosAlarmas() {
  const ruta = usePathname();
  const [avisos, setAvisos] = useState<Aviso[]>([]);
  const [permiso, setPermiso] = useState<NotificationPermission | 'no'>('no');
  // Cerrada: se guarda qué avisos había; vuelve a aparecer si llega uno nuevo. Un urgente no se puede cerrar.
  const [cerrada, setCerrada] = useState<string | null>(null);
  const avisadas = useRef<Set<string> | null>(null);

  const leer = useCallback(async () => {
    const supabase = crearClienteNavegador();
    const [{ data, error }, { data: c }] = await Promise.all([
      supabase
        .from('alarmas')
        .select('id, tipo, nivel, titulo, detalle')
        .eq('estado', 'abierta')
        .in('nivel', ['urgente', 'decidir', 'escalada'])
        .not('tipo', 'in', `(${TIPOS_CHAT.join(',')})`)
        .order('desde')
        .limit(100),
      supabase.rpc('alarmas_campana'),
    ]);
    if (error) return; // sin la migración, o sin señal: no se muestra nada
    const lista = (data ?? []) as Aviso[];
    setAvisos(lista);
    // E2: «Por decidir» y «Escaladas» le suenan a gerencia; al administrador, solo si gerencia está fuera de oficina.
    // Sin la migración E2 (c nulo), suenan como en E1.
    const campana = (c ?? null) as Campana | null;
    // E3: en horario de silencio (19:00–07:00 por defecto) solo suenan las urgentes.
    const meSuena = (a: Aviso) => a.nivel === 'urgente' || !campana || (campana.suena && !campana.silencio);
    avisarResumen(campana);
    avisadas.current ??= leerAvisadas();
    const nuevas = lista.filter((a) => !avisadas.current!.has(a.id));
    if (nuevas.length === 0) return;
    nuevas.forEach((a) => avisadas.current!.add(a.id));
    guardarAvisadas(avisadas.current);
    if (!nuevas.some(meSuena)) return; // se ven en la barra, sin sonido
    const urgente = nuevas.find((a) => a.nivel === 'urgente');
    sonar(Boolean(urgente));
    const primera = urgente ?? nuevas.find(meSuena)!;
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
    try { setCerrada(sessionStorage.getItem(CLAVE_CERRADA)); } catch { /* sin almacenamiento: no se recuerda */ }
    void leer();
    const id = setInterval(() => { void leer(); }, 60_000);
    return () => clearInterval(id);
  }, [leer]);

  if (avisos.length === 0 || ruta.startsWith('/pendientes')) return null;
  const urgentes = avisos.filter((a) => a.nivel === 'urgente');
  const firma = avisos.map((a) => a.id).sort().join(',');
  if (!urgentes.length && cerrada === firma) return null;
  const primera = urgentes[0] ?? avisos[0]!;
  const resto = avisos.length - 1;
  const cerrar = () => {
    setCerrada(firma);
    try { sessionStorage.setItem(CLAVE_CERRADA, firma); } catch { /* sin almacenamiento */ }
  };
  return (
    <div className={`alr-campana${urgentes.length ? ' urgente' : ''}`} role="status">
      <span className="alr-campana-numero" aria-hidden="true">{avisos.length}</span>
      <strong className="alr-campana-titulo">Pendientes de gerencia</strong>
      <span className="alr-campana-texto">
        {urgentes.length ? `Urgente: ${primera.titulo}` : primera.titulo}{resto > 0 ? ` · y ${resto} más` : ''}
      </span>
      <Link href="/pendientes">Ver pendientes</Link>
      {permiso === 'default' && !ruta.startsWith('/comercial/whatsapp') && (
        <button type="button" className="boton-texto" onClick={() => void Notification.requestPermission().then(setPermiso)}>
          Activar avisos
        </button>
      )}
      {!urgentes.length && (
        <button type="button" className="alr-campana-cerrar" onClick={cerrar} aria-label="Ocultar hasta que llegue un aviso nuevo">✕</button>
      )}
    </div>
  );
}
