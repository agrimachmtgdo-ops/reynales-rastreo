import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioCatalogo from '@/componentes/FormularioCatalogo';
import { Req } from '@/componentes/Obligatorio';
import { formatoHora } from '@/lib/tipos';
import { nombrePerfiles, PERFILES } from '@/lib/perfiles';
import { consultarPermisos } from '@/lib/permisosServidor';
import { obtenerEnlaceApp, obtenerEnlaceAppIos } from '@/lib/enlaceApp';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fijarEnlaceApp, fijarEnlaceAppIos, guardarPersonal, reasignarCartera, registrarPersonal } from './acciones';
import { DOMINIO_CARNET, mostrarCuenta } from '@/lib/ingresoCarnet';

export const dynamic = 'force-dynamic';

interface Persona {
  id: string; nombre: string; correo: string | null; perfil: string; perfiles: string[] | null; activo: boolean;
  creado_en: string; ultimo_ingreso: string | null; clientes_asignados: number;
}

/** Casillas para marcar uno o más perfiles. */
function CasillasPerfiles({ marcados }: { marcados?: string[] }) {
  return (
    <fieldset className="grupo-campos casillas-perfiles">
      <legend>Perfiles <Req /></legend>
      <span className="ayuda-campo">Marque uno o más. Los permisos se suman. La tableta de planta, Portería y Comercio Exterior van solos.</span>
      {PERFILES.map((p) => (
        <label key={p.id} className="casilla">
          <input type="checkbox" name="perfiles" value={p.id} defaultChecked={marcados?.includes(p.id)} /> {p.nombre}
        </label>
      ))}
    </fieldset>
  );
}

/** Perfiles de una fila (la lista nueva o, si la base aún no la tiene, el perfil único). */
const perfilesDe = (p: Persona) => p.perfiles ?? (p.perfil ? [p.perfil] : []);

/** Usuarios del panel y su perfil. Solo el administrador entra aquí. */
export default async function PaginaUsuarios({ searchParams }: { searchParams: Promise<{ editar?: string }> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.esAdmin) {
    return <><AvisoLectura /><div className="tarjeta"><h1>Usuarios</h1><p>Solo un administrador puede ver y cambiar los usuarios.</p></div></>;
  }
  const [{ data, error }, app, appIos] = await Promise.all([supabase.rpc('listar_personal'), obtenerEnlaceApp(), obtenerEnlaceAppIos()]);
  const personas = (data ?? []) as Persona[];
  const editando = sp.editar ? personas.find((p) => p.id === sp.editar) : undefined;
  const otrosComerciales = personas.filter((p) => p.activo && perfilesDe(p).includes('comercial') && p.id !== editando?.id);

  return (
    <>
      <AvisoLectura />
      <h1>Usuarios</h1>
      <section className="tarjeta">
        <h2>Perfiles</h2>
        <dl className="perfiles">
          {PERFILES.map((p) => <div key={p.id}><dt>{p.nombre}</dt><dd>{p.descripcion}</dd></div>)}
        </dl>
        <p className="ayuda">Una persona puede tener varios perfiles; puede hacer todo lo que permite cada uno. Un comercial que además es logística, gerencia o administrador ve todos los clientes en los reportes.</p>
        <p className="ayuda">Los operadores de transbordo se habilitan en Catálogos → Transportistas.</p>
      </section>

      {editando && (
        <section className="tarjeta" id="editar">
          <h2>Editar a {editando.nombre}</h2>
          <FormularioCatalogo accion={guardarPersonal.bind(null, editando.id)} boton="Guardar cambios" cancelar="/usuarios">
            <label>Nombre <Req /><input name="nombre" required defaultValue={editando.nombre} /></label>
            <CasillasPerfiles marcados={perfilesDe(editando)} />
            <label className="casilla"><input type="checkbox" name="activo" defaultChecked={editando.activo} /> Activo (puede entrar al panel)</label>
          </FormularioCatalogo>
          {editando.clientes_asignados > 0 && (
            <div className="reasignar-cartera" id="reasignar-cartera">
              <h3>Reasignar cartera</h3>
              <p className="ayuda">Tiene {editando.clientes_asignados === 1 ? '1 cliente asignado' : `${editando.clientes_asignados} clientes asignados`}. Antes de quitarle el perfil comercial o desactivarla, pase sus clientes a otro comercial: sus pedidos abiertos van con ellos.</p>
              {otrosComerciales.length > 0 ? (
                <FormularioAccion accion={reasignarCartera.bind(null, editando.id)} boton="Reasignar cartera"
                  confirmar={`¿Pasar los clientes de ${editando.nombre} al comercial elegido?`}>
                  <label>Pasar sus clientes a <Req />
                    <select name="a" required defaultValue=""><option value="" disabled>Elija un comercial…</option>
                      {otrosComerciales.map((c) => <option key={c.id} value={c.id}>{c.nombre}</option>)}
                    </select>
                  </label>
                </FormularioAccion>
              ) : (
                <p className="ayuda">No hay otro comercial activo. Dé el perfil comercial a otra persona primero.</p>
              )}
            </div>
          )}
        </section>
      )}

      <section className="tarjeta">
        <h2>Personal de la fábrica</h2>
        <details className="agregar">
          <summary>+ Agregar usuario</summary>
          <ol className="ayuda">
            <li>En Supabase, Authentication → Users → Add user: escriba su correo y una contraseña, y marque «Auto Confirm User». Personal de planta sin correo (jefes de turno): en el correo escriba <code>carnet@{DOMINIO_CARNET}</code>, por ejemplo <code>10308711@{DOMINIO_CARNET}</code>.</li>
            <li>Complete aquí el mismo correo (o solo el número de carnet), su nombre y sus perfiles (uno o más).</li>
            <li>Envíele el enlace del panel, su correo o carnet y su contraseña.</li>
          </ol>
          <FormularioCatalogo accion={registrarPersonal} boton="Agregar usuario">
            <label>Correo o carnet de la cuenta <Req /><input name="correo" required autoComplete="off" autoCapitalize="none" spellCheck={false} /></label>
            <label>Nombre <Req /><input name="nombre" required /></label>
            <CasillasPerfiles />
          </FormularioCatalogo>
        </details>
        {error && <div className="mensaje-error">No se pudo cargar la lista: {detalleError(error)}</div>}
        <div className="tabla-desplazable"><table>
          <thead><tr><th>Nombre</th><th>Correo o carnet</th><th>Perfiles</th><th>Estado</th><th>Último ingreso</th><th>Clientes</th><th></th></tr></thead>
          <tbody>{personas.map((p) => (
            <tr key={p.id} className={p.activo ? undefined : 'inactivo'}>
              <td>{p.nombre}</td>
              <td>{mostrarCuenta(p.correo)}</td>
              <td>{p.activo ? nombrePerfiles(perfilesDe(p)) : '—'}</td>
              <td>{p.activo ? 'Activo' : 'Pendiente o inactivo'}</td>
              <td>{p.ultimo_ingreso ? formatoHora(p.ultimo_ingreso) : 'Nunca'}</td>
              <td>{p.clientes_asignados > 0 ? p.clientes_asignados : ''}</td>
              <td className="acciones"><Link href={`/usuarios?editar=${p.id}#editar`}>Editar</Link></td>
            </tr>
          ))}</tbody>
        </table></div>
        <p className="ayuda">Una cuenta que alguien creó por su cuenta aparece como «Pendiente o inactivo» hasta que usted le dé uno o más perfiles y la active.</p>
      </section>

      <section className="tarjeta" id="app-choferes">
        <h2>App de choferes</h2>
        <p className="ayuda">
          Los choferes instalan la app desde <Link href="/instalar" target="_blank">la página de instalación</Link>, que va en el mensaje de cada invitación.
          Después de cada compilación nueva en Expo, copie aquí el enlace de descarga de la APK (botón «Install» o «Download» de la compilación).
        </p>
        <FormularioCatalogo accion={fijarEnlaceApp} boton="Guardar enlace">
          <label>Enlace de descarga de la APK
            <input name="enlace" type="url" inputMode="url" defaultValue={app.enlace ?? ''} placeholder="https://expo.dev/artifacts/eas/….apk" autoComplete="off" />
          </label>
        </FormularioCatalogo>
        {app.actualizadoEn && <p className="ayuda">Último cambio: {formatoHora(app.actualizadoEn)}.</p>}

        <h3>iPhone</h3>
        <p className="ayuda">
          En iPhone la app se instala solo en los teléfonos registrados: primero registre el iPhone del chofer y vuelva a compilar.
          Luego copie aquí el enlace de la compilación para iPhone (página de la compilación en Expo). La página de instalación lo muestra solo a quien entra desde un iPhone.
        </p>
        <FormularioCatalogo accion={fijarEnlaceAppIos} boton="Guardar enlace de iPhone">
          <label>Enlace de instalación para iPhone
            <input name="enlace" type="url" inputMode="url" defaultValue={appIos.enlace ?? ''} placeholder="https://expo.dev/accounts/…/builds/…" autoComplete="off" />
          </label>
        </FormularioCatalogo>
        {appIos.actualizadoEn && <p className="ayuda">Último cambio: {formatoHora(appIos.actualizadoEn)}.</p>}
      </section>
    </>
  );
}
