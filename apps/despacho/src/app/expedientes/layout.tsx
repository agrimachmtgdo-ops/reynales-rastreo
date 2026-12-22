import type { Metadata } from 'next';
import Link from 'next/link';
import { redirect } from 'next/navigation';
import MarcoPanel from '@/componentes/MarcoPanel';
import { consultarPermisosYModulos } from '@/lib/permisosServidor';
import { crearClienteServidor } from '@/lib/supabase/server';
import { empresaPublica } from '@/lib/empresa';
import { tituloPagina } from '@/lib/empresaDatos';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';
import { leerYo, seccionesDe } from '@/lib/gd/textos';
import '../(panel)/erp/erp.css';
import './expedientes.css';

export async function generateMetadata(): Promise<Metadata> {
  return { title: tituloPagina(await empresaPublica(), 'Expedientes') };
}

/**
 * Gestión documental · GD-02. Fuera del grupo (panel), como Portería y Turnos: quien solo lleva Comercio Exterior no ve el resto del
 * ERP y aquí entra con un marco propio, sin el menú general. Ocultar no es seguridad: cada dato lo decide la base.
 */
export default async function LayoutExpedientes({ children }: { children: React.ReactNode }) {
  const supabase = await crearClienteServidor();
  const { data } = await supabase.auth.getClaims();
  if (!data?.claims) redirect('/login');
  const [{ data: perfil }, { data: permisos }, { data: crudo }] = await Promise.all([
    supabase.from('usuarios').select('nombre, activo').eq('id', data.claims.sub).maybeSingle(),
    consultarPermisosYModulos(supabase),
    supabase.rpc('gd_yo'),
  ]);
  const yo = leerYo(crudo);
  const secciones = seccionesDe(yo);
  // Quien solo tiene Comercio Exterior no va a ningún otro lado: con el módulo apagado se le dice, en lugar de mandarlo de vuelta sin fin.
  if (!perfil?.activo || (secciones.length === 0 && !permisos.soloComex)) redirect('/');
  const cuerpo = <div className="erp"><div className="erp-contenido">{secciones.length ? children : <section className="erp-tarjeta"><h1>Expedientes</h1><p>La gestión documental está apagada en esta planta. La enciende el administrador.</p></section>}</div></div>;
  if (!permisos.soloComex) return <MarcoPanel nombre={perfil.nombre ?? ''} permisos={permisos}>{cuerpo}</MarcoPanel>;
  return (
    <div className="gd-marco">
      <a href="#contenido" className="saltar-contenido">Saltar al contenido</a>
      <header className="gd-cabecera">
        <LogoEmpresa className="logo-lateral" />
        <nav className="secciones-entrada" aria-label="Secciones">{secciones.map((s) => <Link key={s.href} href={s.href}>{s.texto}</Link>)}</nav>
        <span className="gd-persona">{perfil.nombre} · Comercio Exterior</span>
        <form action="/auth/salir" method="post"><button className="boton secundario boton-chico">Salir</button></form>
      </header>
      <main id="contenido" tabIndex={-1} className="gd-principal">{cuerpo}</main>
    </div>
  );
}
