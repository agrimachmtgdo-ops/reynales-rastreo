import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaLaPaz, iniciales, momentoCorto, paisDe, resumenMensaje, telefonoLegible } from '@/lib/whatsapp';
import { archivar, archivarInactivas, clasificar, clasificarProspecto } from './acciones';
import Teclas from './Teclas';

export const dynamic = 'force-dynamic';

type Conv = { id: string; telefono: string | null; nombre_perfil: string | null; archivada: boolean; ultimo_entrante_en: string | null; ultimo_saliente_en: string | null };
type Msj = { id: string; direccion: string; origen: string | null; tipo: string; texto: string | null; nombre_archivo: string | null; momento: string };
const UUID = /^[0-9a-f-]{36}$/i;

/** Clasificar conversaciones (W3b, diseño «W3 - clasificar conversaciones»): una por una, con un toque. */
export default async function PaginaClasificar({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Clasificar conversaciones</h1><p>Solo administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  // Saltadas en esta visita (máximo 200, para que la dirección no crezca sin fin).
  const saltar = (sp.saltar ?? '').split(',').filter((x) => UUID.test(x)).slice(-200);
  const hace7 = new Date(Date.now() - 7 * 86400000).toISOString();
  let consulta = supabase.from('wa_conversaciones').select('id, telefono, nombre_perfil, archivada, ultimo_entrante_en, ultimo_saliente_en')
    .is('tipo_contacto', null).order('ultimo_entrante_en', { ascending: false, nullsFirst: false }).order('id').limit(1);
  if (saltar.length) consulta = consulta.not('id', 'in', `(${saltar.join(',')})`);
  const [{ count: total }, { count: sinTipo }, { data: convData, error }, { data: inactivas, error: errInactivas }, { count: unidas }, { data: clientesData }] = await Promise.all([
    supabase.from('wa_conversaciones').select('id', { count: 'exact', head: true }),
    supabase.from('wa_conversaciones').select('id', { count: 'exact', head: true }).is('tipo_contacto', null),
    consulta,
    supabase.rpc('wa_inactivas'),
    supabase.from('wa_conversaciones').select('id', { count: 'exact', head: true }).gte('unida_por_contacto_en', hace7),
    supabase.from('clientes').select('id, razon_social').order('razon_social').limit(1000),
  ]);
  if (error || errInactivas) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Clasificar conversaciones</h1><div className="mensaje-error">No se pudieron leer las conversaciones: {detalleError(error ?? errInactivas)}</div></section></>;
  }
  const conv = ((convData ?? []) as Conv[])[0] ?? null;
  const t = total ?? 0;
  const pendientes = sinTipo ?? 0;
  const hechas = t - pendientes;
  const pct = t ? Math.round((hechas / t) * 100) : 100;
  const nInactivas = ((inactivas ?? []) as unknown[]).length;
  const clientes = (clientesData ?? []) as { id: string; razon_social: string }[];
  const hoy = fechaLaPaz(new Date().toISOString());

  let mensajes: Msj[] = [];
  let nMensajes = 0;
  if (conv) {
    const [{ data: m }, { count }] = await Promise.all([
      supabase.from('wa_mensajes').select('id, direccion, origen, tipo, texto, nombre_archivo, momento').eq('conversacion_id', conv.id).order('momento', { ascending: false }).limit(3),
      supabase.from('wa_mensajes').select('id', { count: 'exact', head: true }).eq('conversacion_id', conv.id),
    ]);
    mensajes = ((m ?? []) as Msj[]).reverse();
    nMensajes = count ?? 0;
  }
  const ultimo = mensajes.at(-1)?.momento ?? conv?.ultimo_entrante_en ?? conv?.ultimo_saliente_en ?? null;
  const pais = paisDe(conv?.telefono ?? null);
  const saltarCon = [...saltar, ...(conv ? [conv.id] : [])].join(',');
  const ocultos = (hecho: string) => (
    <>
      <input type="hidden" name="conversacion" value={conv?.id ?? ''} />
      <input type="hidden" name="saltar" value={saltar.join(',')} />
      <input type="hidden" name="hecho" value={hecho} />
    </>
  );
  const nombre = conv?.nombre_perfil ?? telefonoLegible(conv?.telefono ?? null);

  return (
    <>
    <AvisoLectura />
    <div className="cla-pagina">
      <Teclas />
      <div className="cla-cabecera">
        <div>
          <p className="wa-migas"><Link href="/comercial/whatsapp">WhatsApp comercial</Link> › Clasificar</p>
          <h1>Clasificar conversaciones</h1>
          <p className="wa-subtitulo">Una por una, con un toque. Así la meta de respuesta mide solo a clientes y prospectos.</p>
        </div>
        <div className="cla-avance">
          <strong>{hechas} de {t}</strong>
          <div className="cla-barra" role="progressbar" aria-valuemin={0} aria-valuemax={t} aria-valuenow={hechas} aria-label="Conversaciones clasificadas">
            <span style={{ width: `${pct}%` }} />
          </div>
          <small>{pendientes} sin clasificar</small>
        </div>
      </div>

      {sp.error && <div className="mensaje-error" role="alert">{sp.error}</div>}
      {!sp.error && sp.hecho && <div className="mensaje-ok" role="status">{sp.hecho}</div>}

      {nInactivas > 0 && (
        <div className="cla-franja oro">
          <span>{nInactivas === 1 ? '1 conversación no tiene' : `${nInactivas} conversaciones no tienen`} actividad hace más de 6 meses. Puede archivarlas juntas: quedan en «Archivo (historial)», no se borra nada.</span>
          <FormularioAccion accion={archivarInactivas} boton={`Revisar y archivar ${nInactivas}`} claseBoton="boton secundario boton-chico"
            confirmar={`Se archivarán ${nInactivas} conversaciones sin mensajes hace más de 6 meses. No se borra nada y vuelven solas a la bandeja si escriben de nuevo. ¿Continuar?`}>
            <span />
          </FormularioAccion>
        </div>
      )}

      {!conv ? (
        <section className="tarjeta cla-vacio">
          <h2>{pendientes === 0 ? 'No quedan conversaciones por clasificar' : 'Saltó todas las que quedaban'}</h2>
          <p className="wa-ayuda">{pendientes === 0 ? 'Las nuevas se clasifican desde la bandeja al atenderlas.' : `Quedan ${pendientes} sin clasificar.`}</p>
          {pendientes > 0 && <Link className="boton secundario" href="/comercial/whatsapp/clasificar">Empezar de nuevo</Link>}
          <Link href="/comercial/whatsapp">Volver a la bandeja</Link>
        </section>
      ) : (
        <div className="cla-columnas">
          <section className="tarjeta cla-conversacion">
            <div className="cla-quien">
              <span className="wa-avatar" aria-hidden="true">{iniciales(conv.nombre_perfil, conv.telefono)}</span>
              <div>
                <strong>{nombre}</strong>
                <small>{[telefonoLegible(conv.telefono), pais, ultimo ? `último mensaje ${momentoCorto(ultimo, hoy)}` : null, `${nMensajes} ${nMensajes === 1 ? 'mensaje' : 'mensajes'}`, conv.archivada ? 'historial' : null].filter(Boolean).join(' · ')}</small>
              </div>
            </div>
            <div className="cla-mensajes">
              {mensajes.length === 0 && <p className="wa-ayuda">Sin mensajes guardados.</p>}
              {mensajes.map((m) => (
                <div key={m.id} className={`cla-burbuja ${m.direccion === 'saliente' ? 'saliente' : ''}`}>
                  <span>{resumenMensaje({ ...m, direccion: 'entrante' })}</span>
                  <small>{momentoCorto(m.momento, hoy)}{m.direccion === 'saliente' ? ` · ${m.origen === 'panel' ? 'panel' : 'celular'}` : ''}</small>
                </div>
              ))}
            </div>
            <p className="wa-ayuda">Se muestran los 3 últimos mensajes. <Link href={`/comercial/whatsapp?c=${conv.id}`}>Abrir la conversación completa</Link> en la bandeja.</p>
          </section>

          <section className="tarjeta cla-opciones" aria-label="¿Quién es?">
            <h2>¿Quién es?</h2>
            <form action={clasificarProspecto}>
              {ocultos('Prospecto creado. Siguiente conversación.')}
              <input type="hidden" name="telefono" value={conv.telefono ?? ''} />
              <button className="cla-opcion destacada" data-tecla="1">
                <span className="cla-icono" aria-hidden="true">◎</span>
                <span><strong>Prospecto</strong><small>Crea su ficha{pais ? ` (${pais})` : ''}; se completa después en Prospectos</small></span>
                <kbd>1</kbd>
              </button>
            </form>
            <form action={clasificar} className="cla-opcion cla-cliente">
              {ocultos('Unida al cliente; el número quedó como su contacto.')}
              <input type="hidden" name="tipo" value="cliente" />
              <span className="cla-icono" aria-hidden="true">▣</span>
              <label>
                <strong>Cliente</strong>
                <small>Elegir cliente; el número queda como su contacto</small>
                <select name="cliente" defaultValue="" data-tecla="2" required aria-label="Cliente">
                  <option value="" disabled>Elegir cliente…</option>
                  {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
                </select>
              </label>
              <span className="cla-cliente-pie"><kbd>2</kbd><button className="boton boton-chico">Unir</button></span>
            </form>
            {([['proveedor', 'Proveedor', '▣', '3'], ['transportista', 'Transportista o chofer', '⛟', '4'], ['interno', 'Interno (personal)', '☺', '5'], ['otro', 'Otro', '⋯', '6']] as const).map(([tipo, rotulo, icono, tecla]) => (
              <form key={tipo} action={clasificar}>
                {ocultos(`Marcada como ${rotulo.toLowerCase()}. Siguiente conversación.`)}
                <input type="hidden" name="tipo" value={tipo} />
                <button className="cla-opcion" data-tecla={tecla}>
                  <span className="cla-icono" aria-hidden="true">{icono}</span>
                  <span><strong>{rotulo}</strong></span>
                  <kbd>{tecla}</kbd>
                </button>
              </form>
            ))}
            <div className="cla-pie">
              {!conv.archivada ? (
                <form action={archivar}>
                  {ocultos('Archivada. Siguiente conversación.')}
                  <button className="boton secundario boton-chico">Archivar</button>
                </form>
              ) : <span className="wa-ayuda">Ya está en el archivo (historial).</span>}
              <Link className="cla-saltar" href={`/comercial/whatsapp/clasificar?saltar=${saltarCon}`}>Saltar →</Link>
            </div>
            <p className="wa-ayuda">En computadora también con las teclas 1 a 6 (la 2 abre la lista de clientes). Al elegir pasa sola a la siguiente.</p>
          </section>
        </div>
      )}

      <div className="cla-franja verde">
        <span>Cuando escribe un número que ya es contacto de un cliente, la conversación se une sola a ese cliente y va a su comercial. {unidas ? `Esta semana se unieron solas ${unidas}.` : 'Esta semana todavía ninguna.'} Los contactos de cada cliente se cargan en Catálogos → Clientes.</span>
      </div>
    </div>
    </>
  );
}
