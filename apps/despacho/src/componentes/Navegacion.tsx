'use client';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import {
  activoDe, activoEnBarra, barraPara, esNuevo, gruposBuscador, gruposPara, MENU_ANTERIOR, mismoEnlace, plegadosPorDefecto, ubicacionDe,
  type Enlace, type Grupo, type NombreIcono,
} from '@/lib/menu';
import { TRAZO_MODULO, TRAZO_PANTALLA } from '@/lib/menuLateral';
import type { Permisos } from '@/lib/perfiles';
import { BotonBuscar } from '@/componentes/BuscadorPantallas';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';

/** Íconos de trazo (24×24), decorativos: el texto del enlace ya dice a dónde va. */
const ICONOS: Record<NombreIcono, React.ReactNode> = {
  tablero: <><rect x="3" y="3" width="7" height="9" rx="1" /><rect x="14" y="3" width="7" height="5" rx="1" /><rect x="14" y="12" width="7" height="9" rx="1" /><rect x="3" y="16" width="7" height="5" rx="1" /></>,
  pedidos: <><path d="M9 3h6a1 1 0 0 1 1 1v1H8V4a1 1 0 0 1 1-1z" /><path d="M16 5h2a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1h2" /><path d="M9 12h6M9 16h4" /></>,
  programa: <><rect x="3" y="5" width="18" height="16" rx="2" /><path d="M16 3v4M8 3v4M3 10h18" /></>,
  bloqueos: <><path d="M3 10h18v5H3z" /><path d="M7 10l-3 5M12 10l-3 5M17 10l-3 5M21 10l-3 5" /><path d="M5 15v4M19 15v4" /></>,
  misiones: <><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></>,
  almacen: <><path d="M3 9l9-5 9 5v11H3z" /><path d="M7 20v-7h10v7M7 16h10" /></>,
  lotes: <><path d="M12 3l8 4-8 4-8-4z" /><path d="M4 12l8 4 8-4" /><path d="M4 17l8 4 8-4" /></>,
  recepciones: <><path d="M2 7h11v9H2z" /><path d="M13 10h4l3 3v3h-7" /><circle cx="6" cy="17.5" r="1.8" /><circle cx="16" cy="17.5" r="1.8" /><path d="M7.5 4v5M5.5 7l2 2 2-2" /></>,
  acopio: <><path d="M8 4h8l-1.5 3c3 1.5 4.5 4.5 4.5 8 0 3-2 5-7 5s-7-2-7-5c0-3.5 1.5-6.5 4.5-8z" /><path d="M9.5 7h5M9 13h6M9 16h6" /></>,
  turnos: <><circle cx="12" cy="13" r="8" /><path d="M12 9v4l3 2M9 2h6" /></>,
  produccion: <><path d="M3 20V10l5 3v-3l5 3V6h3l1 4h4v10z" /><path d="M7 17h2M12 17h2M17 17h1" /></>,
  precios: <><path d="M3 12V4a1 1 0 0 1 1-1h8l9 9-9 9z" /><circle cx="7.5" cy="7.5" r="1.5" /></>,
  cobranzas: <><rect x="2" y="6" width="20" height="12" rx="2" /><circle cx="12" cy="12" r="2.5" /><path d="M6 10v4M18 10v4" /></>,
  tipoCambio: <><circle cx="12" cy="12" r="9" /><path d="M14.8 9.2c-.5-.9-1.6-1.4-2.8-1.4-1.6 0-2.8.8-2.8 2.1 0 2.9 5.8 1.5 5.8 4.3 0 1.3-1.2 2.2-3 2.2-1.3 0-2.5-.6-3-1.6M12 6v1.8M12 16.2V18" /></>,
  reportes: <><path d="M4 20V10M10 20V4M16 20v-7M22 20H2" /></>,
  catalogos: <><path d="M4 5a2 2 0 0 1 2-2h13v16H6a2 2 0 0 0-2 2z" /><path d="M4 19V5M8 7h7" /></>,
  prospectos: <><circle cx="9" cy="8" r="3.5" /><path d="M3 20c0-3.3 2.7-6 6-6M15 13l2 2 4-4" /></>,
  compradores: <><circle cx="12" cy="12" r="9" /><path d="M3 12h18M12 3c2.5 2.7 3.8 5.7 3.8 9s-1.3 6.3-3.8 9c-2.5-2.7-3.8-5.7-3.8-9S9.5 5.7 12 3z" /></>,
  tareas: <><path d="M9 6h11M9 12h11M9 18h11" /><path d="M3.5 6l1.5 1.5L7.5 5M3.5 12l1.5 1.5 2.5-2.5" /><circle cx="5" cy="18" r="1.5" /></>,
  atencion: <><path d="M4 14v-2a8 8 0 0 1 16 0v2" /><rect x="3" y="14" width="4" height="6" rx="1.5" /><rect x="17" y="14" width="4" height="6" rx="1.5" /><path d="M19 20c0 1-1.2 1.5-3 1.5h-2" /></>,
  whatsapp: <><path d="M4.5 19.5l1.2-3.6A8 8 0 1 1 8.6 19z" /><path d="M9 9.5c0 2.5 2.5 5 5 5l1.2-1.2-1.8-.9-.8.6c-.9-.4-1.7-1.2-2.1-2.1l.6-.8-.9-1.8z" /></>,
  pendientes: <><path d="M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z" /><path d="M10 20.5a2 2 0 0 0 4 0" /></>,
  silos: <><path d="M6 8c0-2.2 2.7-4 6-4s6 1.8 6 4v12H6z" /><path d="M6 8h12M6 13h12M10 20v-4h4v4" /></>,
  mantenimiento: <><path d="M14.7 6.3a4 4 0 0 0-5.4 5.1L3.5 17.2a1.8 1.8 0 0 0 2.5 2.5l5.8-5.8a4 4 0 0 0 5.1-5.4l-2.6 2.6-2.3-.5-.5-2.3z" /></>,
  parte: <><path d="M7 3h7l5 5v13H7z" /><path d="M14 3v5h5M10 13h6M10 17h4" /><path d="M4 7v14h3" /></>,
  balance: <><path d="M12 4v16M8 20h8M5 7h14" /><path d="M5 7l-3 6a3 3 0 0 0 6 0zM19 7l-3 6a3 3 0 0 0 6 0z" /></>,
  cotizaciones: <><path d="M7 3h7l5 5v13H7z" /><path d="M14 3v5h5" /><path d="M13.5 11.5c-.4-.6-1-.9-1.8-.9-1 0-1.7.5-1.7 1.3 0 1.8 3.6.9 3.6 2.7 0 .8-.8 1.4-1.9 1.4-.8 0-1.6-.4-1.9-1M11.8 9.6v1M11.8 16v1" /></>,
  estiba: <><path d="M3 20h18" /><path d="M5 20v-5h6v5M13 20v-5h6v5M9 15v-5h6v5" /><path d="M10 10V7l2-2 2 2v3" /></>,
  cuentas: <><path d="M3 10l9-6 9 6" /><path d="M5 10v8M9.5 10v8M14.5 10v8M19 10v8M3 20h18" /></>,
  ajustes: <><path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0" /><circle cx="16" cy="6" r="2" /><circle cx="10" cy="12" r="2" /><circle cx="18" cy="18" r="2" /></>,
  empresa: <><path d="M3 21h18M5 21V8l7-4 7 4v13" /><path d="M9 21v-5h6v5M9 11h.01M12 11h.01M15 11h.01" /></>,
  fletes: <><path d="M2 8h10v8H2z" /><path d="M12 11h4l3 3v2h-7" /><circle cx="6" cy="17.5" r="1.6" /><circle cx="15.5" cy="17.5" r="1.6" /><circle cx="19" cy="5.5" r="3" /><path d="M19 4.3v2.4" /></>,
  envasado: <><path d="M3 8l9-4 9 4-9 4z" /><path d="M3 8v8l9 4 9-4V8M12 12v8" /></>,
  trazabilidad: <><circle cx="5" cy="6" r="2" /><circle cx="19" cy="6" r="2" /><circle cx="12" cy="18" r="2" /><path d="M7 6h10M6 8l5 8.3M18 8l-5 8.3" /></>,
  graficaProduccion: <><path d="M3 17a9 9 0 0 1 18 0" /><path d="M12 17l4.5-5" /><circle cx="12" cy="17" r="1.2" /></>,
  informeProduccion: <><path d="M6 3h9l4 4v14H6z" /><path d="M15 3v4h4M9 18v-3M12 18v-6M15 18v-4" /></>,
  erp: <><rect x="3" y="4" width="18" height="16" rx="2" /><path d="M3 9h18M8 4v16M12 13h5M12 16.5h3" /></>,
  firmas: <><path d="M4 20h16" /><path d="M14.5 4.5l3 3L9 16H6v-3z" /></>,
  deudas: <><path d="M6 3h12v18l-2-1.5-2 1.5-2-1.5-2 1.5-2-1.5L6 21z" /><path d="M9 8h6M9 12h6M9 16h3" /></>,
  pagos: <><rect x="2" y="6" width="15" height="12" rx="2" /><path d="M17 12h5M19.5 9.5L22 12l-2.5 2.5M6 12h4" /></>,
  usuarios: <><circle cx="9" cy="8" r="3.5" /><path d="M2.5 20c.8-3.5 3.4-5.5 6.5-5.5s5.7 2 6.5 5.5" /><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18.5 14.8c1.6.9 2.6 2.7 3 5.2" /></>,
};

/** trazo: dibujo propio del menú verde (lib/menuLateral.ts); sin él se usa el ícono de siempre. */
function Icono({ nombre, trazo }: { nombre: NombreIcono; trazo?: string }) {
  return (
    <svg className="icono-menu" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      {trazo ? <path d={trazo} /> : ICONOS[nombre]}
    </svg>
  );
}

/** Fecha local AAAA-MM-DD (para la etiqueta «nuevo»). */
function hoyLocal() {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

function EnlaceMenu({ e, activo, hoy, trazo, onClick }: { e: Enlace; activo: boolean; hoy?: string; trazo?: string; onClick?: () => void }) {
  return (
    <Link href={e.href} className={activo ? 'activo' : undefined} aria-current={activo ? 'page' : undefined} onClick={onClick}>
      <Icono nombre={e.icono} trazo={trazo} />
      <span>{e.texto}</span>
      {hoy && esNuevo(e, hoy) && <span className="punto-nuevo" title="Pantalla nueva"><span className="solo-lector">(nuevo)</span></span>}
    </Link>
  );
}

/** F1 usa su propia memoria de grupos plegados: los nombres de los grupos cambiaron. */
const CLAVE_PLEGADOS = MENU_ANTERIOR ? 'reynales:menu-plegados' : 'reynales:menu-f1-plegados';

/** Un módulo con menú propio (Finanzas): al entrar, reemplaza al menú general, con «Volver al ERP» arriba. */
function MenuDeModulo({ grupo, entrada, seccion, planta, inicio }: { grupo: Grupo; entrada: Enlace; seccion: string; planta?: string | null; inicio: string }) {
  return (
    <nav aria-label={`Menú de ${grupo.titulo}`} className="menu-lateral menu-modulo">
      <Link href={inicio} className="menu-volver">
        <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false"><path d="M19 12H5M11 6l-6 6 6 6" /></svg>
        <span>Volver al ERP</span>
      </Link>
      <div className="menu-modulo-titulo"><strong>{grupo.titulo}</strong>{planta ? <span>Planta {planta}</span> : null}</div>
      <div className="enlaces-grupo">
        {grupo.enlaces.map((e) => {
          const activa = e.href === entrada.href;
          return (
            <div key={e.href}>
              <EnlaceMenu e={e} activo={activa} />
              {activa && e.subEnLateral && e.sub && (
                <div className="menu-sub">
                  {e.sub.map((s) => <Link key={s.href} href={s.href} className={s.href === seccion ? 'en-seccion' : undefined} aria-current={s.href === seccion ? 'page' : undefined}>{s.texto}</Link>)}
                </div>
              )}
            </div>
          );
        })}
      </div>
    </nav>
  );
}

/**
 * Secciones de la entrada actual (p. ej. Cuentas por cobrar: Cartera, Por facturar, Anticipos, Crédito e Histórico).
 * Va arriba de la página. Las que ya se ven en el menú lateral (Tesorería) solo aparecen aquí en el celular.
 */
export function SeccionesEntrada({ permisos }: { permisos: Permisos }) {
  const ruta = usePathname();
  if (MENU_ANTERIOR) return null;
  const u = ubicacionDe(ruta, gruposPara(permisos));
  if (!u?.entrada.sub) return null;
  // Donde la página trae sus pestañas, la barra solo muestra lo que falta.
  const propias = u.entrada.sub.some((s) => s.enPagina && s.href === u.seccion);
  const secciones = propias ? u.entrada.sub.filter((s) => !s.enPagina) : u.entrada.sub;
  if (secciones.length === 0) return null;
  return (
    <nav className={`secciones-entrada${u.entrada.subEnLateral ? ' solo-movil' : ''}`} aria-label={`Secciones de ${u.entrada.texto}`}>
      {secciones.map((s) => <Link key={s.href} href={s.href} aria-current={s.href === u.seccion ? 'page' : undefined}>{s.texto}</Link>)}
    </nav>
  );
}

/** Nombre del módulo en una sola línea del menú lateral (maqueta «F1 · 04»); el completo queda como ayuda del enlace. */
const tituloCorto = (titulo: string) => (titulo === 'Logística, Despacho y Rastreo' ? 'Logística y Rastreo' : titulo);

/** Desplaza solo la lista del menú (no la página) lo justo para que el elemento quede a la vista. */
function mostrarEnMenu(el: Element | null | undefined) {
  const lista = el?.closest<HTMLElement>('.menu-lateral');
  if (!el || !lista) return;
  const e = el.getBoundingClientRect();
  const l = lista.getBoundingClientRect();
  if (e.top < l.top || e.height > l.height) lista.scrollTop += e.top - l.top;
  else if (e.bottom > l.bottom) lista.scrollTop += e.bottom - l.bottom;
}

/**
 * Menú lateral (computadora): los módulos del ERP, filtrados por perfil, cargo y planta.
 * Los grupos se pliegan; cada equipo recuerda cómo los dejó y el grupo de la página actual siempre se abre.
 */
export default function Navegacion({ permisos, planta, verde = false }: { permisos: Permisos; planta?: string | null; /** Presentación de Yacuiba. */ verde?: boolean }) {
  const ruta = usePathname();
  const grupos = gruposPara(permisos);
  const activo = activoDe(ruta, grupos.flatMap((g) => g.enlaces));
  const [plegados, setPlegados] = useState<string[]>(() => plegadosPorDefecto(grupos));
  const [hoy, setHoy] = useState<string | undefined>(undefined);
  useEffect(() => {
    setHoy(hoyLocal());
    try {
      const guardado = localStorage.getItem(CLAVE_PLEGADOS);
      if (guardado) setPlegados(JSON.parse(guardado) as string[]);
    } catch { /* sin almacenamiento: quedan los de por defecto */ }
  }, []);
  const alternar = (titulo: string) => setPlegados((actual) => {
    const nuevo = actual.includes(titulo) ? actual.filter((t) => t !== titulo) : [...actual, titulo];
    try { localStorage.setItem(CLAVE_PLEGADOS, JSON.stringify(nuevo)); } catch { /* sin almacenamiento */ }
    return nuevo;
  });

  // Menú verde: en pantallas bajas, la pantalla actual queda a la vista al entrar.
  useEffect(() => {
    if (verde) mostrarEnMenu(document.querySelector('.ry-nav .menu-lateral [aria-current="page"]'));
  }, [verde, ruta]);
  const trazoModulo = (titulo: string) => (verde ? TRAZO_MODULO[titulo] : undefined);
  const trazoPantalla = (href: string) => (verde ? TRAZO_PANTALLA[href] : undefined);

  const ubicacion = MENU_ANTERIOR ? null : ubicacionDe(ruta, grupos);
  if (ubicacion?.grupo.aparte) {
    return <MenuDeModulo grupo={ubicacion.grupo} entrada={ubicacion.entrada} seccion={ubicacion.seccion} planta={planta} inicio={grupos[0]?.enlaces[0]?.href ?? '/'} />;
  }

  return (
    <nav aria-label="Menú principal" className={MENU_ANTERIOR ? 'menu-lateral' : 'menu-lateral menu-modulos'}>
      {grupos.map((g) => {
        const conActivo = g.enlaces.some((e) => e.href === activo);
        if (g.aparte) {
          return (
            <div key={g.titulo} className="grupo-lateral">
              <Link href={g.enlaces[0]!.href} className="modulo-aparte">
                {g.icono && <Icono nombre={g.icono} trazo={trazoModulo(g.titulo)} />}
                <span title={g.titulo}>{tituloCorto(g.titulo)}</span>
                <svg className="flecha-grupo" viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false"><path d="M5 12h14M13 6l6 6-6 6" /></svg>
              </Link>
            </div>
          );
        }
        // Un grupo de un solo enlace (Análisis, o Inicio con solo Tablero) no lleva título ni se pliega.
        const unico = g.enlaces.length === 1 ? g.enlaces[0] : undefined;
        if (unico) {
          return <div key={g.titulo} className="grupo-lateral"><EnlaceMenu e={g.titulo === 'Inicio' && !MENU_ANTERIOR ? { ...unico, texto: 'Inicio' } : unico} activo={unico.href === activo} hoy={hoy} trazo={trazoModulo(g.titulo === 'Inicio' ? g.titulo : '') ?? trazoPantalla(unico.href)} /></div>;
        }
        const plegable = g.titulo !== 'Inicio';
        const abierto = !plegable || conActivo || !plegados.includes(g.titulo);
        const id = `grupo-menu-${g.titulo.normalize('NFD').replace(/[^a-zA-Z]/g, '').toLowerCase()}`;
        return (
          <div key={g.titulo} className="grupo-lateral">
            {plegable ? (
              <button type="button" className="titulo-grupo boton-grupo" aria-expanded={abierto} aria-controls={id} onClick={(ev) => {
                alternar(g.titulo);
                // Al desplegar un módulo del final, sus pantallas quedan a la vista.
                const grupo = ev.currentTarget.parentElement;
                if (verde && !abierto) requestAnimationFrame(() => mostrarEnMenu(grupo));
              }} disabled={conActivo} title={conActivo ? 'Contiene la página actual' : undefined}>
                {g.icono && <Icono nombre={g.icono} trazo={trazoModulo(g.titulo)} />}
                <span title={g.titulo}>{tituloCorto(g.titulo)}</span>
                {!abierto && <span className="cuenta-grupo">{g.enlaces.length}</span>}
                <svg className="flecha-grupo" viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
                  <path d={abierto ? 'M6 9l6 6 6-6' : 'M9 6l6 6-6 6'} />
                </svg>
              </button>
            ) : (
              <span className="titulo-grupo">{g.titulo}</span>
            )}
            {abierto && (
              <div id={id} className="enlaces-grupo">
                {g.enlaces.map((e) => <EnlaceMenu key={e.href} e={e} activo={e.href === activo} hoy={hoy} trazo={trazoPantalla(e.href)} />)}
              </div>
            )}
          </div>
        );
      })}
    </nav>
  );
}

/** Evento con el que el botón de la cuenta (encabezado del celular) abre la hoja «Más» en la cuenta. */
const ABRIR_CUENTA = 'reynales:abrir-cuenta';

/** Encabezado del celular: logo, nombre de la sección y botón de la cuenta (abre la hoja «Más» en la cuenta). */
export function EncabezadoMovil({ permisos, iniciales }: { permisos: Permisos; iniciales: string }) {
  const ruta = usePathname();
  const enlaces = gruposPara(permisos).flatMap((g) => g.enlaces);
  const activo = activoDe(ruta, enlaces);
  const seccion = MENU_ANTERIOR ? null : ubicacionDe(ruta, gruposBuscador(permisos))?.entrada.texto;
  const titulo = seccion ?? enlaces.find((e) => e.href === activo)?.texto ?? '';
  return (
    <header className="encabezado-movil">
      <LogoEmpresa />
      {titulo && <span className="titulo-movil">{titulo}</span>}
      <button type="button" className="avatar boton-cuenta" aria-label="Cuenta y más opciones" onClick={() => window.dispatchEvent(new Event(ABRIR_CUENTA))}>
        {iniciales}
      </button>
    </header>
  );
}

/**
 * Barra inferior (celular): los cuatro accesos del perfil principal y «Más», que abre el resto del menú, agrupado, y la cuenta.
 * La hoja se comporta como ventana: fondo que la cierra, Escape, foco dentro y vuelta del foco a «Más».
 */
export function BarraInferior({ permisos, children }: { permisos: Permisos; children?: React.ReactNode }) {
  const ruta = usePathname();
  const [abierto, setAbierto] = useState(false);
  const hoja = useRef<HTMLDivElement>(null);
  const botonMas = useRef<HTMLButtonElement>(null);
  const enCuenta = useRef(false);
  const cerrar = useCallback(() => { setAbierto(false); botonMas.current?.focus(); }, []);
  useEffect(() => setAbierto(false), [ruta]);

  // Abrir desde el botón de la cuenta del encabezado.
  useEffect(() => {
    const abrirCuenta = () => { enCuenta.current = true; setAbierto(true); };
    window.addEventListener(ABRIR_CUENTA, abrirCuenta);
    return () => window.removeEventListener(ABRIR_CUENTA, abrirCuenta);
  }, []);

  // Mientras la hoja está abierta: foco dentro, Escape cierra y la página de atrás queda inerte.
  useEffect(() => {
    if (!abierto) return;
    const atras = Array.from(document.querySelectorAll<HTMLElement>('.panel-cuerpo, .encabezado-movil'));
    atras.forEach((el) => el.setAttribute('inert', ''));
    if (enCuenta.current) {
      // Desde el botón de la cuenta: se muestra la cuenta, con el foco en la hoja (no en «Salir», para no cerrar sesión con un Enter).
      hoja.current?.focus();
      hoja.current?.querySelector('.hoja-mas-cuenta')?.scrollIntoView({ block: 'nearest' });
    } else {
      hoja.current?.querySelector<HTMLElement>('a')?.focus();
    }
    enCuenta.current = false;
    const alTeclear = (e: KeyboardEvent) => { if (e.key === 'Escape') { e.preventDefault(); cerrar(); } };
    document.addEventListener('keydown', alTeclear);
    return () => {
      atras.forEach((el) => el.removeAttribute('inert'));
      document.removeEventListener('keydown', alTeclear);
    };
  }, [abierto, cerrar]);

  const grupos: Grupo[] = gruposPara(permisos);
  const activo = activoDe(ruta, grupos.flatMap((g) => g.enlaces));
  const fijos = barraPara(permisos);
  // La barra marca la pantalla precisa (p. ej. «Pagos» dentro del ERP); si no está en la barra, se marca «Más».
  const activoBarra = activoEnBarra(ruta, permisos, fijos);
  const gruposMas = grupos
    .map((g) => ({ ...g, enlaces: g.enlaces.filter((e) => !fijos.some((f) => mismoEnlace(f, e))) }))
    .filter((g) => g.enlaces.length > 0);
  const masActivo = !!activo && !activoBarra;
  return (
    <>
      {abierto && (
        <>
          <div className="hoja-mas-fondo" aria-hidden="true" onClick={cerrar} />
          <div className="hoja-mas" id="hoja-mas" role="dialog" aria-modal="true" aria-label="Más opciones" ref={hoja} tabIndex={-1}>
            <BotonBuscar className="buscar-hoja" antes={cerrar} />
            <nav aria-label="Más secciones" className="hoja-mas-grupos">
              {gruposMas.map((g) => (
                <div key={g.titulo} className="hoja-mas-grupo">
                  <span className="titulo-grupo">{g.titulo}</span>
                  <div className="hoja-mas-enlaces">
                    {g.enlaces.map((e) => <EnlaceMenu key={e.href} e={e} activo={e.href === activo} onClick={() => setAbierto(false)} />)}
                  </div>
                </div>
              ))}
            </nav>
            {children}
          </div>
        </>
      )}
      <nav aria-label="Menú principal" className="barra-inferior">
        {fijos.map((e) => {
          const esteActivo = e.href === activoBarra;
          return (
            <Link key={e.href} href={e.href} className={esteActivo ? 'activo' : undefined} aria-current={esteActivo ? 'page' : undefined} aria-label={e.corto ? e.texto : undefined}>
              <Icono nombre={e.icono} />
              <span>{e.corto ?? e.texto}</span>
            </Link>
          );
        })}
        <button type="button" ref={botonMas} className={abierto || masActivo ? 'activo' : undefined} aria-expanded={abierto} aria-controls="hoja-mas" aria-haspopup="dialog" onClick={() => (abierto ? cerrar() : setAbierto(true))}>
          <svg className="icono-menu" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" aria-hidden="true" focusable="false">
            <path d="M4 7h16M4 12h16M4 17h16" />
          </svg>
          <span>Más</span>
        </button>
      </nav>
    </>
  );
}
