import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { CAUSA_BLOQUEO, horasEntre, textoCausa, textoHoras, type Bloqueo, type CamionBloqueo } from '@/lib/bloqueos';
import { formatoHora } from '@/lib/tipos';
import { agregarCamiones, cerrarBloqueo, quitarCamion, registrarBloqueo } from './acciones';

export const dynamic = 'force-dynamic';

const ETAPAS_VIAJE = ['cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'];

type Cercano = {
  asignacion_id: string; mision_id: string; mision_codigo: string; placa: string | null; chofer: string | null;
  cliente: string | null; km: number; demora_motivo: string | null; bloqueo_id: string | null;
};
type EnViaje = {
  id: string; mision_id: string; demora_motivo: string | null; demora_desde: string | null; demora_hasta: string | null; bloqueo_id: string | null;
  ultima_lat: number | null;
  mision: { codigo: string; cliente: { razon_social: string } | null } | null;
  vehiculo: { placa: string } | null;
  conductor: { nombre: string } | null;
};

const ahoraLocal = () => new Date(Date.now() - 4 * 3_600_000).toISOString().slice(0, 16);
const nombreCamion = (a: Pick<EnViaje, 'vehiculo' | 'conductor'>) =>
  [a.vehiculo?.placa ?? 'Camión', a.conductor?.nombre].filter(Boolean).join(' · ');

export default async function PaginaBloqueos({ searchParams }: { searchParams: Promise<{ camion?: string }> }) {
  const { camion: camionAviso } = await searchParams;
  const supabase = await crearClienteServidor();
  const desde30 = new Date(Date.now() - 30 * 86_400_000).toISOString();
  const [{ data: permisos }, bloqueosR, camionesR, enViajeR, ubicR, radioR] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('bloqueos').select('id, lugar, causa, nota, lat, lon, inicio, fin, cierre_nota')
      .or(`fin.is.null,fin.gte.${desde30}`).order('inicio', { ascending: false }).limit(60),
    supabase.from('bloqueo_camiones').select('id, bloqueo_id, asignacion_id, desde, hasta, nota').gte('desde', new Date(Date.now() - 40 * 86_400_000).toISOString()),
    supabase.from('asignaciones')
      .select('id, mision_id, demora_motivo, demora_desde, demora_hasta, bloqueo_id, ultima_lat, mision:misiones ( codigo, cliente:clientes ( razon_social ) ), vehiculo:vehiculos ( placa ), conductor:conductores ( nombre )')
      .in('etapa', ETAPAS_VIAJE),
    supabase.from('ubicaciones').select('id, nombre').eq('activo', true).order('nombre'),
    supabase.from('configuracion').select('valor').eq('clave', 'bloqueo_radio_km').maybeSingle(),
  ]);
  if (bloqueosR.error) {
    return <div className="mensaje-error">No se pudieron cargar los bloqueos: {detalleError(bloqueosR.error)}.</div>;
  }
  const bloqueos = (bloqueosR.data ?? []) as Bloqueo[];
  const tramos = (camionesR.data ?? []) as CamionBloqueo[];
  const enViaje = (enViajeR.data ?? []) as unknown as EnViaje[];
  const ubicaciones = (ubicR.data ?? []) as { id: string; nombre: string }[];
  const radio = Number(radioR.data?.valor) > 0 ? Number(radioR.data?.valor) : 30;
  const porId = new Map(enViaje.map((a) => [a.id, a]));
  const edita = permisos.editaOperacion;
  const activos = bloqueos.filter((b) => !b.fin);
  const cerrados = bloqueos.filter((b) => b.fin);
  // Choferes que avisaron un bloqueo y despacho aún no lo confirmó.
  const avisos = enViaje.filter((a) => a.demora_motivo === 'bloqueo' && !a.bloqueo_id && a.demora_hasta && Date.parse(a.demora_hasta) > Date.now());
  const conPosicion = enViaje.filter((a) => a.ultima_lat != null);

  // Sugerencias por bloqueo activo: camiones en viaje a menos del radio.
  const cercanos = new Map<string, Cercano[]>();
  await Promise.all(activos.map(async (b) => {
    const { data } = await supabase.rpc('camiones_cerca_bloqueo', { p_lat: b.lat, p_lon: b.lon, p_km: radio });
    cercanos.set(b.id, ((data ?? []) as Cercano[]).filter((c) => c.bloqueo_id !== b.id));
  }));

  return (
    <>
    <AvisoLectura />
    <div className="pagina-bloqueos">
      <div className="cabecera-pagina">
        <div>
          <h1>Bloqueos de ruta</h1>
          <p className="ayuda">
            Mientras un camión está en un bloqueo registrado, sus alarmas de «sin contacto», «detenido» y «fuera de ruta» quedan en pausa
            y se guardan las horas que estuvo detenido. Al cerrar el bloqueo vuelven solas.
          </p>
        </div>
        <div className="botones"><Link className="enlace-plantilla" href="/misiones">Volver a Misiones</Link></div>
      </div>

      {avisos.length > 0 && (
        <section className="tarjeta aviso-bloqueo" aria-labelledby="t-avisos">
          <h2 id="t-avisos">Choferes que avisaron un bloqueo</h2>
          <p className="ayuda">Avisaron con «Avisar demora → Bloqueo de ruta». Agréguelos a un bloqueo activo o registre uno nuevo con su posición.</p>
          <ul className="lista-simple">
            {avisos.map((a) => (
              <li key={a.id} className={a.id === camionAviso ? 'resaltado' : undefined}>
                <strong>{nombreCamion(a)}</strong> · {a.mision?.codigo} · avisó a las {formatoHora(a.demora_desde)}{' '}
                <Link href={`/misiones/${a.mision_id}`}>Ver misión</Link>
              </li>
            ))}
          </ul>
        </section>
      )}

      <section aria-labelledby="t-activos">
        <h2 id="t-activos">Activos ({activos.length})</h2>
        {activos.length === 0 && <p className="ayuda">No hay bloqueos activos.</p>}
        {activos.map((b) => {
          const suyos = tramos.filter((t) => t.bloqueo_id === b.id && !t.hasta);
          const sugeridos = cercanos.get(b.id) ?? [];
          const horas = horasEntre(b.inicio, null);
          return (
            <article key={b.id} className="tarjeta tarjeta-bloqueo">
              <header className="cabeza-bloqueo">
                <div>
                  <h3>{b.lugar}</h3>
                  <p className="ayuda">{textoCausa(b.causa)} · desde {formatoHora(b.inicio)} · hace {textoHoras(horas)}</p>
                  {b.nota && <p>{b.nota}</p>}
                </div>
                <a className="enlace-plantilla" href={`https://www.google.com/maps?q=${b.lat},${b.lon}`} target="_blank" rel="noreferrer">Ver en el mapa</a>
              </header>
              {horas >= 24 && <p className="alerta">Lleva más de 24 horas: gerencia recibió el aviso.</p>}

              <h4>Camiones detenidos ({suyos.length})</h4>
              {suyos.length === 0 && <p className="ayuda">Ninguno todavía.</p>}
              <ul className="lista-simple">
                {suyos.map((t) => {
                  const a = porId.get(t.asignacion_id);
                  return (
                    <li key={t.id}>
                      <strong>{a ? nombreCamion(a) : 'Camión'}</strong>
                      {a?.mision && <> · <Link href={`/misiones/${a.mision_id}`}>{a.mision.codigo}</Link> · {a.mision.cliente?.razon_social}</>}
                      {' '}· detenido desde {formatoHora(t.desde)} ({textoHoras(horasEntre(t.desde, null))})
                      {edita && (
                        <details className="agregar en-linea">
                          <summary>Quitar del bloqueo</summary>
                          <FormularioAccion accion={quitarCamion.bind(null, b.id, t.asignacion_id)} boton="Quitar" claseBoton="boton secundario">
                            <label>Motivo (opcional)<input name="nota" maxLength={300} placeholder="Ej.: rodeó por otro camino" /></label>
                          </FormularioAccion>
                        </details>
                      )}
                    </li>
                  );
                })}
              </ul>

              {edita && (
                <details className="agregar">
                  <summary>Agregar camiones ({sugeridos.length} a {radio} km o menos)</summary>
                  <FormularioAccion accion={agregarCamiones.bind(null, b.id)} boton="Agregar al bloqueo">
                    {sugeridos.length === 0 && <p className="ayuda">No hay otros camiones en viaje a {radio} km o menos. Puede elegir cualquiera de la lista de abajo.</p>}
                    <fieldset className="casillas">
                      <legend>Cerca del bloqueo</legend>
                      {sugeridos.map((c) => (
                        <label key={c.asignacion_id} className="casilla">
                          <input type="checkbox" name="asignacion" value={c.asignacion_id} disabled={!!c.bloqueo_id} />
                          {c.placa ?? 'Camión'} · {c.chofer} · {c.mision_codigo} · a {c.km} km
                          {c.demora_motivo === 'bloqueo' && ' · el chofer avisó bloqueo'}
                          {c.bloqueo_id && ' · ya está en otro bloqueo'}
                        </label>
                      ))}
                    </fieldset>
                    <label>Otro camión en viaje
                      <select name="asignacion" defaultValue="">
                        <option value="">—</option>
                        {enViaje.filter((a) => !a.bloqueo_id && !sugeridos.some((c) => c.asignacion_id === a.id)).map((a) => (
                          <option key={a.id} value={a.id}>{nombreCamion(a)} · {a.mision?.codigo}</option>
                        ))}
                      </select>
                    </label>
                    <p className="ayuda">Cuenta como detenido desde ahora, o desde que el chofer avisó el bloqueo si lo hizo.</p>
                  </FormularioAccion>
                </details>
              )}

              {edita && (
                <details className="agregar">
                  <summary>Cerrar el bloqueo</summary>
                  <FormularioAccion accion={cerrarBloqueo.bind(null, b.id)} boton="Cerrar bloqueo" confirmar={`¿Cerrar el bloqueo en ${b.lugar}? Los ${suyos.length} camiones vuelven a ruta y sus alarmas se reactivan.`}>
                    <label>Hora en que se levantó (hora de Bolivia)<input type="datetime-local" name="fin" defaultValue={ahoraLocal()} /></label>
                    <label>Nota (opcional)<input name="nota" maxLength={300} placeholder="Ej.: se levantó tras el acuerdo" /></label>
                  </FormularioAccion>
                </details>
              )}
            </article>
          );
        })}
      </section>

      {edita && (
        <section className="tarjeta" aria-labelledby="t-nuevo">
          <h2 id="t-nuevo">Registrar un bloqueo</h2>
          <FormularioAccion accion={registrarBloqueo} boton="Registrar bloqueo">
            <label>Lugar<input name="lugar" required minLength={3} maxLength={120} placeholder="Ej.: Caracollo, carretera La Paz–Oruro" /></label>
            <label>Causa
              <select name="causa" defaultValue="social">
                {Object.entries(CAUSA_BLOQUEO).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select>
            </label>
            <label>Dónde es (para sugerir los camiones cercanos)
              <select name="punto" required defaultValue={camionAviso && porId.has(camionAviso) ? `camion:${camionAviso}` : ''}>
                <option value="">Elija…</option>
                <optgroup label="Posición actual de un camión">
                  {conPosicion.map((a) => <option key={a.id} value={`camion:${a.id}`}>{nombreCamion(a)} · {a.mision?.codigo}</option>)}
                </optgroup>
                <optgroup label="Ubicación del catálogo">
                  {ubicaciones.map((u) => <option key={u.id} value={`ubicacion:${u.id}`}>{u.nombre}</option>)}
                </optgroup>
                <option value="coordenadas">Coordenadas o enlace de Google Maps…</option>
              </select>
            </label>
            <label>Coordenadas (solo si eligió «Coordenadas»)<input name="coordenadas" placeholder="-17.5, -67.5 o el enlace de Google Maps" /></label>
            <label>Desde (hora de Bolivia)<input type="datetime-local" name="inicio" defaultValue={ahoraLocal()} /></label>
            <label>Nota (opcional)<input name="nota" maxLength={500} placeholder="Qué se sabe: quién bloquea, hasta cuándo, rutas alternas" /></label>
            {enViaje.length > 0 && (
              <fieldset className="casillas">
                <legend>Camiones detenidos desde el inicio (puede agregarlos después)</legend>
                {enViaje.filter((a) => !a.bloqueo_id).map((a) => (
                  <label key={a.id} className="casilla">
                    <input type="checkbox" name="asignacion" value={a.id} defaultChecked={a.id === camionAviso} />
                    {nombreCamion(a)} · {a.mision?.codigo}{a.demora_motivo === 'bloqueo' && a.demora_hasta && Date.parse(a.demora_hasta) > Date.now() ? ' · el chofer avisó bloqueo' : ''}
                  </label>
                ))}
              </fieldset>
            )}
          </FormularioAccion>
        </section>
      )}

      <section aria-labelledby="t-cerrados">
        <h2 id="t-cerrados">Cerrados en los últimos 30 días ({cerrados.length})</h2>
        {cerrados.length === 0 ? <p className="ayuda">Ninguno.</p> : (
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas">
              <thead><tr><th>Lugar</th><th>Causa</th><th>Desde</th><th>Hasta</th><th>Duración</th><th>Camiones</th><th>Horas detenidas</th></tr></thead>
              <tbody>
                {cerrados.map((b) => {
                  const suyos = tramos.filter((t) => t.bloqueo_id === b.id);
                  const horasCamiones = suyos.reduce((s, t) => s + horasEntre(t.desde, t.hasta), 0);
                  return (
                    <tr key={b.id}>
                      <td data-etiqueta="Lugar">{b.lugar}{b.cierre_nota && <div className="ayuda">{b.cierre_nota}</div>}</td>
                      <td data-etiqueta="Causa">{textoCausa(b.causa)}</td>
                      <td data-etiqueta="Desde">{formatoHora(b.inicio)}</td>
                      <td data-etiqueta="Hasta">{formatoHora(b.fin)}</td>
                      <td data-etiqueta="Duración">{textoHoras(horasEntre(b.inicio, b.fin))}</td>
                      <td data-etiqueta="Camiones">{suyos.length}</td>
                      <td data-etiqueta="Horas detenidas">{textoHoras(horasCamiones)}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
    </>
  );
}
