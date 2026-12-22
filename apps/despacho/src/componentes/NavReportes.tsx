import Link from 'next/link';
import { puedeAbrir } from '@/lib/accesoPantallas';
import { consultarPermisos, misPermisos } from '@/lib/permisosServidor';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';

export type SeccionReportes = 'despachos' | 'adopcion' | 'resumen' | 'cartera' | 'operacion' | 'calidad' | 'tiempos' | 'documentos' | 'cumplimiento' | 'transportistas' | 'indicadores' | 'tendencia' | 'mes' | 'costos' | 'viajes' | 'estiba'
  | 'recepciones' | 'proveedores-planta' | 'calidad-planta' | 'tiempos-planta' | 'alarmas';

type GrupoReportes = 'panorama' | 'clientes' | 'operacion' | 'planta' | 'costos' | 'gerencia';
type Pestana = { id: SeccionReportes; href: string; texto: string };
type Grupo = { id: GrupoReportes; texto: string; icono: React.ReactNode; pestanas: Pestana[] };

const trazo = { viewBox: '0 0 24 24', width: 18, height: 18, fill: 'none', stroke: 'currentColor', strokeWidth: 1.8, strokeLinecap: 'round', strokeLinejoin: 'round', 'aria-hidden': true, focusable: false } as const;
export const ICONOS_REPORTES: Record<GrupoReportes | 'indicadores', React.ReactNode> = {
  panorama: <svg {...trazo}><path d="M21 12a9 9 0 1 1-9-9v9z" /><path d="M15 3.5A9 9 0 0 1 20.5 9H15z" /></svg>,
  clientes: <svg {...trazo}><rect x="3" y="7" width="18" height="13" rx="2" /><path d="M9 7V5a2 2 0 0 1 2-2h2a2 2 0 0 1 2 2v2M3 13h18" /></svg>,
  operacion: <svg {...trazo}><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></svg>,
  planta: <svg {...trazo}><path d="M3 21V10l6 4V10l6 4V4h6v17z" /><path d="M7 17h2M13 17h2M17 8h2" /></svg>,
  costos: <svg {...trazo}><path d="M12 2v20M17 6H9.5a3.5 3.5 0 0 0 0 7h5a3.5 3.5 0 0 1 0 7H6" /></svg>,
  gerencia: <svg {...trazo}><path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9" /><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0" /></svg>,
  indicadores: <svg {...trazo}><circle cx="12" cy="12" r="3" /><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z" /></svg>,
};

/** Grupos del Centro de reportes y sus pestañas, según lo que puede ver cada usuario. */
export function gruposReportes(esComercial: boolean, veCostos: boolean, vePlanta = false, vePendientes = false): Grupo[] {
  const grupos: Grupo[] = [
    { id: 'panorama', texto: 'Panorama', icono: ICONOS_REPORTES.panorama, pestanas: [
      // Versión 2.0 · 0.4: administración, logística y gerencia (los que ven costos).
      ...(veCostos ? [{ id: 'adopcion' as const, href: '/reportes/adopcion', texto: 'Adopción del piloto' }] : []),
      { id: 'resumen', href: '/reportes', texto: 'Resumen' },
      { id: 'mes', href: '/reportes/mes', texto: 'Reporte del mes' },
      { id: 'tendencia', href: '/reportes/tendencia', texto: 'Tendencia de 12 meses' },
    ] },
    { id: 'clientes', texto: 'Clientes', icono: ICONOS_REPORTES.clientes, pestanas: [
      { id: 'cartera', href: '/reportes/cartera', texto: 'Cartera' },
      { id: 'cumplimiento', href: '/cumplimiento', texto: 'Cumplimiento' },
      { id: 'documentos', href: '/reportes/documentos', texto: 'Documentos' },
    ] },
    { id: 'operacion', texto: 'Operación', icono: ICONOS_REPORTES.operacion, pestanas: [
      // Despachos de planta: todos los que ven reportes; el comercial, solo sus clientes (lo aplica la base).
      { id: 'despachos', href: '/reportes/despachos', texto: 'Despachos de planta' },
      { id: 'operacion', href: '/reportes/operacion', texto: 'Entregas' },
      ...(esComercial ? [] : [
        { id: 'transportistas' as const, href: '/reportes/transportistas', texto: 'Transportistas' },
        { id: 'calidad' as const, href: '/reportes/calidad', texto: 'Almacén' },
        { id: 'tiempos' as const, href: '/reportes/tiempos', texto: 'Tiempos y esperas' },
      ]),
    ] },
  ];
  // RR1–RR4 · Recepciones de planta: administración, gerencia, producción, almacén y logística.
  if (vePlanta) grupos.push({ id: 'planta', texto: 'Planta', icono: ICONOS_REPORTES.planta, pestanas: [
    { id: 'recepciones', href: '/reportes/recepciones', texto: 'Recepciones' },
    { id: 'proveedores-planta', href: '/reportes/recepciones/proveedores', texto: 'Proveedores' },
    { id: 'calidad-planta', href: '/reportes/recepciones/calidad', texto: 'Calidad y castigos' },
    { id: 'tiempos-planta', href: '/reportes/recepciones/tiempos', texto: 'Tiempos y control' },
  ] });
  if (veCostos) grupos.push({ id: 'costos', texto: 'Costos', icono: ICONOS_REPORTES.costos, pestanas: [
    { id: 'costos', href: '/reportes/costos', texto: 'Costo del flete' },
    { id: 'viajes', href: '/reportes/viajes', texto: 'Viajes y costos' },
    // Dinero de la estiba: solo gerencia y el administrador (el mismo permiso que el centro de alarmas).
    ...(vePendientes ? [{ id: 'estiba' as const, href: '/reportes/estiba', texto: 'Pagos de estiba' }] : []),
  ] });
  // Centro de alarmas E3: solo gerencia y administración.
  if (vePendientes) grupos.push({ id: 'gerencia', texto: 'Gerencia', icono: ICONOS_REPORTES.gerencia, pestanas: [
    { id: 'alarmas', href: '/reportes/alarmas', texto: 'Tiempo de respuesta' },
  ] });
  return grupos;
}

/**
 * Cabecera del Centro de reportes, igual en todas sus pantallas:
 * título con su contexto y botones, los grupos (Planta solo para quien ve recepciones) y las pestañas del grupo activo.
 * Al imprimir solo queda el título.
 */
export default async function NavReportes({ activa, esComercial = false, veCostos = false, vePlanta, vePendientes, titulo, descripcion, acciones, logo = false }: {
  activa: SeccionReportes; esComercial?: boolean; veCostos?: boolean; vePlanta?: boolean; vePendientes?: boolean;
  titulo?: React.ReactNode; descripcion?: React.ReactNode; acciones?: React.ReactNode; logo?: boolean;
}) {
  const permisos = vePlanta === undefined || vePendientes === undefined ? (await consultarPermisos()).data : null;
  const planta = vePlanta ?? permisos!.veReportesPlanta;
  const gerencia = vePendientes ?? permisos!.vePendientes;
  const { data: mios } = await misPermisos();
  const grupos = gruposReportes(esComercial, veCostos, planta, gerencia)
    .map((g) => ({ ...g, pestanas: g.pestanas.filter((p) => p.id === activa || puedeAbrir(p.href, mios)) })).filter((g) => g.pestanas.length > 0);
  const grupo = grupos.find((g) => g.pestanas.some((p) => p.id === activa));
  const pestana = grupo?.pestanas.find((p) => p.id === activa);
  const antetitulo = activa === 'resumen' ? 'Centro de reportes'
    : activa === 'indicadores' ? 'Centro de reportes · Indicadores y metas'
    : grupo && pestana ? `${grupo.texto} · ${pestana.texto}` : 'Centro de reportes';

  return (
    <header className="cabecera-reportes">
      {titulo !== undefined && (
        <div className="cabecera-reportes-titulo">
          <div className={logo ? 'reporte-mes-cabeza' : undefined}>
            {/* eslint-disable-next-line @next/next/no-img-element */}
            {logo && <LogoEmpresa className="reporte-mes-logo" />}
            <div>
              <p className="antetitulo-reportes no-imprimir">{antetitulo}</p>
              <h1>{titulo}</h1>
              {descripcion && <p className="descripcion-reportes">{descripcion}</p>}
            </div>
          </div>
          {acciones && <div className="acciones-reporte no-imprimir">{acciones}</div>}
        </div>
      )}
      <nav className="grupos-reportes no-imprimir" aria-label="Grupos de reportes">
        {grupos.map((g) => (
          <Link key={g.id} href={g.pestanas[0]!.href} className={g === grupo ? 'activo' : undefined} aria-current={g === grupo ? 'true' : undefined}>
            {g.icono}<span>{g.texto}</span>
          </Link>
        ))}
        <Link href="/reportes/indicadores" className={`enlace-indicadores${activa === 'indicadores' ? ' activo' : ''}`} aria-current={activa === 'indicadores' ? 'page' : undefined}>
          {ICONOS_REPORTES.indicadores}<span>Indicadores y metas</span>
        </Link>
      </nav>
      {grupo && (
        <nav className="pestanas-reportes no-imprimir" aria-label={`Reportes de ${grupo.texto}`}>
          {grupo.pestanas.map((p) => (
            <Link key={p.id} href={p.href} className={p.id === activa ? 'activa' : undefined} aria-current={p.id === activa ? 'page' : undefined}>
              {p.texto}
            </Link>
          ))}
        </nav>
      )}
    </header>
  );
}
