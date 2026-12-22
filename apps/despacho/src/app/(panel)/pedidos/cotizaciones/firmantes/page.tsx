import { mensajeLectura } from '@/lib/errores';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import PadFirma from '@/componentes/PadFirma';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { NombreEmpresa } from '@/componentes/EmpresaContexto';
import { guardarFirmante, guardarImagenFirma, guardarPinFirmante, guardarReglasContrato, quitarPinFirmante } from '../acciones';

export const dynamic = 'force-dynamic';

interface Firmante { id: string; rol: 'titular' | 'suplente'; usuario_id: string; nombre: string; cargo: string; activo: boolean; tiene_firma: boolean; tiene_pin: boolean; pin_seis?: boolean }
interface Reglas { firma_automatica: boolean; recordatorio_horas: number; original_papel: boolean }

const ROLES = [
  { rol: 'titular' as const, titulo: 'Titular', ayuda: 'Representante legal de la empresa. Su firma sale sola en las proformas a precio de lista o mayor.' },
  { rol: 'suplente' as const, titulo: 'Suplente', ayuda: 'Firma cuando el titular no está. Debe tener poder vigente para firmar contratos.' },
];

/** W5a · Firmantes de la empresa (titular y suplente), su firma y su PIN, y las reglas de firma del contrato. */
export default async function PaginaFirmantes() {
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: lista, error }, { data: reglas }, { data: usuario }, { data: exp }] = await Promise.all([
    consultarPermisos(supabase),
    // E13: «*» trae pin_seis cuando la migración está aplicada (la tabla no guarda secretos).
    supabase.from('firmantes_empresa').select('*'),
    supabase.from('contrato_reglas').select('firma_automatica, recordatorio_horas, original_papel').maybeSingle(),
    supabase.auth.getUser(),
    supabase.rpc('config_comercial', { p_clave: 'exportador' }),
  ]);
  if (error) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Firmantes de <NombreEmpresa /></h1><div className="mensaje-error">{mensajeLectura('esta información', error)}</div></section></>;
  }
  const admin = permisos.esAdmin;
  const firmantes = (lista ?? []) as Firmante[];
  const yo = usuario?.user?.id ?? null;
  if (!admin && !permisos.autorizaPrecios && !firmantes.some((f) => f.usuario_id === yo)) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Firmantes de <NombreEmpresa /></h1><p>Solo el administrador, gerencia y los firmantes ven esta página.</p><Link href="/pedidos/cotizaciones">Volver</Link></section></>;
  }
  const { data: usuarios } = admin
    ? await supabase.from('usuarios').select('id, nombre, perfiles').eq('activo', true).order('nombre')
    : { data: [] };
  const opciones = ((usuarios ?? []) as { id: string; nombre: string | null; perfiles: string[] | null }[])
    .filter((u) => (u.perfiles ?? []).some((p) => ['administrador', 'gerencia', 'comercial'].includes(p)));
  const e = (exp ?? {}) as Record<string, string>;
  const r = (reglas ?? { firma_automatica: true, recordatorio_horas: 48, original_papel: false }) as Reglas;
  const vistas = await Promise.all(firmantes.map(async (f) => {
    if (!f.tiene_firma || !(admin || f.usuario_id === yo)) return [f.id, null] as const;
    const { data } = await supabase.rpc('ver_firma_firmante', { p_firmante: f.id });
    return [f.id, typeof data === 'string' ? data.replace(/\s+/g, '') : null] as const;
  }));
  const vista = new Map(vistas);

  return (
    <>
    <AvisoLectura />
    <div className="pagina-config-comercial pagina-firmantes">
      <div className="cabecera-pagina">
        <div>
          <p className="migas"><Link href="/pedidos">Pedidos</Link> › <Link href="/pedidos/cotizaciones">Cotizaciones</Link> › <Link href="/pedidos/cotizaciones/configuracion">Configuración</Link></p>
          <h1>Firmantes de <NombreEmpresa /></h1>
          <p className="ayuda">Quién firma los contratos en nombre de la empresa. Solo el administrador define quiénes son; cada firmante pone su propio PIN.</p>
        </div>
      </div>

      <div className="rejilla-firmantes">
        {ROLES.map(({ rol, titulo, ayuda }) => {
          const f = firmantes.find((x) => x.rol === rol) ?? null;
          const esYo = !!f && f.usuario_id === yo;
          const png = f ? vista.get(f.id) : null;
          return (
            <section key={rol} className="tarjeta tarjeta-firmante">
              <div className="cabecera-comercial">
                <h2>{titulo}</h2>
                <span className={`etiqueta ${f?.activo && f.tiene_firma && f.tiene_pin && f.pin_seis !== false ? 'contrato-firmado' : 'contrato-espera'}`}>
                  {!f ? 'Sin cargar' : !f.activo ? 'Inactivo' : f.tiene_firma && f.tiene_pin && f.pin_seis === false ? 'Falta cambiar el PIN a 6 números' : f.tiene_firma && f.tiene_pin ? 'Listo para firmar' : `Falta ${[!f.tiene_firma && 'la firma', !f.tiene_pin && 'el PIN'].filter(Boolean).join(' y ')}`}
                </span>
              </div>
              <p className="ayuda">{ayuda}</p>
              {f && <p><strong>{f.nombre}</strong> · {f.cargo}{esYo ? ' · (usted)' : ''}</p>}

              {admin && (
                <details className="ayuda-plegable" open={!f}>
                  <summary>{f ? 'Cambiar persona o cargo' : `Definir ${titulo.toLowerCase()}`}</summary>
                  <FormularioAccion accion={guardarFirmante.bind(null, rol)} boton="Guardar">
                    <label>Usuario del panel<Req />
                      <select name="usuario" required defaultValue={f?.usuario_id ?? ''}>
                        <option value="">Elija…</option>
                        {opciones.map((u) => <option key={u.id} value={u.id}>{u.nombre ?? 'Sin nombre'}</option>)}
                      </select>
                      <span className="ayuda-campo">Es quien firma con su PIN desde su propia sesión. Si cambia la persona, la firma y el PIN empiezan de nuevo.</span>
                    </label>
                    <div className="rejilla rejilla-2">
                      <label>Nombre completo<Req /><input name="nombre" required minLength={3} maxLength={120} defaultValue={f?.nombre ?? (rol === 'titular' ? e.firmante ?? '' : '')} /></label>
                      <label>Cargo<Req /><input name="cargo" required minLength={3} maxLength={120} defaultValue={f?.cargo ?? (rol === 'titular' ? e.cargo ?? 'Representante Legal' : 'Apoderado')} /></label>
                    </div>
                    {f && (
                      <label className="opcion-radio"><input type="checkbox" name="activo" value="no" defaultChecked={!f.activo} /> Dejar inactivo (no firma)</label>
                    )}
                  </FormularioAccion>
                </details>
              )}

              {f && (admin || esYo) && (
                <div className="bloque-firma">
                  <h3>Firma</h3>
                  {png
                    // eslint-disable-next-line @next/next/no-img-element
                    ? <img className="vista-firma" src={`data:image/png;base64,${png}`} alt={`Firma de ${f.nombre}`} />
                    : <p className="ayuda">Todavía no tiene firma cargada.</p>}
                  <p className="ayuda">Dibújela con el dedo o el mouse, o suba un PNG con fondo blanco. La imagen es privada: solo se usa dentro del contrato.</p>
                  <PadFirma guardar={guardarImagenFirma.bind(null, f.id)} tieneFirma={f.tiene_firma} />
                </div>
              )}

              {f && esYo && (
                <div className="bloque-firma">
                  <h3>Mi PIN</h3>
                  <FormularioAccion accion={guardarPinFirmante} boton={f.tiene_pin ? 'Cambiar PIN' : 'Guardar PIN'}>
                    <div className="rejilla rejilla-3">
                      {f.tiene_pin && <label>PIN actual<Req /><input name="actual" type="password" inputMode="numeric" pattern="[0-9]{4}|[0-9]{6}" maxLength={6} required autoComplete="off" /></label>}
                      <label>PIN nuevo<Req /><input name="nuevo" type="password" inputMode="numeric" pattern="[0-9]{6}" minLength={6} maxLength={6} required autoComplete="off" /></label>
                      <label>Repetir<Req /><input name="repetir" type="password" inputMode="numeric" pattern="[0-9]{6}" minLength={6} maxLength={6} required autoComplete="off" /></label>
                    </div>
                    <span className="ayuda-campo">6 números, que solo usted conozca. No use 123456 ni números repetidos.{f.tiene_pin && f.pin_seis === false ? ' Su PIN actual es de 4 números: escríbalo como «PIN actual» y ponga uno de 6.' : ''} Tras 3 errores se bloquea 15 minutos; si se repite, 1 hora y después 24 horas.</span>
                  </FormularioAccion>
                </div>
              )}
              {f && admin && !esYo && f.tiene_pin && (
                <FormularioAccion accion={quitarPinFirmante.bind(null, f.id)} boton="Borrar su PIN (si lo olvidó)" claseBoton="boton secundario boton-chico"
                  confirmar={`${f.nombre} tendrá que definir un PIN nuevo antes de firmar. ¿Continuar?`}>{null}</FormularioAccion>
              )}
              {f && !admin && !esYo && <p className="ayuda">La firma y el PIN los maneja cada firmante.</p>}
            </section>
          );
        })}
      </div>

      <section className="tarjeta">
        <h2>Reglas de firma</h2>
        <FormularioAccion accion={guardarReglasContrato} boton="Guardar reglas">
          <fieldset disabled={!admin}>
            <label className="opcion-radio"><input type="checkbox" name="firma_automatica" value="si" defaultChecked={r.firma_automatica} />
              <span><strong>Firma automática de <NombreEmpresa /></strong> · si todas las líneas de la proforma aprobada están a precio de lista o mayor, el contrato sale firmado por el titular sin PIN. Si alguna está bajo la lista (o el producto no tiene precio de lista), firma el titular o el suplente con su PIN.</span></label>
            <label className="opcion-radio"><input type="checkbox" name="original_papel" value="si" defaultChecked={r.original_papel} />
              <span><strong>Original en papel con el primer camión</strong> · pedirá que el original firmado viaje con la carga (se usa desde la entrega W5c).</span></label>
            <p className="ayuda">Recordatorio al cliente que no firmó: {r.recordatorio_horas} h (llega con la firma desde el celular). Exigir contrato y anticipo para generar el pedido: en <Link href="/pedidos/cotizaciones/configuracion">Configuración</Link>.</p>
          </fieldset>
        </FormularioAccion>
      </section>
    </div>
    </>
  );
}
