import AvisoLectura from '@/componentes/AvisoLectura';
import { completas } from '@/lib/paginar';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import CampoCuando from '@/componentes/CampoCuando';
import { telefonoLegible } from '@/lib/prospectos';
import { COLUMNAS_TAREA, DESFASE_LA_PAZ, cuandoTarea, diaLaPaz, fechaCortaTarea, horaLaPaz, type Tarea } from '@/lib/tareas';
import { cancelarTarea, crearTarea, marcarHecha, posponerTarea } from './acciones';

export const dynamic = 'force-dynamic';

type Equipo = { id: string; nombre: string };
type Resumen = { responsable_id: string; nombre: string; hoy_total: number; hoy_hechas: number; vencidas: number };

/** Mis tareas (W3c, diseño «W3 - mis tareas»): vencidas, hoy y próximas, con «¿Qué pasó?» y siguiente paso. */
export default async function PaginaTareas({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: claims }] = await Promise.all([consultarPermisos(supabase), supabase.auth.getClaims()]);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Mis tareas</h1><p>Las tareas comerciales son de administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const yo = claims?.claims.sub ?? '';
  const asigna = permisos.esAdmin || permisos.perfiles.includes('gerencia');
  const { data: equipoData } = await supabase.rpc('wa_equipo');
  const equipo = (equipoData ?? []) as Equipo[];
  const de = asigna && sp.de && equipo.some((m) => m.id === sp.de) ? sp.de : yo;
  const nombreDe = (u: string) => equipo.find((m) => m.id === u)?.nombre ?? 'Otro usuario';

  const ahora = new Date();
  const hoy = diaLaPaz(ahora);
  const inicioHoy = `${hoy}T00:00:00${DESFASE_LA_PAZ}`;
  const [{ data, error }, { data: resumenData }] = await Promise.all([
    completas((d, h) => supabase.from('tareas_comerciales').select(COLUMNAS_TAREA).eq('responsable_id', de)
      .or(`estado.eq.pendiente,hecha_en.gte.${inicioHoy}`).order('vence_en').order('id').range(d, h)),
    asigna ? supabase.rpc('tareas_equipo_hoy') : Promise.resolve({ data: null }),
  ]);
  if (error) {
    const falta = error.message.includes('does not exist') || error.message.includes('Could not find');
    return <><AvisoLectura /><section className="tarjeta"><h1>Mis tareas</h1><div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer: ${detalleError(error)}`}</div></section></>;
  }
  const tareas = (data ?? []) as Tarea[];
  const resumen = ((resumenData ?? []) as Resumen[]).filter((r) => r.hoy_total > 0 || r.vencidas > 0);

  // Nombres de lo que cada tarea tiene ligado.
  const ids = (k: 'prospecto_id' | 'cliente_id' | 'conversacion_id') => [...new Set(tareas.map((t) => t[k]).filter((x): x is string => !!x))];
  const [{ data: pros }, { data: clis }, { data: convs }] = await Promise.all([
    ids('prospecto_id').length ? supabase.from('prospectos').select('id, empresa').in('id', ids('prospecto_id')) : Promise.resolve({ data: [] }),
    ids('cliente_id').length ? supabase.from('clientes').select('id, razon_social').in('id', ids('cliente_id')) : Promise.resolve({ data: [] }),
    ids('conversacion_id').length ? supabase.from('wa_conversaciones').select('id, nombre_perfil, telefono').in('id', ids('conversacion_id')) : Promise.resolve({ data: [] }),
  ]);
  const prospecto = new Map(((pros ?? []) as { id: string; empresa: string | null }[]).map((p) => [p.id, p.empresa ?? 'Prospecto']));
  const cliente = new Map(((clis ?? []) as { id: string; razon_social: string }[]).map((c) => [c.id, c.razon_social]));
  const conversacion = new Map(((convs ?? []) as { id: string; nombre_perfil: string | null; telefono: string }[])
    .map((c) => [c.id, c.nombre_perfil || telefonoLegible(c.telefono)]));
  const ligas = (t: Tarea) => [
    t.prospecto_id && { href: `/comercial/prospectos/${t.prospecto_id}`, texto: prospecto.get(t.prospecto_id) ?? 'Prospecto' },
    !t.prospecto_id && t.cliente_id && { href: null, texto: cliente.get(t.cliente_id) ?? 'Cliente' },
    t.cotizacion_id && { href: `/pedidos/cotizaciones/${t.cotizacion_id}`, texto: 'Cotización' },
    t.conversacion_id && { href: `/comercial/whatsapp?c=${t.conversacion_id}`, texto: `WhatsApp · ${conversacion.get(t.conversacion_id) ?? 'conversación'}` },
  ].filter(Boolean) as { href: string | null; texto: string }[];

  const pendientes = tareas.filter((t) => t.estado === 'pendiente');
  const vencidas = pendientes.filter((t) => diaLaPaz(t.vence_en) < hoy);
  const deHoy = tareas.filter((t) => (t.estado === 'pendiente' ? diaLaPaz(t.vence_en) === hoy : diaLaPaz(t.hecha_en!) === hoy))
    .sort((a, b) => a.vence_en.localeCompare(b.vence_en));
  const proximas = pendientes.filter((t) => diaLaPaz(t.vence_en) > hoy);
  const hechasHoy = deHoy.filter((t) => t.estado === 'hecha').length;
  // «Ahora»: la primera pendiente de hoy que ya venció o vence en la próxima hora.
  const actual = deHoy.find((t) => t.estado === 'pendiente' && new Date(t.vence_en).getTime() <= ahora.getTime() + 3_600_000);
  const elegida = sp.t ? tareas.find((t) => t.id === sp.t && t.estado === 'pendiente') : undefined;
  const propia = de === yo;
  const enlace = (extra: Record<string, string>) => {
    const q = new URLSearchParams({ ...(de !== yo ? { de } : {}), ...extra });
    const s = q.toString();
    return `/comercial/tareas${s ? `?${s}` : ''}`;
  };

  const fila = (t: Tarea, tipo: 'vencida' | 'hoy' | 'proxima') => {
    const cerrada = t.estado !== 'pendiente';
    const atrasada = !cerrada && new Date(t.vence_en) < ahora;
    const esActual = actual?.id === t.id;
    const cuando = tipo === 'vencida' ? `${fechaCortaTarea(t.vence_en)} ${horaLaPaz(t.vence_en)}` : tipo === 'hoy' ? horaLaPaz(t.vence_en) : cuandoTarea(t.vence_en, ahora);
    return (
      <li key={t.id} className={`tar-fila${cerrada ? ' cerrada' : ''}${esActual ? ' actual' : ''}${atrasada && !esActual ? ' atrasada' : ''}${elegida?.id === t.id ? ' elegida' : ''}`}>
        <span className="tar-hora">{cuando}{esActual && <small> · ahora</small>}</span>
        <div className="tar-texto">
          <strong>{t.titulo}</strong>
          {cerrada
            ? (t.cerrada_sola
              ? <small><span className="tar-automatica">Automática</span> Cerrada sola{t.hecha_en ? ` · ${horaLaPaz(t.hecha_en)}` : ''} · {(t.resultado ?? '').replace(/^Cerrada sola: /, '')}</small>
              : <small>{t.estado === 'hecha' ? '✓ ' : 'Cancelada: '}{t.resultado}</small>)
            : (
              <small>
                {ligas(t).map((l, i) => <span key={i}>{i > 0 && ' · '}{l.href ? <Link href={l.href}>{l.texto}</Link> : l.texto}</span>)}
                {t.origen === 'cotizacion' && <span className="tar-origen"> · de la cotización</span>}
                {t.origen === 'sistema' && <span className="tar-origen"> · creada por el sistema</span>}
                {t.detalle && <span className="gris"> · {t.detalle}</span>}
              </small>
            )}
        </div>
        {!cerrada && (
          <div className="tar-acciones">
            <Link className={`boton boton-chico${esActual || tipo === 'vencida' ? '' : ' secundario'}`} href={enlace({ t: t.id })} scroll={false}>Hecha…</Link>
            <form action={posponerTarea}>
              <input type="hidden" name="id" value={t.id} /><input type="hidden" name="minutos" value="60" />
              <button className="boton secundario boton-chico">Posponer 1 h</button>
            </form>
          </div>
        )}
      </li>
    );
  };

  return (
    <>
    <AvisoLectura />
    <div className="pros-pagina tar-pagina">
      <div className="pros-cabecera">
        <div>
          <p className="wa-migas">Comercial › {propia ? 'Mis tareas' : 'Tareas'}</p>
          <h1>{propia ? 'Mis tareas' : `Tareas de ${nombreDe(de)}`}</h1>
          <p className="wa-subtitulo">
            Hoy {hechasHoy} de {deHoy.length} hechas{vencidas.length ? ` · ${vencidas.length} vencida${vencidas.length > 1 ? 's' : ''}` : ''} · {proximas.length} próxima{proximas.length === 1 ? '' : 's'}.
          </p>
        </div>
        <div className="pros-cabecera-acciones">
          {asigna && (
            <form action="/comercial/tareas" className="tar-persona">
              <label className="solo-lector" htmlFor="tar-de">Ver tareas de</label>
              <select id="tar-de" name="de" defaultValue={de}>
                {equipo.map((m) => <option key={m.id} value={m.id}>{m.id === yo ? `${m.nombre} (usted)` : m.nombre}</option>)}
              </select>
              <button className="boton secundario">Ver</button>
            </form>
          )}
          <details className="pros-perdido tar-nueva">
            <summary className="boton">+ Nueva tarea</summary>
            <div className="pros-ventana">
              <h2>Nueva tarea</h2>
              <FormularioAccion accion={crearTarea} boton="Guardar tarea" cancelar clase="tar-form">
                <label>Qué hay que hacer<input name="titulo" maxLength={120} required placeholder="Llamar a compras de Molinos del Sur" /></label>
                <CampoCuando nombre="vence_en" etiqueta="Cuándo" />
                {asigna && (
                  <label>Para
                    <select name="responsable_id" defaultValue={de}>
                      {equipo.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                    </select>
                  </label>
                )}
                <label>Detalle (opcional)<textarea name="detalle" rows={2} maxLength={500} /></label>
              </FormularioAccion>
              <p className="wa-ayuda">Para ligarla a un prospecto, créela desde su ficha. Las cotizaciones con «próximo seguimiento» crean su tarea solas.</p>
            </div>
          </details>
        </div>
      </div>

      <div className="pros-columnas tar-columnas">
        <div className="pros-principal">
          {vencidas.length > 0 && (
            <section className="tarjeta pros-tarjeta tar-grupo vencidas">
              <h2>Vencidas · {vencidas.length}</h2>
              <ul className="tar-lista">{vencidas.map((t) => fila(t, 'vencida'))}</ul>
            </section>
          )}
          <section className="tarjeta pros-tarjeta tar-grupo">
            <h2>Hoy · {fechaCortaTarea(ahora.toISOString())}</h2>
            {deHoy.length === 0
              ? <p className="gris">Nada para hoy.</p>
              : <ul className="tar-lista">{deHoy.map((t) => fila(t, 'hoy'))}</ul>}
          </section>
          <section className="tarjeta pros-tarjeta tar-grupo">
            <h2>Próximas · {proximas.length}</h2>
            {proximas.length === 0
              ? <p className="gris">Sin tareas para los próximos días.</p>
              : <ul className="tar-lista">{proximas.map((t) => fila(t, 'proxima'))}</ul>}
          </section>
        </div>

        <aside className="pros-lateral">
          {elegida ? (
            <section className="tarjeta pros-tarjeta tar-panel" aria-label="Qué pasó">
              <div className="pros-tarjeta-cabecera">
                <h2>¿Qué pasó?</h2>
                <Link href={enlace({})} className="pros-quitar" aria-label="Cerrar" scroll={false}>×</Link>
              </div>
              <p className="tar-panel-tarea"><strong>{elegida.titulo}</strong><br /><span className="gris">{cuandoTarea(elegida.vence_en, ahora)}</span></p>
              <FormularioAccion accion={marcarHecha} boton="Guardar" clase="tar-form">
                <input type="hidden" name="id" value={elegida.id} />
                {elegida.prospecto_id && <input type="hidden" name="prospecto_id" value={elegida.prospecto_id} />}
                <label>Resultado<textarea name="resultado" rows={3} maxLength={300} required placeholder="Pidió muestra de 5 kg; decide el lunes" /></label>
                <fieldset className="tar-siguiente">
                  <legend>Siguiente paso</legend>
                  <label className="solo-lector" htmlFor="tar-sig">Qué hacer</label>
                  <input id="tar-sig" name="siguiente_titulo" maxLength={120} placeholder="Llamar para confirmar" />
                  <CampoCuando nombre="siguiente_vence" etiqueta="Cuándo" sinSiguiente sinHora />
                </fieldset>
              </FormularioAccion>
              <form action={cancelarTarea} className="tar-cancelar">
                <input type="hidden" name="id" value={elegida.id} />
                {elegida.prospecto_id && <input type="hidden" name="prospecto_id" value={elegida.prospecto_id} />}
                <button className="boton-texto">Cancelar la tarea (ya no hace falta)</button>
              </form>
            </section>
          ) : (
            <section className="tarjeta pros-tarjeta">
              <h2>Cómo funciona</h2>
              <p className="wa-ayuda">Pulse «Hecha…» para anotar qué pasó y dejar el siguiente paso con fecha. Así cada prospecto y cotización siempre tiene un próximo paso.</p>
              <p className="wa-ayuda">Cuando una tarea vence, suena un aviso en el panel (solo con el panel abierto).</p>
            </section>
          )}

          {asigna && (
            <section className="tarjeta pros-tarjeta">
              <h2>Equipo hoy</h2>
              {resumen.length === 0
                ? <p className="gris">Nadie tiene tareas para hoy.</p>
                : (
                  <ul className="tar-equipo">
                    {resumen.map((r) => (
                      <li key={r.responsable_id}>
                        <Link href={r.responsable_id === yo ? '/comercial/tareas' : `/comercial/tareas?de=${r.responsable_id}`}>{r.nombre}</Link>
                        <span>{r.hoy_hechas} de {r.hoy_total}{r.vencidas ? <strong className="rojo"> · {r.vencidas} vencida{r.vencidas > 1 ? 's' : ''}</strong> : null}</span>
                      </li>
                    ))}
                  </ul>
                )}
            </section>
          )}
        </aside>
      </div>
    </div>
    </>
  );
}
