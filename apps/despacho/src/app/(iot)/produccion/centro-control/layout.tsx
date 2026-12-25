import Link from 'next/link';
import { redirect } from 'next/navigation';
import { IBM_Plex_Sans } from 'next/font/google';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { empresaPublica } from '@/lib/empresa';
import EnVivoExtrusoras from './EnVivoExtrusoras';
import MenuMas from './MenuMas';
import { leerCentro } from './leer';
import { ConexionCabecera, CuentaAlarmas, EnlaceIot, FechaHora, FranjaAlarmas, RelojIot } from './Vivo';
import { ESTADO_DISPOSITIVO, type EstadoDispositivo } from '@/lib/dispositivos';
import { conLateralVerde } from '@/lib/menuLateral';
import { MENU_ANTERIOR } from '@/lib/menu';
import './iot.css';
import '@/componentes/temaYacuiba.css';

const plex = IBM_Plex_Sans({ subsets: ['latin'], weight: ['400', '500', '600', '700'], variable: '--fuente-iot' });

export const dynamic = 'force-dynamic';

const BASE = '/produccion/centro-control';

/** Íconos de línea del diseño aprobado. */
function Icono({ d }: { d: string }) {
  return (
    <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinejoin="round" strokeLinecap="round" aria-hidden="true">
      <path d={d} />
    </svg>
  );
}
const IC = {
  planta: 'M3 10 12 3l9 7v10H3ZM9 20v-6h6v6',
  extrusora: 'M3 9h13v8H3ZM16 11h5v4h-5M6 9V5h5l1 4',
  tendencias: 'M3 17 9 11l4 4 8-8M15 7h6v6',
  alarmas: 'M12 3 22 20H2ZM12 10v4M12 17v.5',
  turno: 'M5 4h14v17H5ZM9 4V2h6v2M9 10h6M9 14h6',
  datos: 'M3 4h18v16H3ZM3 9h18M9 9v11',
  dispositivos: 'M7 3h10v18H7ZM11 18h2',
  volver: 'M15 18l-6-6 6-6',
  mas: 'M5 12h.5M12 12h.5M19 12h.5',
};

/**
 * Centro de control con pantalla propia (diseño aprobado el 16-dic-2026, lienzo versión 1797390933-a4c9): cabecera
 * azul oscuro, barra lateral con las pantallas y «Volver al ERP», franja de alarmas y, en el celular, barra inferior.
 * Mismo acceso que antes: quien ve el balance de planta u opera la planta. Solo lectura: no controla los motores.
 */
export default async function LayoutCentroControl({ children }: { children: React.ReactNode }) {
  const supabase = await crearClienteServidor();
  const { data: sesion } = await supabase.auth.getClaims();
  const user = sesion?.claims;
  if (!user) redirect('/login');
  const [{ data: permisos }, { data: perfil }, centro, empresa, { data: servicio }, { data: sede }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('usuarios').select('nombre, activo').eq('id', user.sub).maybeSingle(),
    leerCentro(),
    empresaPublica(),
    supabase.from('iot_devices').select('codigo, estado').eq('activo', true).order('codigo'),
    supabase.from('empresa').select('ciudad').maybeSingle(),
  ]);
  const verde = !MENU_ANTERIOR && conLateralVerde((sede as { ciudad: string | null } | null)?.ciudad);
  const sinServicio = ((servicio ?? []) as { codigo: string; estado: EstadoDispositivo }[]).filter((d) => d.estado !== 'operativo_validado');
  const veDispositivos = permisos.esAdmin || permisos.perfiles.includes('gerencia');
  if (!perfil?.activo || !(permisos.veBalance || permisos.operaPlanta)) redirect('/produccion/turnos');

  const filas = centro.extrusoras.flatMap((e) => (e.fila ? [e.fila] : []));
  const avisos = centro.extrusoras.map((e) => ({ nombre: e.nombre, fila: e.fila }));
  const ext = centro.extrusoras.slice(0, 2);

  return (
    <RelojIot leidoMs={centro.leidoMs}>
      <div className={`iot ${plex.variable}${verde ? ' ry-tema' : ''}`}>
        <header className="iot-cabecera">
          <Link href="/produccion/turnos" className="iot-volver-movil" aria-label="Volver al ERP">‹ ERP</Link>
          <div className="iot-marca">INDREY <span>IoT</span></div>
          <div className="iot-raya" aria-hidden="true" />
          <div className="iot-titulo">Centro de Monitoreo Industrial</div>
          <div className="iot-erp">
            <div className="iot-erp-nombre">ERP {empresa.nombre_corto}</div>
            <ConexionCabecera filas={filas} leidoMs={centro.leidoMs} />
          </div>
          <EnVivoExtrusoras />
          <div className="iot-usuario">{perfil.nombre ?? user.email ?? ''}</div>
        </header>
        <div className="iot-cuerpo">
          <aside className="iot-lateral">
            <div className="iot-empresa">
              <div className="iot-empresa-nombre">{empresa.nombre_corto}</div>
              <div className="iot-empresa-sub">Planta · ERP integrado</div>
            </div>
            <Link href="/produccion/turnos" className="iot-volver"><Icono d={IC.volver} />Volver al ERP</Link>
            <nav className="iot-nav" aria-label="Pantallas del Centro de control">
              <EnlaceIot href={BASE} exacto><Icono d={IC.planta} />Planta</EnlaceIot>
              {ext.map((e) => (
                <EnlaceIot key={e.equipo_id} href={`${BASE}/extrusora/${e.n}`}><Icono d={IC.extrusora} />Extrusora {e.n}</EnlaceIot>
              ))}
              <EnlaceIot href={`${BASE}/tendencias`}><Icono d={IC.tendencias} />Tendencias<span className="iot-tag">E2</span></EnlaceIot>
              <EnlaceIot href={`${BASE}/alarmas`}><Icono d={IC.alarmas} />Alarmas y paradas<CuentaAlarmas filas={avisos} leidoMs={centro.leidoMs} /></EnlaceIot>
              <EnlaceIot href={`${BASE}/turno`}><Icono d={IC.turno} />Turno e indicadores<span className="iot-tag">E4</span></EnlaceIot>
              <EnlaceIot href={`${BASE}/datos`}><Icono d={IC.datos} />Datos y entregas</EnlaceIot>
              {veDispositivos && <Link href={`${BASE}/dispositivos`}><Icono d={IC.dispositivos} />Dispositivos</Link>}
            </nav>
            <div className="iot-lateral-pie">
              <FechaHora /><br />Solo lectura: no controla los motores
            </div>
          </aside>
          <div className="iot-contenido">
            <FranjaAlarmas filas={avisos} leidoMs={centro.leidoMs} />
            {sinServicio.length > 0 && (
              <div className="iot-pruebas" role="status"><strong>Lecturas de prueba.</strong> {sinServicio.map((d) => `${d.codigo}: ${ESTADO_DISPOSITIVO[d.estado].texto.toLowerCase()}`).join(' · ')}. No son horas, paradas ni producción de las extrusoras.</div>
            )}
            {centro.error && <div className="iot-error">No se pudo leer el estado de las extrusoras: {centro.error}</div>}
            <main className="iot-main">{children}</main>
          </div>
        </div>
        <nav className="iot-inferior" aria-label="Pantallas">
          <EnlaceIot href={BASE} exacto><Icono d={IC.planta} />Planta</EnlaceIot>
          {ext.map((e) => (
            <EnlaceIot key={e.equipo_id} href={`${BASE}/extrusora/${e.n}`}><Icono d={IC.extrusora} />Ext. {e.n}</EnlaceIot>
          ))}
          <EnlaceIot href={`${BASE}/alarmas`}><Icono d={IC.alarmas} />Alarmas<CuentaAlarmas filas={avisos} leidoMs={centro.leidoMs} /></EnlaceIot>
          <MenuMas icono={<Icono d={IC.mas} />}>
            <EnlaceIot href={`${BASE}/tendencias`}><Icono d={IC.tendencias} />Tendencias</EnlaceIot>
            <EnlaceIot href={`${BASE}/turno`}><Icono d={IC.turno} />Turno e indicadores</EnlaceIot>
            <EnlaceIot href={`${BASE}/datos`}><Icono d={IC.datos} />Datos y entregas</EnlaceIot>
            {veDispositivos && <Link href={`${BASE}/dispositivos`}><Icono d={IC.dispositivos} />Dispositivos</Link>}
            <Link href="/produccion/turnos"><Icono d={IC.volver} />Volver al ERP</Link>
          </MenuMas>
        </nav>
      </div>
    </RelojIot>
  );
}
