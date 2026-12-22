import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
import IconoTrazo, { ICONO_HOJA } from '@/componentes/IconoTrazo';
import FormularioAccion from '@/componentes/FormularioAccion';
import { guardarBorrador, publicarPolitica } from './acciones';

export const dynamic = 'force-dynamic';

interface VersionPolitica {
  version: string;
  texto: string;
  resumen: string[] | null;
  vigente: boolean;
  creado_en: string;
  publicada_en: string | null;
  aceptaciones: number;
}

const fecha = (iso: string | null) =>
  iso ? new Date(iso).toLocaleDateString('es-BO', { day: '2-digit', month: '2-digit', year: 'numeric', timeZone: 'America/La_Paz' }) : '';

/** Política de rastreo que aceptan los choferes: versión vigente, borrador y hoja para transportistas. */
export default async function PaginaPolitica() {
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: permisos }] = await Promise.all([supabase.rpc('politicas_panel'), consultarPermisos(supabase)]);
  const sinMigracion = error?.code === 'PGRST202' || error?.code === '42883';
  const versiones = (data ?? []) as VersionPolitica[];
  const vigente = versiones.find((v) => v.vigente);
  const borrador = versiones.find((v) => !v.publicada_en);
  const anteriores = versiones.filter((v) => v.publicada_en && !v.vigente);
  const esAdmin = permisos.esAdmin;

  const totalAceptaciones = versiones.reduce((n, v) => n + (v.aceptaciones ?? 0), 0);
  const cifras = [
    { titulo: 'Versión vigente', valor: vigente?.version ?? 'Ninguna', detalle: vigente ? `publicada el ${fecha(vigente.publicada_en)}` : 'la app no puede pedir la aceptación', destacada: !!vigente, alerta: !vigente },
    { titulo: 'La aceptaron', valor: String(vigente?.aceptaciones ?? 0), detalle: (vigente?.aceptaciones ?? 0) === 1 ? 'chofer, en la app' : 'choferes, en la app' },
    { titulo: 'Borrador', valor: borrador?.version ?? 'Ninguno', detalle: borrador ? 'falta el visto bueno del abogado' : 'sin cambios en preparación', alerta: !!borrador },
    { titulo: 'Versiones anteriores', valor: String(anteriores.length), detalle: `${totalAceptaciones} ${totalAceptaciones === 1 ? 'aceptación' : 'aceptaciones'} en total` },
  ];

  return (
    <>
    <AvisoLectura />
    <div className="pagina-catalogos">
      <CabeceraCatalogo
        activa="politica"
        titulo="Política de rastreo"
        descripcion="Texto que aceptan los choferes en la app antes de cada viaje, con sus versiones y la hoja para transportistas."
        acciones={vigente ? (
          <Link className="boton secundario" href={`/catalogos/politica/hoja?version=${encodeURIComponent(vigente.version)}`}>
            <IconoTrazo d={ICONO_HOJA} />Hoja para transportistas
          </Link>
        ) : undefined}
      />

      {sinMigracion ? (
        <div className="mensaje-error">Esta función todavía no está habilitada. Avise al administrador del sistema.</div>
      ) : error ? (
        <div className="mensaje-error">No se pudo cargar la política: {detalleError(error)}</div>
      ) : (
        <>
          <div className="franja-cifras">
            {cifras.map((c) => (
              <div key={c.titulo} className={c.destacada ? 'destacada' : c.alerta ? 'alerta' : undefined}>
                <span>{c.titulo}</span>
                <strong>{c.valor}</strong>
                <small>{c.detalle}</small>
              </div>
            ))}
          </div>

          <div className="rejilla-politica">
            <section className="tarjeta tarjeta-politica">
              <div className="cabeza-tarjeta-catalogo">
                <div>
                  <h2>Política vigente{vigente ? `: ${vigente.version}` : ''}</h2>
                  <p className="ayuda">
                    {vigente
                      ? <>Publicada el {fecha(vigente.publicada_en)} · la aceptaron {vigente.aceptaciones} {vigente.aceptaciones === 1 ? 'chofer' : 'choferes'} en la app.</>
                      : 'No hay una política vigente: la app no puede pedir la aceptación.'}
                  </p>
                </div>
                {vigente && <span className="etiqueta-estado ok">Vigente</span>}
              </div>
              {vigente && <div className="cuerpo-politica"><TextoPolitica v={vigente} /></div>}
            </section>

            <section className="tarjeta tarjeta-politica">
              <div className="cabeza-tarjeta-catalogo">
                <div>
                  <h2>{borrador ? `Borrador: ${borrador.version}` : 'Nueva versión'}</h2>
                  <p className="ayuda">
                    El borrador no lo ve ningún chofer. Revise el texto con su abogado antes de publicarlo. Al publicar, la versión ya no se puede
                    cambiar y cada chofer deberá aceptarla en la app antes de su siguiente viaje.
                  </p>
                </div>
                {borrador && <span className="etiqueta-estado alerta">Borrador</span>}
              </div>
              <div className="cuerpo-politica">
                {esAdmin ? (
                  <>
                    <FormularioAccion
                      key={`${borrador?.version}-${borrador?.texto.length}-${borrador?.resumen?.join('|')}`}
                      accion={guardarBorrador}
                      boton="Guardar borrador"
                      claseBoton="boton secundario"
                      clase="formulario-politica"
                    >
                      <label>
                        <span className="etiqueta-campo">Versión</span>
                        <input name="version" required defaultValue={borrador?.version ?? ''} placeholder="Ejemplo: 2027-01-v3" maxLength={30} />
                      </label>
                      <label>
                        <span className="etiqueta-campo">Resumen para el chofer</span>
                        <textarea name="resumen" required rows={5} defaultValue={(borrador?.resumen ?? []).join('\n')} />
                        <span className="ayuda-campo">Una frase por línea, hasta 5. Es lo primero que ve el chofer.</span>
                      </label>
                      <label>
                        <span className="etiqueta-campo">Texto completo</span>
                        <textarea name="texto" required rows={14} defaultValue={borrador?.texto ?? vigente?.texto ?? ''} />
                      </label>
                    </FormularioAccion>
                    {borrador && (
                      <div className="publicar-politica">
                        <p className="ayuda">¿Ya lo revisó su abogado? Al publicar, reemplaza a la versión vigente.</p>
                        <FormularioAccion
                          accion={publicarPolitica}
                          boton={`Publicar ${borrador.version}`}
                          confirmar={`Se publicará la versión ${borrador.version}. Ya no se podrá cambiar y cada chofer deberá aceptarla en la app antes de su siguiente viaje. ¿Ya la revisó su abogado y quiere continuar?`}
                        >
                          <input type="hidden" name="version" value={borrador.version} />
                        </FormularioAccion>
                      </div>
                    )}
                  </>
                ) : borrador ? (
                  <TextoPolitica v={borrador} />
                ) : (
                  <p className="vacio-catalogo">No hay borradores.</p>
                )}
              </div>
            </section>
          </div>

          {anteriores.length > 0 && (
            <section className="tarjeta tarjeta-tabla-pedidos tarjeta-lista-catalogo">
              <div className="cabeza-tarjeta-catalogo">
                <div>
                  <h2>Versiones anteriores</h2>
                  <p className="ayuda">Quedan como registro de lo que aceptó cada chofer en su momento.</p>
                </div>
              </div>
              <ul className="lista-versiones-politica">
                {anteriores.map((v) => (
                  <li key={v.version}>
                    <details>
                      <summary>
                        <strong>{v.version}</strong>
                        <span>Publicada el {fecha(v.publicada_en)}</span>
                        <span className="cifra-tabla">{v.aceptaciones} {v.aceptaciones === 1 ? 'aceptación' : 'aceptaciones'}</span>
                      </summary>
                      <div className="cuerpo-politica"><TextoPolitica v={v} /></div>
                    </details>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </>
      )}
    </div>
    </>
  );
}

function TextoPolitica({ v }: { v: VersionPolitica }) {
  return (
    <>
      {v.resumen && v.resumen.length > 0 && (
        <>
          <h3 className="titulo-resumen-politica">Lo que ve el chofer primero</h3>
          <ol className="resumen-politica">{v.resumen.map((r) => <li key={r}>{r}</li>)}</ol>
        </>
      )}
      <details className="texto-politica">
        <summary>Ver el texto completo</summary>
        <div className="texto-completo-politica">{v.texto}</div>
      </details>
    </>
  );
}
