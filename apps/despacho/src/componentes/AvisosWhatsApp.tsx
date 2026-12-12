'use client';
import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';
import { usePathname } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { alertaVista } from '@/app/(panel)/comercial/whatsapp/acciones';

type Alerta = {
  id: number;
  nivel: 'aviso' | 'escalada' | 'gerencia';
  conversacion_id: string;
  visto_en: string | null;
  wa_conversaciones: { nombre_perfil: string | null; telefono: string | null } | null;
};

/** Pitido corto (sin archivo de sonido): dos tonos si es escalada. */
export function sonar(escalada: boolean) {
  try {
    const Ctx = window.AudioContext ?? (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    const ctx = new Ctx();
    const tonos = escalada ? [880, 660, 880] : [880];
    tonos.forEach((f, i) => {
      const o = ctx.createOscillator();
      const g = ctx.createGain();
      o.frequency.value = f;
      g.gain.setValueAtTime(0.15, ctx.currentTime + i * 0.25);
      g.gain.exponentialRampToValueAtTime(0.001, ctx.currentTime + i * 0.25 + 0.2);
      o.connect(g).connect(ctx.destination);
      o.start(ctx.currentTime + i * 0.25);
      o.stop(ctx.currentTime + i * 0.25 + 0.22);
    });
    setTimeout(() => void ctx.close(), 1200);
  } catch { /* sin sonido: el aviso en pantalla basta */ }
}

/**
 * Avisos de WhatsApp en todo el panel (W2b): cada 30 segundos lee los avisos abiertos de la persona
 * (aviso al dueño a los 15 min; a la hora, sin dueño: aviso a la encargada de turno). Lo nuevo suena y, si se permitió, sale como notificación
 * del navegador. Solo mientras el panel está abierto: no hay avisos al celular.
 */
export default function AvisosWhatsApp({ usuario, conActivar = true }: { usuario: string; conActivar?: boolean }) {
  const ruta = usePathname();
  const [alertas, setAlertas] = useState<Alerta[]>([]);
  const [permiso, setPermiso] = useState<NotificationPermission | 'no'>('no');
  const avisadas = useRef(new Set<number>());

  const leer = useCallback(async () => {
    const supabase = crearClienteNavegador();
    const { data, error } = await supabase
      .from('wa_alertas')
      .select('id, nivel, conversacion_id, visto_en, wa_conversaciones(nombre_perfil, telefono)')
      .eq('destinatario', usuario)
      .is('resuelta_en', null)
      .order('creado_en', { ascending: false })
      .limit(50);
    if (error) return; // sin la migración W2a, o sin señal: no se muestra nada
    const lista = (data ?? []) as unknown as Alerta[];
    setAlertas(lista);
    for (const a of lista.filter((x) => !x.visto_en && !avisadas.current.has(x.id))) {
      avisadas.current.add(a.id);
      const quien = a.wa_conversaciones?.nombre_perfil || (a.wa_conversaciones?.telefono ? `+${a.wa_conversaciones.telefono}` : 'Un contacto');
      const esc = a.nivel !== 'aviso';
      const titulo = esc ? 'WhatsApp: conversación sin dueño (más de 1 h)' : 'WhatsApp: espera respuesta';
      sonar(esc);
      if ('Notification' in window && Notification.permission === 'granted') {
        try {
          const n = new Notification(titulo, { body: `${quien} espera respuesta.`, tag: `wa-${a.id}`, icon: '/iconos/icono-192.png' });
          n.onclick = () => { window.focus(); window.location.href = `/comercial/whatsapp?c=${a.conversacion_id}`; };
        } catch { /* algunos celulares solo permiten notificaciones desde el service worker */ }
      }
      void alertaVista(a.id);
    }
  }, [usuario]);

  useEffect(() => {
    setPermiso('Notification' in window ? Notification.permission : 'no');
    void leer();
    const id = setInterval(() => { void leer(); }, 30_000);
    return () => clearInterval(id);
  }, [leer]);

  // Bandeja v3: en la propia bandeja no se repite (ya muestra lo mismo); los avisos siguen sonando.
  if (alertas.length === 0 || ruta.startsWith('/comercial/whatsapp')) return null;
  const escaladas = alertas.filter((a) => a.nivel !== 'aviso').length;
  const primera = alertas[0]!;
  // Revisión 12-dic-2026: botón compacto en la cabecera (antes, una franja en cada página).
  return (
    <>
      <Link className={`aviso-chip${escaladas ? ' urgente' : ''}`} href={`/comercial/whatsapp?c=${primera.conversacion_id}`}
        aria-label={`WhatsApp: ${alertas.length === 1 ? '1 conversación espera' : `${alertas.length} conversaciones esperan`} respuesta${escaladas ? `, ${escaladas} sin dueño avisada${escaladas > 1 ? 's' : ''} a usted` : ''}.`}>
        <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
          <path d="M21 11.5a8.4 8.4 0 0 1-12.2 7.5L3 21l2-5.6A8.4 8.4 0 1 1 21 11.5z" />
        </svg>
        WhatsApp <span className="aviso-chip-n">{alertas.length}</span>
      </Link>
      {conActivar && permiso === 'default' && (
        <button type="button" className="aviso-chip aviso-chip-texto" onClick={() => void Notification.requestPermission().then(setPermiso)}>
          Activar avisos
        </button>
      )}
    </>
  );
}
