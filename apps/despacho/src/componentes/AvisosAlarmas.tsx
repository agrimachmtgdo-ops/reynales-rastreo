'use client';
import Link from 'next/link';
import { useCallback, useEffect, useRef, useState } from 'react';
import { usePathname } from 'next/navigation';
import { crearClienteNavegador } from '@/lib/supabase/client';
import { sonar } from './AvisosWhatsApp';
import { NIVELES_GERENCIA } from '@/lib/alarmas';

type Aviso = { id: string; tipo: string; nivel: 'urgente' | 'decidir' | 'escalada'; titulo: string; detalle: string | null };
/** Los chats por responder ya suenan en la bandeja de WhatsApp: aquí se cuentan (igual que en «Pendientes»), pero no suenan otra vez. */
const TIPOS_CHAT = ['whatsapp_escalada', 'whatsapp_urgente'];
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
 * administrador cuando gerencia marcó «Fuera de oficina» (E2); las urgentes, a ambos.
 * El número es el total exacto de la base, con la misma definición que «Pendientes» (esperaGerencia en lib/alarmas).
 */
export default function AvisosAlarmas() {
  const ruta = usePathname();
  const [total, setTotal] = useState(0);
  const [urgentes, setUrgentes] = useState(0);
  const [primera, setPrimera] = useState<Aviso | null>(null);
  const [falla, setFalla] = useState(false);
  const [permiso, setPermiso] = useState<NotificationPermission | 'no'>('no');
  const avisadas = useRef<Set<string> | null>(null);

  const leer = useCallback(async () => {
    const supabase = crearClienteNavegador();
    const abiertas = (niveles: string[]) => supabase.from('alarmas')
      .select('id, tipo, nivel, titulo, detalle', { count: 'exact' }).eq('estado', 'abierta').in('nivel', niveles);
    const [recientes, porUrgencia, { data: c }] = await Promise.all([
      // Las más nuevas primero: una alarma recién nacida siempre entra en esta lista, aunque haya cientos abiertas.
      abiertas(NIVELES_GERENCIA).order('creada_en', { ascending: false }).limit(100),
      abiertas(['urgente']).order('desde').limit(100),
      supabase.rpc('alarmas_campana'),
    ]);
    if (recientes.error || porUrgencia.error) { setFalla(true); return; } // se conserva el último número, marcado «sin actualizar»
    setFalla(false);
    const deUrgencia = (porUrgencia.data ?? []) as Aviso[];
    const todas = [...deUrgencia, ...((recientes.data ?? []) as Aviso[]).filter((a) => a.nivel !== 'urgente')];
    setTotal(recientes.count ?? todas.length);
    setUrgentes(porUrgencia.count ?? deUrgencia.length);
    setPrimera(todas[0] ?? null);
    const lista = todas.filter((a) => !TIPOS_CHAT.includes(a.tipo));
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
    const aviso = urgente ?? nuevas.find(meSuena)!;
    if ('Notification' in window && Notification.permission === 'granted') {
      try {
        const n = new Notification(aviso.nivel === 'urgente' ? `Urgente: ${aviso.titulo}` : aviso.titulo, {
          body: aviso.detalle ?? (nuevas.length > 1 ? `y ${nuevas.length - 1} más en Pendientes` : 'Abra Pendientes para atenderla.'),
          tag: `alarma-${aviso.id}`, icon: '/iconos/icono-192.png',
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

  if (ruta.startsWith('/pendientes') || (total === 0 && !falla)) return null;
  const resto = total - 1;
  // Revisión 12-dic-2026: botón compacto en la cabecera (antes, una franja en cada página). El detalle va en el nombre accesible.
  return (
    <>
      <Link className={`aviso-chip${urgentes ? ' urgente' : ''}`} href="/pendientes"
        title={falla ? 'No se pudo leer el centro de alarmas. Se vuelve a intentar cada minuto.' : undefined}
        aria-label={`Pendientes de gerencia: ${total}. ${primera ? `${urgentes ? 'Urgente: ' : ''}${primera.titulo}${resto > 0 ? `, y ${resto} más` : ''}.` : ''}${falla ? ' Sin actualizar: no se pudo leer el centro de alarmas.' : ''}`}>
        Pendientes <span className="aviso-chip-n">{falla && total === 0 ? '?' : total}</span>
        {falla ? <span className="aviso-chip-nota">sin actualizar</span> : urgentes > 0 && <span className="aviso-chip-nota">urgente</span>}
      </Link>
      {permiso === 'default' && !ruta.startsWith('/comercial/whatsapp') && (
        <button type="button" className="aviso-chip aviso-chip-texto" onClick={() => void Notification.requestPermission().then(setPermiso)}>
          Activar avisos
        </button>
      )}
    </>
  );
}
