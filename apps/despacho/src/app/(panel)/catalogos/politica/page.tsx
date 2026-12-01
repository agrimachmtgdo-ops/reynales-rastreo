import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import CabeceraCatalogo from '@/componentes/CabeceraCatalogo';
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

  return (
    <>
      <CabeceraCatalogo activa="politica" titulo="Política de rastreo" descripcion="Texto que aceptan los choferes en la app antes de cada viaje, con sus versiones y la hoja para transportistas." />

      {sinMigracion ? (
        <div className="mensaje-error">Falta aplicar en Supabase la migración de la política v2 (20270104000100_politica_v2.sql).</div>
      ) : error ? (
        <div className="mensaje-error">No se pudo cargar la política: {error.message}</div>
      ) : (
        <>
          <section className="tarjeta">
            <div className="cabecera-seccion">
              <div>
                <h2 style={{ margin: 0 }}>Política vigente{vigente ? `: ${vigente.version}` : ''}</h2>
                {vigente && (
                  <p className="ayuda" style={{ margin: '4px 0 0' }}>
                    Publicada el {fecha(vigente.publicada_en)} · la aceptaron {vigente.aceptaciones} {vigente.aceptaciones === 1 ? 'chofer' : 'choferes'} en la app.
                  </p>
                )}
              </div>
              {vigente && (
                <div className="botones">
                  <Link className="boton secundario" href={`/catalogos/politica/hoja?version=${encodeURIComponent(vigente.version)}`}>
                    Hoja para transportistas
                  </Link>
                </div>
              )}
            </div>
            {vigente ? <TextoPolitica v={vigente} /> : <p>No hay una política vigente: la app no puede pedir la aceptación.</p>}
          </section>

          <section className="tarjeta">
            <h2>{borrador ? `Borrador: ${borrador.version}` : 'Nueva versión'}</h2>
            <p className="ayuda">
              El borrador no lo ve ningún chofer. Revise el texto con su abogado antes de publicarlo. Al publicar, la versión ya no se puede
              cambiar y cada chofer deberá aceptarla en la app antes de su siguiente viaje.
            </p>
            {esAdmin ? (
              <>
                <FormularioAccion
                  key={`${borrador?.version}-${borrador?.texto.length}-${borrador?.resumen?.join('|')}`}
                  accion={guardarBorrador}
                  boton="Guardar borrador"
                  claseBoton="boton secundario"
                  clase="formulario-pedido"
                >
                  <label>
                    Versión
                    <input name="version" required defaultValue={borrador?.version ?? ''} placeholder="Ejemplo: 2027-01-v3" maxLength={30} />
                  </label>
                  <label>
                    Resumen para el chofer (una frase por línea, hasta 5)
                    <textarea name="resumen" required rows={5} defaultValue={(borrador?.resumen ?? []).join('\n')} />
                  </label>
                  <label>
                    Texto completo
                    <textarea name="texto" required rows={18} defaultValue={borrador?.texto ?? vigente?.texto ?? ''} />
                  </label>
                </FormularioAccion>
                {borrador && (
                  <div style={{ marginTop: 16 }}>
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
              <p>No hay borradores.</p>
            )}
          </section>

          {anteriores.length > 0 && (
            <section className="tarjeta">
              <h2>Versiones anteriores</h2>
              <ul>
                {anteriores.map((v) => (
                  <li key={v.version}>
                    <details>
                      <summary>{v.version} · publicada el {fecha(v.publicada_en)} · {v.aceptaciones} {v.aceptaciones === 1 ? 'aceptación' : 'aceptaciones'}</summary>
                      <TextoPolitica v={v} />
                    </details>
                  </li>
                ))}
              </ul>
            </section>
          )}
        </>
      )}
    </>
  );
}

function TextoPolitica({ v }: { v: VersionPolitica }) {
  return (
    <>
      {v.resumen && v.resumen.length > 0 && (
        <>
          <h3>Lo que ve el chofer primero</h3>
          <ul>{v.resumen.map((r) => <li key={r}>{r}</li>)}</ul>
        </>
      )}
      <details>
        <summary>Texto completo</summary>
        <div style={{ whiteSpace: 'pre-wrap', lineHeight: 1.5 }}>{v.texto}</div>
      </details>
    </>
  );
}
