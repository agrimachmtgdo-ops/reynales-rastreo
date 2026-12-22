import Navegacion, { BarraInferior, EncabezadoMovil } from '@/componentes/Navegacion';
import AvisoFormatoFecha from '@/componentes/AvisoFormatoFecha';
import InstalarApp from '@/componentes/InstalarApp';
import BuscadorPantallas, { BotonBuscar } from '@/componentes/BuscadorPantallas';
import { nombrePerfiles } from '@/lib/perfiles';
import type { Permisos } from '@/lib/perfiles';
import { LogoEmpresa } from '@/componentes/EmpresaContexto';

/** Iniciales para el círculo del usuario (máximo dos letras). */
function iniciales(nombre: string) {
  const partes = nombre.replace(/@.*/, '').split(/[\s._-]+/).filter(Boolean);
  return ((partes[0]?.[0] ?? '') + (partes[1]?.[0] ?? '')).toUpperCase() || '?';
}

/**
 * Marco del panel: menú lateral en la computadora, barra inferior en el celular.
 * Lo usan el panel y las pantallas de turnos de planta (la cuenta «planta» solo ve Turnos).
 */
export default function MarcoPanel({ nombre, permisos, arriba, children }: {
  nombre: string; permisos: Permisos;
  /** Arriba del contenido (p. ej. registros sin enviar). Se monta una sola vez. */
  arriba?: React.ReactNode;
  children: React.ReactNode;
}) {
  const salir = (
    <form action="/auth/salir" method="post">
      <button className="boton-salir" title="Cerrar sesión">
        <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
          <path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 17l-5-5 5-5M5 12h11" />
        </svg>
        <span>Salir</span>
      </button>
    </form>
  );
  const cuenta = (
    <div className="cuenta-usuario">
      <span className="avatar" aria-hidden="true">{iniciales(nombre)}</span>
      <span className="usuario-texto">
        <span className="usuario-nombre">{nombre}</span>
        <span className="usuario-perfil">{nombrePerfiles(permisos.perfiles)}</span>
      </span>
      {salir}
    </div>
  );

  return (
    <div className="panel-con-menu">
      {/* Primer elemento con Tab: salta el menú (hasta 25 enlaces) y va directo a la página. */}
      <a href="#contenido" className="saltar-contenido">Saltar al contenido</a>
      <aside className="barra-lateral">
        <LogoEmpresa className="logo-lateral" />
        <BotonBuscar />
        <Navegacion permisos={permisos} />
        <div className="pie-lateral">
          <InstalarApp />
          {cuenta}
        </div>
      </aside>
      <EncabezadoMovil permisos={permisos} iniciales={iniciales(nombre)} />
      <div className="panel-cuerpo">
        <main className="contenido" id="contenido" tabIndex={-1}>
          <AvisoFormatoFecha />
          {arriba}
          {children}
        </main>
      </div>
      <BarraInferior permisos={permisos}>
        <div className="hoja-mas-cuenta">
          <InstalarApp />
          {cuenta}
        </div>
      </BarraInferior>
      <BuscadorPantallas permisos={permisos} />
    </div>
  );
}
