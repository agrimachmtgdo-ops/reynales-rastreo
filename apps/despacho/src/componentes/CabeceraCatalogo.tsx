import Link from 'next/link';
import { puedeAbrir } from '@/lib/accesoPantallas';
import { misPermisos } from '@/lib/permisosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';

export type PestanaCatalogo = 'clientes' | 'transportistas' | 'conductores' | 'vehiculos' | 'ubicaciones' | 'productos' | 'rutas' | 'politica' | 'tarifas'
  | 'proveedores' | 'materias' | 'lineas' | 'equipos' | 'silos' | 'motivos' | 'turnos' | 'jefes' | 'personal' | 'alarmas' | 'cuentas';
type GrupoCatalogo = 'comercial' | 'transporte' | 'lugares' | 'planta' | 'gerencia';
type Pestana = { id: PestanaCatalogo; titulo: string; href: string };
type Grupo = { id: GrupoCatalogo; titulo: string; icono: React.ReactNode; pestanas: Pestana[] };

const trazo = { viewBox: '0 0 24 24', width: 18, height: 18, fill: 'none', stroke: 'currentColor', strokeWidth: 1.8, strokeLinecap: 'round', strokeLinejoin: 'round', 'aria-hidden': true, focusable: false } as const;

/** Grupos de Catálogos: lo comercial, el transporte, los lugares, la planta y gerencia (mismo diseño que Reportes). */
const GRUPOS: Grupo[] = [
  {
    id: 'comercial', titulo: 'Comercial',
    icono: <svg {...trazo}><rect x="3" y="7" width="18" height="13" rx="2" /><path d="M9 7V5a2 2 0 0 1 2-2h2a2 2 0 0 1 2 2v2M3 13h18" /></svg>,
    pestanas: [
      { id: 'clientes', titulo: 'Clientes', href: '/catalogos?pestana=clientes' },
      { id: 'productos', titulo: 'Productos', href: '/catalogos?pestana=productos' },
      { id: 'cuentas', titulo: 'Cuentas bancarias', href: '/catalogos/cuentas-bancarias' },
    ],
  },
  {
    id: 'transporte', titulo: 'Transporte',
    icono: <svg {...trazo}><path d="M3 7h11v9H3z" /><path d="M14 10h4l3 3v3h-7" /><circle cx="7" cy="17.5" r="1.8" /><circle cx="17" cy="17.5" r="1.8" /></svg>,
    pestanas: [
      { id: 'transportistas', titulo: 'Transportistas', href: '/catalogos?pestana=transportistas' },
      { id: 'conductores', titulo: 'Choferes', href: '/catalogos?pestana=conductores' },
      { id: 'vehiculos', titulo: 'Vehículos', href: '/catalogos?pestana=vehiculos' },
      { id: 'tarifas', titulo: 'Tarifas', href: '/catalogos/tarifas' },
      { id: 'politica', titulo: 'Política de rastreo', href: '/catalogos/politica' },
    ],
  },
  {
    id: 'lugares', titulo: 'Lugares',
    icono: <svg {...trazo}><path d="M12 21s7-6.2 7-12a7 7 0 0 0-14 0c0 5.8 7 12 7 12z" /><circle cx="12" cy="9" r="2.5" /></svg>,
    pestanas: [
      { id: 'ubicaciones', titulo: 'Ubicaciones', href: '/catalogos?pestana=ubicaciones' },
      { id: 'rutas', titulo: 'Rutas', href: '/catalogos/rutas' },
    ],
  },
  {
    id: 'planta', titulo: 'Planta',
    icono: <svg {...trazo}><path d="M3 21V10l5 3V10l5 3V6l8 4v11z" /><path d="M7 17h2M12 17h2M17 17h1" /></svg>,
    pestanas: [
      { id: 'proveedores', titulo: 'Proveedores', href: '/catalogos/planta?seccion=proveedores' },
      { id: 'materias', titulo: 'Materias primas', href: '/catalogos/planta/materias' },
      { id: 'lineas', titulo: 'Líneas y etapas', href: '/catalogos/planta?seccion=lineas' },
      { id: 'equipos', titulo: 'Equipos', href: '/catalogos/planta?seccion=equipos' },
      { id: 'silos', titulo: 'Silos', href: '/catalogos/planta?seccion=silos' },
      { id: 'motivos', titulo: 'Motivos', href: '/catalogos/planta?seccion=motivos' },
      { id: 'turnos', titulo: 'Turnos', href: '/catalogos/planta?seccion=turnos' },
      { id: 'jefes', titulo: 'Jefes de turno', href: '/catalogos/planta?seccion=jefes' },
      { id: 'personal', titulo: 'Personal', href: '/catalogos/personal' },
    ],
  },
  {
    id: 'gerencia', titulo: 'Gerencia',
    icono: <svg {...trazo}><path d="M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z" /><path d="M10 20.5a2 2 0 0 0 4 0" /></svg>,
    pestanas: [
      { id: 'alarmas', titulo: 'Alarmas', href: '/catalogos/alarmas' },
    ],
  },
];
export const PESTANAS_CATALOGO: Pestana[] = GRUPOS.flatMap((g) => g.pestanas);

/** Tabla de cada pestaña para el conteo (solo registros activos donde existe la columna). */
const TABLA: Partial<Record<PestanaCatalogo, { tabla: string; activos?: boolean; soloBancos?: boolean }>> = {
  clientes: { tabla: 'clientes' },
  productos: { tabla: 'productos', activos: true },
  // ERP · E1: cuentas_bancarias también guarda las cajas (Tesorería); aquí se cuentan solo los bancos.
  cuentas: { tabla: 'cuentas_bancarias', soloBancos: true },
  transportistas: { tabla: 'transportistas' },
  conductores: { tabla: 'conductores', activos: true },
  vehiculos: { tabla: 'vehiculos' },
  ubicaciones: { tabla: 'ubicaciones', activos: true },
  rutas: { tabla: 'rutas', activos: true },
  proveedores: { tabla: 'proveedores', activos: true },
  lineas: { tabla: 'lineas_planta', activos: true },
  equipos: { tabla: 'equipos_planta', activos: true },
  silos: { tabla: 'silos', activos: true },
  motivos: { tabla: 'motivos_planta', activos: true },
  turnos: { tabla: 'turnos_plantilla', activos: true },
  jefes: { tabla: 'jefes_turno', activos: true },
  personal: { tabla: 'trabajadores', activos: true },
};

/**
 * Cabecera común de Catálogos: título con su contexto y botones, los grupos y las
 * pestañas del grupo activo con cuántos registros tiene cada una.
 */
export default async function CabeceraCatalogo({ activa, titulo, descripcion, acciones, paso }: {
  activa: PestanaCatalogo; titulo: React.ReactNode; descripcion?: React.ReactNode; acciones?: React.ReactNode;
  /** Paso dentro de la pestaña (p. ej. «Editar»): se agrega a la ruta de arriba con un enlace a la lista. */
  paso?: string;
}) {
  const { data: permisos } = await misPermisos();
  const grupos = GRUPOS.map((g) => ({ ...g, pestanas: g.pestanas.filter((p) => p.id === activa || puedeAbrir(p.href, permisos)) })).filter((g) => g.pestanas.length > 0);
  const grupo = grupos.find((g) => g.pestanas.some((p) => p.id === activa))!;
  const supabase = await crearClienteServidor();
  const ids = Object.keys(TABLA) as PestanaCatalogo[];
  const resultados = await Promise.all(ids.map((id) => {
    const t = TABLA[id]!;
    const q = supabase.from(t.tabla).select('id', { count: 'exact', head: true });
    if (t.soloBancos) return q.eq('clase', 'banco');
    return t.activos ? q.eq('activo', true) : q;
  }));
  const conteo = new Map(ids.map((id, i) => [id, resultados[i]!.error ? null : resultados[i]!.count]));

  return (
    <header className="cabecera-reportes cabecera-catalogos">
      <div className="cabecera-reportes-titulo">
        <div>
          <p className="antetitulo-reportes">
            Catálogos · {grupo.titulo}
            {paso && (() => {
              const p = grupo.pestanas.find((x) => x.id === activa)!;
              return <> · <Link href={p.href}>{p.titulo}</Link><span aria-hidden="true"> › </span><span className="paso-catalogo">{paso}</span></>;
            })()}
          </p>
          <h1>{titulo}</h1>
          {descripcion && <p className="descripcion-reportes">{descripcion}</p>}
        </div>
        {acciones && <div className="acciones-reporte botones">{acciones}</div>}
      </div>
      <nav className="grupos-reportes" aria-label="Grupos de catálogos">
        {grupos.map((g) => (
          <Link key={g.id} href={g.pestanas[0]!.href} className={g === grupo ? 'activo' : undefined} aria-current={g === grupo ? 'true' : undefined}>
            {g.icono}<span>{g.titulo}</span>
            <small className="conteo-grupo" aria-hidden="true">{g.pestanas.length}</small>
          </Link>
        ))}
      </nav>
      <nav className="pestanas-reportes" aria-label={`Catálogos de ${grupo.titulo}`}>
        {grupo.pestanas.map((p) => {
          const n = conteo.get(p.id);
          return (
            <Link key={p.id} href={p.href} className={p.id === activa ? 'activa' : undefined} aria-current={p.id === activa ? 'page' : undefined}>
              {p.titulo}
              {n != null && <span className="conteo-pestana">{n.toLocaleString('es-BO')}</span>}
            </Link>
          );
        })}
      </nav>
    </header>
  );
}
