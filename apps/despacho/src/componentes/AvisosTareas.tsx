'use client';
import Link from 'next/link';
import { useCallback, useEffect, useRef, useState, useTransition } from 'react';
import { usePathname } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { posponerDesdeAviso, tareaAvisada } from '@/app/(panel)/comercial/tareas/acciones';
import { HORAS_AVISO, horaLaPaz } from '@/lib/tareas';
import { sonar } from './AvisosWhatsApp';

type TareaAviso = { id: string; titulo: string; vence_en: string; avisada_en: string | null };

/**
 * Aviso de tareas comerciales en todo el panel (W3c): cada minuto lee las tareas de la persona que
 * vencieron en las últimas horas. La nueva suena una vez (y sale como notificación del navegador si se
 * permitió). Solo mientras el panel está abierto: no hay avisos al celular (decisión 5 del plan W3).
 */
export default function AvisosTareas({ usuario }: { usuario: string }) {
  const ruta = usePathname();
  const [tareas, setTareas] = useState<TareaAviso[]>([]);
  const [pendiente, iniciar] = useTransition();
  const avisadas = useRef(new Set<string>());

  const leer = useCallback(async () => {
    const supabase = crearClienteNavegador();
    const ahora = Date.now();
    const { data, error } = await supabase
      .from('tareas_comerciales')
      .select('id, titulo, vence_en, avisada_en')
      .eq('responsable_id', usuario)
      .eq('estado', 'pendiente')
      .lte('vence_en', new Date(ahora).toISOString())
      .gte('vence_en', new Date(ahora - HORAS_AVISO * 3_600_000).toISOString())
      .order('vence_en', { ascending: false })
      .limit(20);
    if (error) return; // sin la migración W3c, o sin señal: no se muestra nada
    const lista = (data ?? []) as TareaAviso[];
    setTareas(lista);
    for (const t of lista.filter((x) => !x.avisada_en && !avisadas.current.has(x.id))) {
      avisadas.current.add(t.id);
      sonar(false);
      if ('Notification' in window && Notification.permission === 'granted') {
        try {
          const n = new Notification(`Tarea ${horaLaPaz(t.vence_en)}`, { body: t.titulo, tag: `tarea-${t.id}`, icon: '/iconos/icono-192.png' });
          n.onclick = () => { window.focus(); window.location.href = `/comercial/tareas?t=${t.id}`; };
        } catch { /* algunos celulares solo permiten notificaciones desde el service worker */ }
      }
      void tareaAvisada(t.id);
    }
  }, [usuario]);

  useEffect(() => {
    void leer();
    const id = setInterval(() => { void leer(); }, 60_000);
    return () => clearInterval(id);
  }, [leer]);

  if (tareas.length === 0) return null;
  const t = tareas[0]!;
  const otras = tareas.length - 1;
  // Revisión 12-dic-2026: botón compacto en la cabecera (antes, una franja en cada página).
  return (
    <>
      {ruta.startsWith('/comercial/tareas') ? (
        <span className="aviso-chip aviso-chip-oro">Tarea {horaLaPaz(t.vence_en)}: {t.titulo}{otras > 0 && ` · y ${otras} más`}</span>
      ) : (
        <Link className="aviso-chip aviso-chip-oro" href={`/comercial/tareas?t=${t.id}`}
          aria-label={`Tarea de las ${horaLaPaz(t.vence_en)}: ${t.titulo}${otras > 0 ? `, y ${otras} más` : ''}.`}>
          Tarea {horaLaPaz(t.vence_en)}{tareas.length > 1 && <span className="aviso-chip-n">{tareas.length}</span>}
        </Link>
      )}
      <button type="button" className="aviso-chip aviso-chip-texto" disabled={pendiente} aria-label={`Posponer 1 hora la tarea «${t.titulo}»`}
        onClick={() => iniciar(async () => { await posponerDesdeAviso(t.id); await leer(); })}>
        Posponer 1 h
      </button>
    </>
  );
}
