import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import {
  COLUMNAS_PROSPECTO, DIAS_AVISO, DIAS_PERDIDO, MOTIVOS, claseTemperatura, diasDesde, esAbierto, nombreEtapa, nombreMotivo,
  nombreOrigen, nombreTemperatura, telefonoLegible, type ContactoProspecto, type Prospecto,
} from '@/lib/prospectos';
import CampoCuando from '@/componentes/CampoCuando';
import { cuandoTarea } from '@/lib/tareas';
import { crearTarea, posponerTarea } from '../../tareas/acciones';
import CamposProspecto from '../CamposProspecto';
import BotonCotizar from '../BotonCotizar';
import RegistrarLlamada from '../../whatsapp/RegistrarLlamada';
import { opcionesProspecto } from '../opciones';
import { asignarProspecto, cambiarEtapa, guardarContacto, guardarDatos, marcarPerdido, quitarContacto, tomarProspecto } from '../acciones';

export const dynamic = 'force-dynamic';

const ZONA = 'America/La_Paz';
const fechaCorta = (iso: string) => fechaBo(iso);
const fechaHora = (iso: string) => `${fechaCorta(iso)} ${new Intl.DateTimeFormat('es-BO', { hour: '2-digit', minute: '2-digit', hour12: false, timeZone: ZONA }).format(new Date(iso))}`;
const PASOS = ['nuevo', 'contactado', 'calificado', 'cotizado', 'ganado'] as const;

/** Ficha del prospecto (W3a, diseño «W3 - ficha del prospecto»). */
export default async function PaginaProspecto({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: claims }] = await Promise.all([consultarPermisos(supabase), supabase.auth.getClaims()]);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Prospecto</h1><p>Solo administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const { data, error } = await supabase.from('prospectos').select(COLUMNAS_PROSPECTO).eq('id', id).maybeSingle();
  if (error) {
    const falta = error.message.includes('does not exist') || error.message.includes('Could not find');
    return <><AvisoLectura /><section className="tarjeta"><h1>Prospecto</h1><div className="mensaje-error">{falta ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer: ${detalleError(error)}`}</div></section></>;
  }
  if (!data) notFound();
  const p = data as Prospecto;
  const yo = claims?.claims.sub ?? '';
  const asigna = permisos.esAdmin || permisos.perfiles.includes('gerencia');

  const [{ data: contactosData }, { data: historialData }, { data: equipoData }, opciones, { data: cliente }, { data: conv }, { data: tareasData }] = await Promise.all([
    supabase.from('prospectos_contactos').select('id, nombre, cargo, telefono, correo, principal').eq('prospecto_id', id).order('principal', { ascending: false }).order('creado_en'),
    supabase.from('prospectos_historial').select('id, momento, usuario_id, detalle').eq('prospecto_id', id).order('momento', { ascending: false }).limit(50),
    supabase.rpc('wa_equipo'),
    opcionesProspecto(supabase),
    p.cliente_id ? supabase.from('clientes').select('id, razon_social').eq('id', p.cliente_id).maybeSingle() : Promise.resolve({ data: null }),
    p.conversacion_id ? supabase.from('wa_conversaciones').select('id, telefono').eq('id', p.conversacion_id).maybeSingle() : Promise.resolve({ data: null }),
    // Próximo paso (W3c): tareas pendientes del prospecto que la persona puede ver.
    supabase.from('tareas_comerciales').select('id, titulo, vence_en, responsable_id').eq('prospecto_id', id).eq('estado', 'pendiente').order('vence_en'),
  ]);
  const tareas = (tareasData ?? []) as { id: string; titulo: string; vence_en: string; responsable_id: string }[];
  const contactos = (contactosData ?? []) as ContactoProspecto[];
  const historial = (historialData ?? []) as { id: number; momento: string; usuario_id: string | null; detalle: string }[];
  const equipo = (equipoData ?? []) as { id: string; nombre: string }[];
  const nombreDe = (u: string | null) => (u ? equipo.find((m) => m.id === u)?.nombre ?? 'Otro usuario' : null);
  const principal = contactos.find((c) => c.principal) ?? contactos[0];
  const { data: duplicadosData } = await supabase.rpc('prospecto_duplicados', {
    p_excluir: id, p_empresa: p.empresa, p_nit: p.nit, p_telefono: principal?.telefono ?? null,
  });
  const duplicados = ((duplicadosData ?? []) as { tipo: string; id: string; nombre: string }[]).filter((d) => !(d.tipo === 'cliente' && d.id === p.cliente_id));
  const titulo = p.empresa ?? (telefonoLegible(principal?.telefono) || principal?.nombre || 'Prospecto sin empresa');
  const dias = diasDesde(p.movimiento_en);
  const quieto = esAbierto(p.estado) && dias >= DIAS_AVISO;
  const responsable = nombreDe(p.comercial_id);
  const pasoActual = PASOS.indexOf(p.estado as (typeof PASOS)[number]);
  const fechaPaso = (e: string) => {
    const h = historial.filter((x) => x.detalle === `Pasó a ${nombreEtapa(e)}` || (e === 'nuevo' && x.detalle.startsWith('Nuevo')) || (e === 'cotizado' && x.detalle.startsWith('Cotizar:')) || (e === 'ganado' && x.detalle.startsWith('Ganado')));
    return h.length ? fechaCorta(h[0]!.momento) : null;
  };
  const telConv = (conv as { telefono: string | null } | null)?.telefono ?? null;

  return (
    <>
    <AvisoLectura />
    <div className="pros-pagina">
      <div className="pros-cabecera">
        <div>
          <p className="wa-migas"><Link href="/comercial/prospectos">Prospectos</Link> › {titulo}</p>
          <div className="pros-titulo">
            <h1>{titulo}</h1>
            <span className={`pros-pildora ${claseTemperatura(p.temperatura)}`}>{nombreTemperatura(p.temperatura)}</span>
          </div>
          <p className="wa-subtitulo">
            {[p.pais, p.ciudad, `${p.origen === 'whatsapp' ? 'desde WhatsApp' : nombreOrigen(p.origen).toLowerCase()} el ${fechaCorta(p.creado_en)}`,
              responsable ? `responsable ${responsable}` : 'sin responsable'].filter(Boolean).join(' · ')}
          </p>
        </div>
        <div className="pros-cabecera-acciones">
          {p.conversacion_id && <Link className="boton secundario" href={`/comercial/whatsapp?c=${p.conversacion_id}`}>Abrir WhatsApp</Link>}
          {/* B4: registrar una llamada de este prospecto (perdida → «Devolver llamada»; pidió precio → solicitud). */}
          <RegistrarLlamada prospecto={p.id} conversacion={p.conversacion_id} nombre={principal?.nombre ?? p.empresa}
            numero={principal?.telefono ? principal.telefono.replace(/\D/g, '') || null : null} />
          {!p.comercial_id && esAbierto(p.estado) && (
            <form action={tomarProspecto}><input type="hidden" name="id" value={p.id} /><button className="boton secundario">Tomar</button></form>
          )}
          {p.estado !== 'perdido' && p.estado !== 'ganado' && (
            <details className="pros-perdido">
              <summary className="boton secundario">Perdido</summary>
              <div className="pros-ventana">
                <h2>¿Por qué se perdió?</h2>
                <FormularioAccion accion={marcarPerdido} boton="Marcar perdido" claseBoton="boton pros-boton-cafe" cancelar>
                  <input type="hidden" name="id" value={p.id} />
                  <fieldset className="pros-motivos">
                    <legend className="solo-lector">Motivo</legend>
                    {MOTIVOS.map((m) => <label key={m.id}><input type="radio" name="motivo" value={m.id} required /> <span>{m.nombre}</span></label>)}
                  </fieldset>
                  <label>Nota (opcional)<textarea name="nota_perdido" rows={2} maxLength={300} placeholder="Precio de la competencia, a quién compró…" /></label>
                </FormularioAccion>
                <p className="wa-ayuda">Se puede reabrir. A los {DIAS_PERDIDO} días sin movimiento pasa solo a «Perdido: sin respuesta».</p>
              </div>
            </details>
          )}
          {p.estado !== 'perdido' && (p.empresa
            ? <BotonCotizar id={p.id} yaCliente={!!cliente} />
            : <span className="wa-ayuda">Anote la empresa para poder cotizar.</span>)}
        </div>
      </div>

      {quieto && <div className="wa-franja rojo">⚠ {dias} días sin movimiento. A los {DIAS_PERDIDO} pasa solo a «Perdido: sin respuesta».</div>}
      {duplicados.length > 0 && (
        <div className="wa-franja aviso">
          Posible duplicado: {duplicados.map((d, i) => (
            <span key={`${d.tipo}-${d.id}`}>{i > 0 && ' · '}{d.tipo === 'cliente' ? 'cliente ' : 'prospecto '}
              {d.tipo === 'prospecto' ? <Link href={`/comercial/prospectos/${d.id}`}>{d.nombre}</Link> : <strong>{d.nombre}</strong>}</span>
          ))}. Revise antes de seguir; no se bloquea.
        </div>
      )}

      {p.estado === 'perdido' ? (
        <section className="pros-perdido-aviso">
          <div>
            <strong>Perdido · {nombreMotivo(p.motivo_perdido)}</strong> <span className="gris">desde el {fechaCorta(p.estado_desde)}</span>
            {p.nota_perdido && <p>{p.nota_perdido}</p>}
          </div>
          <form action={cambiarEtapa} className="pros-reabrir">
            <input type="hidden" name="id" value={p.id} />
            <span>Reabrir como</span>
            {(['contactado', 'calificado'] as const).map((e) => <button key={e} name="estado" value={e} className="boton secundario boton-chico">{nombreEtapa(e)}</button>)}
          </form>
        </section>
      ) : (
        <form action={cambiarEtapa} className="pros-pasos" aria-label="Etapa del prospecto">
          <input type="hidden" name="id" value={p.id} />
          {PASOS.map((e, i) => {
            const hecho = i < pasoActual;
            const actual = i === pasoActual;
            const f = hecho || actual ? fechaPaso(e) : null;
            const texto = `${hecho ? '✓ ' : ''}${nombreEtapa(e)}${f ? ` · ${f}` : ''}`;
            // «Cotizado» solo con el botón Cotizar; «Ganado» llega solo con el primer pedido (o a mano).
            return e === 'cotizado' || actual
              ? <span key={e} className={`pros-paso-item${actual ? ' actual' : hecho ? ' hecho' : ''}`} aria-current={actual ? 'step' : undefined}>{texto}</span>
              : <button key={e} name="estado" value={e} className={`pros-paso-item${hecho ? ' hecho' : ''}`} title={`Pasar a ${nombreEtapa(e)}`}>{texto}</button>;
          })}
        </form>
      )}

      <div className="pros-columnas">
        <div className="pros-principal">
          <section className="tarjeta pros-tarjeta">
            <h2>Datos del prospecto</h2>
            <FormularioAccion accion={guardarDatos} boton="Guardar cambios">
              <input type="hidden" name="id" value={p.id} />
              <CamposProspecto p={p} productos={opciones.productos} lugares={opciones.lugares} />
            </FormularioAccion>
          </section>

          <section className="tarjeta pros-tarjeta">
            <div className="pros-tarjeta-cabecera">
              <h2>Contactos</h2>
              <details className="pros-agregar">
                <summary className="boton secundario boton-chico">+ Agregar contacto</summary>
                <FormularioAccion accion={guardarContacto} boton="Guardar contacto" cancelar clase="pros-form-contacto">
                  <input type="hidden" name="prospecto" value={p.id} />
                  <div className="pros-renglon">
                    <label className="ancho">Nombre<input name="nombre" maxLength={80} required /></label>
                    <label>Cargo<input name="cargo" maxLength={60} /></label>
                  </div>
                  <div className="pros-renglon">
                    <label>Teléfono o WhatsApp<input name="telefono" inputMode="tel" maxLength={25} placeholder="+51 987 654 321" /></label>
                    <label className="ancho">Correo<input name="correo" type="email" maxLength={120} /></label>
                  </div>
                  <label className="pros-check"><input type="checkbox" name="principal" value="si" /> Contacto principal</label>
                </FormularioAccion>
              </details>
            </div>
            {contactos.length === 0
              ? <p className="gris">Sin contactos todavía.</p>
              : (
                <ul className="pros-contactos">
                  {contactos.map((c) => (
                    <li key={c.id}>
                      <strong>{c.nombre}</strong>
                      <span className="gris">{c.cargo ?? ''}</span>
                      <span>{[c.telefono ? `${telefonoLegible(c.telefono)}${telConv && c.telefono === telConv.replace(/\D/g, '') ? ' · WhatsApp' : ''}` : null, c.correo].filter(Boolean).join(' · ')}</span>
                      {c.principal ? <span className="pros-pildora verde">Principal</span> : <span />}
                      <form action={quitarContacto}>
                        <input type="hidden" name="contacto" value={c.id} /><input type="hidden" name="prospecto" value={p.id} />
                        <button className="pros-quitar" aria-label={`Quitar a ${c.nombre}`} title="Quitar">×</button>
                      </form>
                    </li>
                  ))}
                </ul>
              )}
          </section>
        </div>

        <aside className="pros-lateral">
          <section className="tarjeta pros-tarjeta tar-proximo">
            <div className="pros-tarjeta-cabecera">
              <h2>Próximo paso</h2>
              <Link href="/comercial/tareas" className="wa-ayuda">Mis tareas</Link>
            </div>
            {tareas.length === 0
              ? <p className={quieto ? 'rojo' : 'gris'}>Sin próximo paso. Anote qué sigue y cuándo.</p>
              : (
                <ul className="tar-lista compacta">
                  {tareas.map((t) => {
                    const vencida = new Date(t.vence_en).getTime() < Date.now();
                    return (
                      <li key={t.id} className={`tar-fila${vencida ? ' atrasada' : ''}`}>
                        <span className="tar-hora">{cuandoTarea(t.vence_en)}</span>
                        <div className="tar-texto">
                          <strong>{t.titulo}</strong>
                          {t.responsable_id !== yo && <small>{nombreDe(t.responsable_id)}</small>}
                        </div>
                        {t.responsable_id === yo && (
                          <div className="tar-acciones">
                            <Link className="boton boton-chico" href={`/comercial/tareas?t=${t.id}`}>Hecha…</Link>
                            <form action={posponerTarea}>
                              <input type="hidden" name="id" value={t.id} /><input type="hidden" name="minutos" value="60" />
                              <input type="hidden" name="prospecto_id" value={p.id} />
                              <button className="boton secundario boton-chico">+1 h</button>
                            </form>
                          </div>
                        )}
                      </li>
                    );
                  })}
                </ul>
              )}
            {esAbierto(p.estado) || p.estado === 'cotizado' ? (
              <details className="pros-agregar tar-agregar">
                <summary className="boton secundario boton-chico">+ Agregar tarea</summary>
                <FormularioAccion accion={crearTarea} boton="Guardar tarea" cancelar clase="tar-form">
                  <input type="hidden" name="prospecto_id" value={p.id} />
                  <label>Qué hay que hacer<input name="titulo" maxLength={120} required placeholder="Llamar para confirmar la muestra" /></label>
                  <CampoCuando nombre="vence_en" etiqueta="Cuándo" />
                  {asigna && (
                    <label>Para
                      <select name="responsable_id" defaultValue={p.comercial_id ?? yo}>
                        {equipo.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                      </select>
                    </label>
                  )}
                </FormularioAccion>
              </details>
            ) : null}
          </section>

          <section className="tarjeta pros-tarjeta">
            <h2>Responsable</h2>
            <p>{responsable ?? <span className="gris">Sin asignar</span>}{p.comercial_id === yo ? ' (usted)' : ''}</p>
            {asigna && (
              <FormularioAccion accion={asignarProspecto} boton="Cambiar" claseBoton="boton secundario boton-chico" clase="pros-form-linea">
                <input type="hidden" name="id" value={p.id} />
                <select name="usuario" defaultValue={p.comercial_id ?? 'ninguno'} aria-label="Responsable">
                  <option value="ninguno">Sin asignar</option>
                  {equipo.map((m) => <option key={m.id} value={m.id}>{m.nombre}</option>)}
                </select>
              </FormularioAccion>
            )}
            {cliente && <p className="wa-ayuda verde">Ya es cliente: <strong>{(cliente as { razon_social: string }).razon_social}</strong>.</p>}
          </section>

          <section className="tarjeta pros-tarjeta">
            <h2>Historial</h2>
            <ul className="pros-historial">
              {historial.map((h) => (
                <li key={h.id}>{fechaHora(h.momento)} · {nombreDe(h.usuario_id) ? `${nombreDe(h.usuario_id)!.split(' ')[0]}: ` : ''}{h.detalle}</li>
              ))}
            </ul>
          </section>

          <div className="pros-info">
            «Cotizar» crea el cliente con estos datos y contactos (o usa el que ya tiene ese NIT), une sus conversaciones de WhatsApp y abre una cotización nueva con producto, volumen e Incoterm ya puestos. El prospecto pasa a Cotizado y a Ganado con su primer pedido.
          </div>
        </aside>
      </div>
    </div>
    </>
  );
}
