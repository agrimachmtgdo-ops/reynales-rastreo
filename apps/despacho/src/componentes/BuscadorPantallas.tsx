'use client';
import { usePathname, useRouter } from 'next/navigation';
import { useEffect, useMemo, useRef, useState } from 'react';
import { activoDe, agregarReciente, buscarEnlaces, gruposBuscador, type Resultado } from '@/lib/menu';
import type { Permisos } from '@/lib/perfiles';

/** Evento con el que el botón «Buscar pantalla» (menú lateral u hoja «Más») abre el buscador. */
export const ABRIR_BUSCADOR = 'reynales:abrir-buscador';
const CLAVE_RECIENTES = 'reynales:menu-recientes';

function leerRecientes(): string[] {
  try { return JSON.parse(localStorage.getItem(CLAVE_RECIENTES) ?? '[]') as string[]; } catch { return []; }
}

/**
 * Buscador de pantallas (N4 del plan de navegación): Ctrl + K (o ⌘ + K) en cualquier página.
 * Busca entre las pantallas que ve el usuario, sin acentos; sin texto muestra las 5 recientes.
 * Solo navega: no busca datos (pedidos, clientes).
 */
export default function BuscadorPantallas({ permisos }: { permisos: Permisos }) {
  const ruta = usePathname();
  const router = useRouter();
  const grupos = useMemo(() => gruposBuscador(permisos), [permisos]);
  const [abierto, setAbierto] = useState(false);
  const [texto, setTexto] = useState('');
  const [sel, setSel] = useState(0);
  const [recientes, setRecientes] = useState<string[]>([]);
  const entrada = useRef<HTMLInputElement>(null);
  const antes = useRef<HTMLElement | null>(null);

  // Recientes: cada sección visitada (por equipo, en este navegador).
  useEffect(() => {
    const href = activoDe(ruta, grupos.flatMap((g) => g.enlaces));
    if (!href) return;
    const nueva = agregarReciente(leerRecientes(), href);
    try { localStorage.setItem(CLAVE_RECIENTES, JSON.stringify(nueva)); } catch { /* sin almacenamiento */ }
  }, [ruta, grupos]);

  // Abrir con Ctrl/⌘ + K o con el evento de los botones.
  useEffect(() => {
    const abrir = () => {
      antes.current = document.activeElement as HTMLElement | null;
      setRecientes(leerRecientes());
      setTexto('');
      setSel(0);
      setAbierto(true);
    };
    const alTeclear = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && !e.altKey && e.key.toLowerCase() === 'k') { e.preventDefault(); abrir(); }
    };
    window.addEventListener(ABRIR_BUSCADOR, abrir);
    document.addEventListener('keydown', alTeclear);
    return () => { window.removeEventListener(ABRIR_BUSCADOR, abrir); document.removeEventListener('keydown', alTeclear); };
  }, []);

  // Abierto: foco en la caja y el resto del panel inerte (el Tab no sale del buscador).
  useEffect(() => {
    if (!abierto) return;
    entrada.current?.focus();
    const atras = Array.from(document.querySelectorAll<HTMLElement>('.barra-lateral, .panel-cuerpo, .encabezado-movil, .barra-inferior, .saltar-contenido'));
    atras.forEach((el) => el.setAttribute('inert', ''));
    return () => atras.forEach((el) => el.removeAttribute('inert'));
  }, [abierto]);

  // Mantener visible la opción elegida con las flechas.
  useEffect(() => {
    if (abierto) document.getElementById(`buscador-op-${sel}`)?.scrollIntoView({ block: 'nearest' });
  }, [abierto, sel]);

  const resultados: (Resultado & { reciente?: boolean })[] = useMemo(() => {
    const lista = buscarEnlaces(grupos, texto);
    if (texto.trim()) return lista;
    const rec = recientes.map((h) => lista.find((r) => r.href === h)).filter((r): r is Resultado => !!r).map((r) => ({ ...r, reciente: true }));
    return [...rec, ...lista.filter((r) => !recientes.includes(r.href))];
  }, [grupos, texto, recientes]);

  const cerrar = () => { setAbierto(false); const previo = antes.current; setTimeout(() => previo?.focus(), 0); };
  const ir = (r: Resultado | undefined) => { if (!r) return; setAbierto(false); router.push(r.href); };

  if (!abierto) return null;
  const nRecientes = resultados.filter((r) => r.reciente).length;
  return (
    <>
      <div className="buscador-fondo" aria-hidden="true" onClick={cerrar} />
      <div className="buscador-pantallas" role="dialog" aria-modal="true" aria-label="Buscar pantalla">
        <div className="buscador-entrada">
          <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true" focusable="false"><circle cx="11" cy="11" r="7" /><path d="M20 20l-3.5-3.5" /></svg>
          <input
            ref={entrada} type="text" value={texto} placeholder="Buscar pantalla (p. ej. cobranzas)" autoComplete="off" spellCheck={false}
            role="combobox" aria-expanded="true" aria-controls="buscador-lista" aria-autocomplete="list"
            aria-activedescendant={resultados[sel] ? `buscador-op-${sel}` : undefined}
            onChange={(e) => { setTexto(e.target.value); setSel(0); }}
            onKeyDown={(e) => {
              if (e.key === 'ArrowDown') { e.preventDefault(); setSel((s) => Math.min(s + 1, resultados.length - 1)); }
              else if (e.key === 'ArrowUp') { e.preventDefault(); setSel((s) => Math.max(s - 1, 0)); }
              else if (e.key === 'Enter') { e.preventDefault(); ir(resultados[sel]); }
              else if (e.key === 'Escape') { e.preventDefault(); cerrar(); }
            }}
          />
          <button type="button" className="buscador-cerrar" onClick={cerrar}>Esc</button>
        </div>
        <ul id="buscador-lista" role="listbox" aria-label="Pantallas" className="buscador-lista">
          {resultados.length === 0 && <li className="buscador-vacio" role="presentation">No hay pantallas con «{texto}».</li>}
          {resultados.map((r, i) => (
            <li key={r.href} role="presentation">
              {i === 0 && nRecientes > 0 && <span className="buscador-seccion">Recientes</span>}
              {i === nRecientes && nRecientes > 0 && !texto.trim() && <span className="buscador-seccion">Todas</span>}
              <div
                id={`buscador-op-${i}`} role="option" aria-selected={i === sel}
                className={i === sel ? 'buscador-op seleccionada' : 'buscador-op'}
                onMouseMove={() => setSel(i)} onClick={() => ir(r)}
              >
                <span className="buscador-nombre">{r.texto}</span>
                <span className="buscador-grupo">{r.grupo}</span>
              </div>
            </li>
          ))}
        </ul>
        <p className="buscador-ayuda">↑ ↓ para elegir · Enter para abrir · Esc para cerrar</p>
      </div>
    </>
  );
}

/** Botón «Buscar pantalla» del menú lateral (con la ayuda «Ctrl K») y de la hoja «Más» del celular. */
export function BotonBuscar({ antes, className }: { antes?: () => void; className?: string }) {
  return (
    <button
      type="button" className={className ? `boton-buscar ${className}` : 'boton-buscar'} aria-keyshortcuts="Control+K"
      onClick={() => { antes?.(); window.dispatchEvent(new Event(ABRIR_BUSCADOR)); }}
    >
      <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true" focusable="false"><circle cx="11" cy="11" r="7" /><path d="M20 20l-3.5-3.5" /></svg>
      <span>Buscar pantalla</span>
      <kbd aria-hidden="true">Ctrl K</kbd>
    </button>
  );
}
