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
  const { data, error } = await supabase.rpc('wa_rescate_consultas', { p_desde: desde });
  const todas = ((data ?? []) as Consulta[]).filter((c) => fechaLaPaz(c.fecha_consulta) <= hasta);
  const lista = todas
    .filter((c) => !producto || (producto === 'otro' ? !c.producto : c.producto === producto))
    .filter((c) => !pendientes || !c.resultado);

  return (
    <>
    <AvisoLectura />
    <div className="ac-pagina">
      <p className="wa-migas"><Link href="/comercial/whatsapp">WhatsApp comercial</Link> › Rescate</p>
      <h1>Rescate de consultas</h1>
      <PestanasAtencion actual="rescate" />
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
