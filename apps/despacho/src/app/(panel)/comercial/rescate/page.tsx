import AvisoLectura from '@/componentes/AvisoLectura';
import { detalleError } from '@/lib/errores';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaLaPaz, horaLaPaz, telefonoLegible } from '@/lib/whatsapp';
import { RESULTADOS_RESCATE, duracion, esFecha, sumarDias } from '@/lib/atencionComercial';
import { registrarRescate } from '../whatsapp/accionesAtencion';
import PestanasAtencion from '../atencion/Pestanas';

export const dynamic = 'force-dynamic';

type Pendiente = {
  tarea: string; responsable: string; nombre: string; chat: string | null; proforma: string | null;
  accion: string; vence: string; minutos: number | string; alerta: string;
};
type Consulta = {
  conversacion_id: string; contacto: string | null; telefono: string | null; archivada: boolean; fecha_consulta: string; texto: string | null;
  respondida_en: string | null; minutos_laborales: number | string | null; situacion: 'sin_respuesta' | 'tardia'; producto: string | null;
  resultado: string | null; nota: string | null; registrado_por: string | null; registrado_en: string | null;
};
const PRODUCTOS = ['Harina integral', 'Harina', 'Soya'];
const fecha = (iso: string) => fechaLaPaz(iso).split('-').reverse().join('/');

/**
 * B6 · Comercial → Rescate: consultas antiguas de precio o producto sin respuesta (o respondidas después de 24 h de
 * atención). Por cada una: abrir la conversación y registrar el resultado. No hay botón de envío: se responde como siempre.
 */
export default async function PaginaRescate({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.vePrecios) {
    return <><AvisoLectura /><section className="tarjeta"><h1>Rescate de consultas</h1><p>Solo administración, gerencia y comercial.</p><Link href="/">Volver al tablero</Link></section></>;
  }
  const hoy = fechaLaPaz(new Date().toISOString());
  const desde = esFecha(sp.desde) ? sp.desde : sumarDias(hoy, -180);
  const hasta = esFecha(sp.hasta) && sp.hasta >= desde ? sp.hasta : hoy;
  const producto = sp.prod && (PRODUCTOS.includes(sp.prod) || sp.prod === 'otro') ? sp.prod : '';
  const pendientes = sp.ver !== 'todas';
  const gerencia = permisos.esAdmin || permisos.perfiles.includes('gerencia');
  const de = gerencia && sp.de ? sp.de : null;
  const [{ data, error }, { data: filas, error: fallo }] = await Promise.all([
    supabase.rpc('wa_rescate_consultas', { p_desde: desde }),
    supabase.rpc('comercial_recuperacion'),
  ]);
  const cartera = ((filas ?? []) as Pendiente[]).filter((c) => !de || c.responsable === de);
  const titulos = new Map<string, string>();
  for (let i = 0; i < cartera.length; i += 80) {
    const { data: tareas } = await supabase.from('tareas_comerciales').select('id,titulo')
      .in('id', cartera.slice(i, i + 80).map((c) => c.tarea));
    for (const t of tareas ?? []) titulos.set(t.id, t.titulo);
  }
  const todas = ((data ?? []) as Consulta[]).filter((c) => fechaLaPaz(c.fecha_consulta) <= hasta);
  const lista = todas
    .filter((c) => !producto || (producto === 'otro' ? !c.producto : c.producto === producto))
    .filter((c) => !pendientes || !c.resultado);

  return (
    <>
    <AvisoLectura />
    <div className="ac-pagina" style={{ gridTemplateColumns: 'minmax(0, 1fr)' }}>
      <p className="wa-migas"><Link href="/comercial/whatsapp">WhatsApp comercial</Link> › Rescate</p>
      <h1>Rescate de consultas</h1>
      <PestanasAtencion actual="rescate" />
      <section className="tarjeta ac-casos" aria-labelledby="seguimiento">
        <h2 id="seguimiento">Oportunidades con seguimiento vencido <span>{fallo ? '—' : cartera.length}</span></h2>
        <p className="wa-ayuda">Primero las consultas sin respuesta, luego pedidos, precios, proformas e información. El tiempo de atraso se mide en horario laboral. Los filtros del historial se aplican más abajo.</p>
        {de && <p><Link href="/comercial/rescate">Ver todos los responsables</Link></p>}
        {fallo ? <p className="mensaje-error">No se pudo consultar el seguimiento. Actualice la página.</p> :
          cartera.length === 0 ? <p className="wa-ayuda">Sin seguimientos vencidos en esta selección.</p> : (
          <>
            <p className="ac-cifras">
              <strong className="rojo">{cartera.filter((c) => c.alerta === 'Revisión gerencial').length} para revisión gerencial</strong>
              <span>{cartera.filter((c) => c.alerta === 'Aviso de WhatsApp').length} con aviso previo de WhatsApp</span>
              <span>{cartera.filter((c) => c.proforma).length} proformas</span>
            </p>
            <ul className="ac-lista-casos">
              {cartera.map((c) => (
                <li key={c.tarea} style={{ overflowWrap: 'anywhere' }}>
                  <strong>{c.accion}</strong>
                  <span>{titulos.get(c.tarea) ?? (c.chat ? 'Consulta de WhatsApp' : 'Proforma enviada')}</span>
                  <small>{c.nombre} · Venció el {fecha(c.vence)} a las {horaLaPaz(c.vence)} · {duracion(Number(c.minutos))} de atraso · {c.alerta}</small>
                  <div className="ac-cifras">
                    {c.chat && <Link href={`/comercial/whatsapp?c=${c.chat}`}>Abrir conversación</Link>}
                    {c.proforma && <Link href={`/pedidos/cotizaciones/${c.proforma}`}>Revisar proforma</Link>}
                    <Link href={`/comercial/tareas?de=${c.responsable}&t=${c.tarea}`}>Registrar seguimiento</Link>
                    {gerencia && !de && <Link href={`/comercial/rescate?de=${c.responsable}`}>Ver pendientes de {c.nombre}</Link>}
                  </div>
                </li>
              ))}
            </ul>
          </>
        )}
      </section>
      <h2>Historial de rescate</h2>
      <p className="wa-ayuda">Consultas de precio o producto que quedaron sin respuesta, o que se respondieron después de 24 h de atención. Esta pantalla no envía nada: abra la conversación, responda como siempre y anote aquí el resultado.</p>
      {error ? (
        <div className="mensaje-error">{error.message.includes('does not exist') || error.message.includes('Could not find')
          ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : `No se pudo leer: ${detalleError(error)}`}</div>
      ) : (
        <>
          <form className="ac-filtros" action="/comercial/rescate">
            <label>Desde<input type="date" name="desde" defaultValue={desde} max={hoy} /></label>
            <label>Hasta<input type="date" name="hasta" defaultValue={hasta} max={hoy} /></label>
            <label>Producto
              <select name="prod" defaultValue={producto}>
                <option value="">Todos</option>
                {PRODUCTOS.map((p) => <option key={p} value={p}>{p}</option>)}
                <option value="otro">Sin producto reconocido</option>
              </select>
            </label>
            <label>Mostrar
              <select name="ver" defaultValue={pendientes ? '' : 'todas'}>
                <option value="">Sin resultado anotado</option>
                <option value="todas">Todas</option>
              </select>
            </label>
            <button className="boton secundario">Aplicar</button>
          </form>
          <p className="ac-corte">{lista.length} de {todas.length} consulta{todas.length === 1 ? '' : 's'} del {desde.split('-').reverse().join('/')} al {hasta.split('-').reverse().join('/')} · {todas.filter((c) => c.resultado).length} con resultado anotado.</p>
          {lista.length === 0 ? <p className="wa-ayuda">No hay consultas con este filtro.</p> : (
            <ul className="ac-rescate">
              {lista.map((c) => (
                <li key={`${c.conversacion_id}-${c.fecha_consulta}`}>
                  <div className="ac-llamada-datos">
                    <strong>{c.contacto ?? (c.telefono ? telefonoLegible(c.telefono) : 'Contacto')}</strong>
                    <span className={`ac-estado ${c.situacion === 'sin_respuesta' ? 'perdida' : 'postergada'}`}>
                      {c.situacion === 'sin_respuesta' ? 'Sin respuesta' : `Respondida tarde${c.minutos_laborales != null ? ` (${duracion(Number(c.minutos_laborales))} de atención)` : ''}`}
                    </span>
                    <small>{[`${fecha(c.fecha_consulta)} ${horaLaPaz(c.fecha_consulta)}`, c.producto, c.archivada ? 'archivada' : null, c.telefono ? telefonoLegible(c.telefono) : null].filter(Boolean).join(' · ')}</small>
                    {c.texto && <p className="ac-cita">«{c.texto}»</p>}
                    {c.resultado && (
                      <p className="wa-ayuda">Resultado: {RESULTADOS_RESCATE.find((r) => r.id === c.resultado)?.nombre ?? c.resultado}{c.nota ? ` · ${c.nota}` : ''}{c.registrado_por ? ` · ${c.registrado_por}` : ''}</p>
                    )}
                    <Link href={`/comercial/whatsapp?c=${c.conversacion_id}`}>Abrir la conversación</Link>
                  </div>
                  <details className="ac-accion">
                    <summary className={c.resultado ? 'boton-texto' : 'boton secundario'}>{c.resultado ? 'Cambiar resultado' : 'Registrar resultado'}</summary>
                    <FormularioAccion accion={registrarRescate} boton="Guardar resultado" clase="ac-form" cancelar>
                      <input type="hidden" name="conversacion" value={c.conversacion_id} />
                      <input type="hidden" name="fecha" value={c.fecha_consulta} />
                      <fieldset className="ac-opciones">
                        <legend>Resultado</legend>
                        {RESULTADOS_RESCATE.map((r) => (
                          <label key={r.id}><input type="radio" name="resultado" value={r.id} defaultChecked={c.resultado === r.id} /> {r.nombre}</label>
                        ))}
                      </fieldset>
                      <label>Nota<input name="nota" maxLength={500} defaultValue={c.nota ?? ''} placeholder="Opcional" /></label>
                    </FormularioAccion>
                  </details>
                </li>
              ))}
            </ul>
          )}
        </>
      )}
    </div>
    </>
  );
}
