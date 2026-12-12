'use client';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';

/** Íconos de trazo (24×24), decorativos: el texto del enlace ya dice a dónde va. */
const ICONOS: Record<string, React.ReactNode> = {
  tablero: <><rect x="3" y="3" width="7" height="9" rx="1" /><rect x="14" y="3" width="7" height="5" rx="1" /><rect x="14" y="12" width="7" height="9" rx="1" /><rect x="3" y="16" width="7" height="5" rx="1" /></>,
  pedidos: <><path d="M9 3h6a1 1 0 0 1 1 1v1H8V4a1 1 0 0 1 1-1z" /><path d="M16 5h2a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1h2" /><path d="M9 12h6M9 16h4" /></>,
  programa: <><rect x="3" y="5" width="18" height="16" rx="2" /><path d="M16 3v4M8 3v4M3 10h18" /></>,
  bloqueos: <><path d="M3 10h18v5H3z" /><path d="M7 10l-3 5M12 10l-3 5M17 10l-3 5M21 10l-3 5" /><path d="M5 15v4M19 15v4" /></>,
  misiones: <><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></>,
  almacen: <><path d="M3 9l9-5 9 5v11H3z" /><path d="M7 20v-7h10v7M7 16h10" /></>,
  lotes: <><path d="M12 3l8 4-8 4-8-4z" /><path d="M4 12l8 4 8-4" /><path d="M4 17l8 4 8-4" /></>,
  recepciones: <><path d="M2 7h11v9H2z" /><path d="M13 10h4l3 3v3h-7" /><circle cx="6" cy="17.5" r="1.8" /><circle cx="16" cy="17.5" r="1.8" /><path d="M7.5 4v5M5.5 7l2 2 2-2" /></>,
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
  whatsapp: <><path d="M4.5 19.5l1.2-3.6A8 8 0 1 1 8.6 19z" /><path d="M9 9.5c0 2.5 2.5 5 5 5l1.2-1.2-1.8-.9-.8.6c-.9-.4-1.7-1.2-2.1-2.1l.6-.8-.9-1.8z" /></>,
  pendientes: <><path d="M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z" /><path d="M10 20.5a2 2 0 0 0 4 0" /></>,
  silos: <><path d="M6 8c0-2.2 2.7-4 6-4s6 1.8 6 4v12H6z" /><path d="M6 8h12M6 13h12M10 20v-4h4v4" /></>,
  mantenimiento: <><path d="M14.7 6.3a4 4 0 0 0-5.4 5.1L3.5 17.2a1.8 1.8 0 0 0 2.5 2.5l5.8-5.8a4 4 0 0 0 5.1-5.4l-2.6 2.6-2.3-.5-.5-2.3z" /></>,
  parte: <><path d="M7 3h7l5 5v13H7z" /><path d="M14 3v5h5M10 13h6M10 17h4" /><path d="M4 7v14h3" /></>,
  balance: <><path d="M12 4v16M8 20h8M5 7h14" /><path d="M5 7l-3 6a3 3 0 0 0 6 0zM19 7l-3 6a3 3 0 0 0 6 0z" /></>,
  usuarios: <><circle cx="9" cy="8" r="3.5" /><path d="M2.5 20c.8-3.5 3.4-5.5 6.5-5.5s5.7 2 6.5 5.5" /><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18.5 14.8c1.6.9 2.6 2.7 3 5.2" /></>,
};

/** corto: nombre para la barra inferior del celular, donde cada botón mide 1/5 del ancho. */
type Enlace = { href: string; texto: string; icono: keyof typeof ICONOS; corto?: string };
type Grupo = { titulo: string; enlaces: Enlace[] };
/** Grupos del menú lateral: operación diaria · carga en fábrica · análisis y configuración. */
const GRUPOS: Grupo[] = [
  {
    titulo: 'Operación',
    enlaces: [
      { href: '/', texto: 'Tablero', icono: 'tablero' },
      { href: '/pedidos', texto: 'Pedidos', icono: 'pedidos' },
      { href: '/programa', texto: 'Programa de envíos', icono: 'programa', corto: 'Programa' },
      { href: '/misiones', texto: 'Misiones', icono: 'misiones' },
      { href: '/misiones/bloqueos', texto: 'Bloqueos de ruta', icono: 'bloqueos' },
    ],
  },
  {
    titulo: 'Planta',
    enlaces: [
      { href: '/almacen', texto: 'Almacén', icono: 'almacen' },
      { href: '/lotes', texto: 'Lotes', icono: 'lotes' },
      { href: '/produccion', texto: 'Plan de producción', icono: 'produccion' },
      { href: '/produccion/recepciones', texto: 'Recepciones', icono: 'recepciones' },
      { href: '/produccion/turnos', texto: 'Turnos', icono: 'turnos' },
      { href: '/produccion/silos', texto: 'Conteo de silos', icono: 'silos' },
      { href: '/produccion/mantenimiento', texto: 'Mantenimiento', icono: 'mantenimiento' },
      { href: '/produccion/parte', texto: 'Parte diario', icono: 'parte' },
      { href: '/produccion/balance', texto: 'Balance oficial', icono: 'balance' },
    ],
  },
  {
    titulo: 'Gestión',
    enlaces: [
      { href: '/reportes', texto: 'Reportes', icono: 'reportes' },
      { href: '/catalogos', texto: 'Catálogos', icono: 'catalogos' },
    ],
  },
];
/** En el celular, la barra inferior muestra estos cuatro y «Más» para el resto. */
const EN_BARRA = ['/', '/pedidos', '/programa', '/misiones'];

/** Opciones según el perfil: «Precios» para quien ve precios (administrador, gerencia, comercial), «Tipo de cambio» para todos y «Usuarios» solo para el administrador. */
function gruposPara(esAdmin: boolean, vePrecios: boolean, soloPlanta = false, veBalance = true, vePendientes = false, veCobranzas = false): Grupo[] {
  // La cuenta «planta» (de las líneas) solo registra turnos.
  if (soloPlanta) return [{ titulo: 'Planta', enlaces: [{ href: '/planta', texto: 'Turnos', icono: 'turnos' }] }];
  // El parte diario es el balance del día: solo administrador, producción y gerencia (T1a).
  const grupos = veBalance ? GRUPOS : GRUPOS.map((g) => ({ ...g, enlaces: g.enlaces.filter((e) => e.href !== '/produccion/parte' && e.href !== '/produccion/balance' && e.href !== '/produccion/silos' && e.href !== '/produccion/mantenimiento') }));
  // WhatsApp comercial (W2b), Prospectos (W3a), Compradores del Perú (F1b) y Mis tareas (W3c): quien atiende clientes (administrador, gerencia, comercial).
  const conComercial = vePrecios ? [{ titulo: 'Comercial', enlaces: [
    { href: '/comercial/whatsapp', texto: 'WhatsApp', icono: 'whatsapp' } as Enlace,
    { href: '/comercial/prospectos', texto: 'Prospectos', icono: 'prospectos' } as Enlace,
    { href: '/comercial/compradores', texto: 'Compradores', icono: 'compradores' } as Enlace,
    { href: '/comercial/tareas', texto: 'Mis tareas', icono: 'tareas' } as Enlace,
  ] }, ...grupos] : grupos;
  const ultimo = conComercial.at(-1)!;
  const enlaces: Enlace[] = [
    ...(vePrecios ? [{ href: '/precios', texto: 'Precios', icono: 'precios' } as Enlace] : []),
    // Cobranzas C1b: administración, gerencia, tesorería y comercial.
    ...(veCobranzas ? [{ href: '/cobranzas', texto: 'Cobranzas', icono: 'cobranzas' } as Enlace] : []),
    { href: '/tipo-cambio', texto: 'Tipo de cambio', icono: 'tipoCambio' },
    ...ultimo.enlaces,
    ...(esAdmin ? [{ href: '/usuarios', texto: 'Usuarios', icono: 'usuarios' } as Enlace] : []),
  ];
  const todos = [...conComercial.slice(0, -1), { ...ultimo, enlaces }];
  // Centro de alarmas (E1): lo que requiere intervención de gerencia, arriba de todo.
  return vePendientes ? [{ titulo: 'Gerencia', enlaces: [{ href: '/pendientes', texto: 'Pendientes', icono: 'pendientes' } as Enlace] }, ...todos] : todos;
}

function esActivo(ruta: string, href: string) {
  // El registro de cada turno (/planta) es parte de Turnos.
  if ((href === '/produccion/turnos' || href === '/planta') && ruta.startsWith('/planta')) return true;
  // Cumplimiento es parte del Centro de reportes.
  if (href === '/produccion' && (ruta.startsWith('/produccion/recepciones') || ruta.startsWith('/produccion/materia-prima') || ruta.startsWith('/produccion/turnos') || ruta.startsWith('/produccion/parte') || ruta.startsWith('/produccion/balance') || ruta.startsWith('/produccion/silos') || ruta.startsWith('/produccion/mantenimiento'))) return false;
  // Materia prima se abre desde Recepciones.
  if (href === '/produccion/recepciones' && ruta.startsWith('/produccion/materia-prima')) return true;
  if (href === '/misiones' && ruta.startsWith('/misiones/bloqueos')) return false;
  return href === '/' ? ruta === '/' : ruta.startsWith(href) || (href === '/reportes' && ruta.startsWith('/cumplimiento'));
}

function Icono({ nombre }: { nombre: keyof typeof ICONOS }) {
  return (
    <svg className="icono-menu" viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      {ICONOS[nombre]}
    </svg>
  );
}

/** Menú lateral (computadora): marca la sección en la que está el usuario. */
export default function Navegacion({ esAdmin = false, vePrecios = false, soloPlanta = false, veBalance = true, vePendientes = false, veCobranzas = false }: { esAdmin?: boolean; vePrecios?: boolean; soloPlanta?: boolean; veBalance?: boolean; vePendientes?: boolean; veCobranzas?: boolean }) {
  const ruta = usePathname();
  return (
    <nav aria-label="Menú principal" className="menu-lateral">
      {gruposPara(esAdmin, vePrecios, soloPlanta, veBalance, vePendientes, veCobranzas).map((g) => (
        <div key={g.titulo} className="grupo-lateral">
          <span className="titulo-grupo">{g.titulo}</span>
          {g.enlaces.map((e) => {
            const activo = esActivo(ruta, e.href);
            return (
              <Link key={e.href} href={e.href} className={activo ? 'activo' : undefined} aria-current={activo ? 'page' : undefined}>
                <Icono nombre={e.icono} />
                <span>{e.texto}</span>
              </Link>
            );
          })}
        </div>
      ))}
    </nav>
  );
}

type PropsMenu = { esAdmin?: boolean; vePrecios?: boolean; soloPlanta?: boolean; veBalance?: boolean; vePendientes?: boolean; veCobranzas?: boolean };

/** Evento con el que el botón de la cuenta (encabezado del celular) abre la hoja «Más» en la cuenta. */
const ABRIR_CUENTA = 'reynales:abrir-cuenta';

/** Nombre de la sección actual: el enlace activo de ruta más larga. */
function tituloDe(ruta: string, enlaces: Enlace[]) {
  const activos = enlaces.filter((e) => esActivo(ruta, e.href)).sort((a, b) => b.href.length - a.href.length);
  return activos[0]?.texto ?? '';
}

/** Encabezado del celular: logo, nombre de la sección y botón de la cuenta (abre la hoja «Más» en la cuenta). */
export function EncabezadoMovil({ iniciales, ...menu }: PropsMenu & { iniciales: string }) {
  const ruta = usePathname();
  const p = menu;
  const titulo = tituloDe(ruta, gruposPara(!!p.esAdmin, !!p.vePrecios, p.soloPlanta, p.veBalance, p.vePendientes, p.veCobranzas).flatMap((g) => g.enlaces));
  return (
    <header className="encabezado-movil">
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/logo.png" alt="Industrias Reynales" />
      {titulo && <span className="titulo-movil">{titulo}</span>}
      <button type="button" className="avatar boton-cuenta" aria-label="Cuenta y más opciones" onClick={() => window.dispatchEvent(new Event(ABRIR_CUENTA))}>
        {iniciales}
      </button>
    </header>
  );
}

/**
 * Barra inferior (celular): cuatro secciones y «Más», que abre el resto del menú, agrupado, y la cuenta.
 * La hoja se comporta como ventana: fondo que la cierra, Escape, foco dentro y vuelta del foco a «Más».
 */
export function BarraInferior({ esAdmin = false, vePrecios = false, soloPlanta = false, veBalance = true, vePendientes = false, veCobranzas = false, children }: PropsMenu & { children?: React.ReactNode }) {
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

  const grupos = gruposPara(esAdmin, vePrecios, soloPlanta, veBalance, vePendientes, veCobranzas);
  const todos = grupos.flatMap((g) => g.enlaces);
  const enBarra = soloPlanta ? ['/planta'] : EN_BARRA;
  const fijos = todos.filter((e) => enBarra.includes(e.href));
  const gruposMas = grupos
    .map((g) => ({ ...g, enlaces: g.enlaces.filter((e) => !enBarra.includes(e.href)) }))
    .filter((g) => g.enlaces.length > 0);
  const masActivo = gruposMas.some((g) => g.enlaces.some((e) => esActivo(ruta, e.href)));
  return (
    <>
      {abierto && (
        <>
          <div className="hoja-mas-fondo" aria-hidden="true" onClick={cerrar} />
          <div className="hoja-mas" id="hoja-mas" role="dialog" aria-modal="true" aria-label="Más opciones" ref={hoja} tabIndex={-1}>
            <nav aria-label="Más secciones" className="hoja-mas-grupos">
              {gruposMas.map((g) => (
                <div key={g.titulo} className="hoja-mas-grupo">
                  <span className="titulo-grupo">{g.titulo}</span>
                  <div className="hoja-mas-enlaces">
                    {g.enlaces.map((e) => {
                      const activo = esActivo(ruta, e.href);
                      return (
                        <Link key={e.href} href={e.href} className={activo ? 'activo' : undefined} aria-current={activo ? 'page' : undefined} onClick={() => setAbierto(false)}>
                          <Icono nombre={e.icono} />
                          <span>{e.texto}</span>
                        </Link>
                      );
                    })}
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
          const activo = esActivo(ruta, e.href);
          return (
            <Link key={e.href} href={e.href} className={activo ? 'activo' : undefined} aria-current={activo ? 'page' : undefined} aria-label={e.corto ? e.texto : undefined}>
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
