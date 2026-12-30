import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import AvisoLotes from '@/componentes/AvisoLotes';
import { avisoSinAcceso, EnlacePantalla } from '@/componentes/AccesoPantalla';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { crearClienteServidor } from '@/lib/supabase/server';
import { fechaHoraBo } from '@/lib/fechas';
import { contiene } from '@/lib/existencias';
import { campoDeHora, ESTADO_EXCEPCION, HORAS_EXCEPCION, textoPropio, type ExcepcionCalidad } from '@/lib/calidadSalidas';
import { lotesObjetados, lotesPropios } from '@/lib/calidadSalidasServidor';
import ArchivoErp from '../../erp/ArchivoErp';
import { Chip } from '../../erp/Controles';
import { ComoFunciona, Encabezado, FaltaMigracion } from '../../erp/Pestanas';
import { anularExcepcion, otorgarExcepcion, pedirExcepcion, rechazarExcepcion } from './acciones';

export const dynamic = 'force-dynamic';
const TITULO = 'Excepciones de Calidad';
const RUTA = '/existencias/excepciones';
const uuid = (v?: string) => (v && /^[0-9a-f-]{36}$/i.test(v) ? v : null);

/** Calidad y Almacenes › Excepciones: Gerencia permite un lote sin liberar en un viaje. No libera el lote. */
export default async function PaginaExcepciones({ searchParams }: { searchParams: Promise<{ q?: string; camion?: string; nota?: string }> }) {
  const sinAcceso = await avisoSinAcceso(RUTA);
  if (sinAcceso) return sinAcceso;
  const q = await searchParams;
  const camion = uuid(q.camion), nota = camion ? null : uuid(q.nota);
  const destino = camion ? { asignacion: camion } : nota ? { nota } : null;
  const supabase = await crearClienteServidor();
  const [{ data, error }, objetados] = await Promise.all([supabase.rpc('calidad_excepciones_lista'), destino ? lotesObjetados(supabase, destino) : null]);
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const filas = ((data ?? []) as ExcepcionCalidad[]).filter((x) => contiene(q.q, x.destino, x.lote, x.solicito) && (!camion || x.asignacion_id === camion) && (!nota || x.nota_id === nota));
  // Quien trabajó en un lote no autoriza su excepción: se dice antes de pulsar.
  const propios = await lotesPropios(supabase, filas.filter((x) => x.puede_decidir).map((x) => x.lote_id), 'excepcion');
  const pedibles = (objetados ?? []).filter((l) => l.admite_excepcion && !l.excepcion);
  const cerrados = (objetados ?? []).filter((l) => l.cargado && !l.admite_excepcion);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Permiso de Gerencia para un lote sin liberar en un solo viaje.">
        <Link className="boton secundario erp-boton-link" href="/existencias">Existencias</Link>
      </Encabezado>
      <ComoFunciona>
        <p>La excepción vale para un viaje (o una venta local) y un lote, 24 horas como máximo. Vencida, no sirve para cargar ni para salir. No libera el lote: sigue en su estado y la salida queda marcada con excepción.</p>
        <p>La otorga Gerencia o el administrador, nunca quien la pidió ni quien trabajó en la producción de ese lote. No se edita ni se borra; se anula con motivo. Si el lote cambia de estado, deja de valer.</p>
        <p>Solo cubre la falta del dictamen de Calidad. Un lote rechazado, vencido, en reproceso o con un requisito sanitario sin cumplir (informe del laboratorio, valores dentro de límite, rojo fenol o control físico) no la admite.</p>
        <p>Se pide desde el camión en Preparación y carga, o desde la venta local en Carga local.</p>
      </ComoFunciona>
      {destino && (
        <section className="erp-tarjeta">
          <div className="erp-tarjeta-cabeza"><h2>Pedir una excepción</h2><Link href={RUTA}>Ver todas</Link></div>
          {objetados === null ? <p className="erp-vacio">No se pudo leer qué lotes objeta Calidad. Vuelva a intentar.</p>
            : pedibles.length === 0 ? <p className="erp-vacio">Ningún lote de este despacho necesita una excepción nueva.</p> : (
              <FormularioAccion accion={pedirExcepcion.bind(null, destino)} boton="Pedir a Gerencia" clase="formulario-salida">
                <label><span className="etiqueta-campo">Lote <Req /></span><select name="lote" required defaultValue=""><option value="" disabled>Elija</option>
                  {pedibles.map((l) => <option key={l.lote_id} value={l.lote_id}>{l.codigo} · {l.producto} · {l.causa}{l.cargado ? ' · ya cargado' : ''}</option>)}</select></label>
                <label><span className="etiqueta-campo">Por qué se necesita <Req /></span><textarea name="motivo" required minLength={10} maxLength={500} rows={3} /></label>
              </FormularioAccion>)}
          {nota && <p className="ayuda">En venta local la excepción solo se usa con «Calidad obligatoria» encendida. Apagada, lo no liberado no se carga ni sale.</p>}
          <AvisoLotes titulo="Sin excepción posible" objeciones={cerrados} />
        </section>
      )}
      <form className="erp-filtros-cartera" action={RUTA} role="search">
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Viaje, lote o persona" aria-label="Viaje, lote o persona" />
        <button className="boton secundario boton-chico">Buscar</button>
      </form>
      {filas.length === 0 && <section className="erp-tarjeta"><p className="erp-vacio">{q.q ? 'Nada con esa búsqueda.' : 'No hay excepciones.'}</p></section>}
      {filas.map((x) => {
        const e = ESTADO_EXCEPCION[x.estado];
        return (
          <section key={x.id} className="erp-tarjeta" aria-label={`Excepción ${x.numero}`}>
            <div className="erp-tarjeta-cabeza">
              <h2>N.º {x.numero} · {x.asignacion_id ? <EnlacePantalla href={`/almacen/${x.asignacion_id}`}>{x.destino}</EnlacePantalla> : x.destino} · lote {x.lote}</h2>
              <Chip tono={e.tono}>{e.texto}</Chip>
            </div>
            <dl className="expediente-salida">
              <dt>Lote al pedirla</dt><dd>{x.causa}{x.situacion !== x.causa ? ` · hoy: ${x.situacion ?? 'liberado'}` : ''}</dd>
              <dt>Pidió</dt><dd>{x.solicito ?? 'Sin identificar'} · {fechaHoraBo(x.solicitada_en)} · {x.motivo_solicitud}</dd>
              {x.decidida_en && <><dt>{x.estado === 'rechazada' ? 'Rechazó' : 'Otorgó'}</dt><dd>{x.decidio ?? 'Sin identificar'} · {fechaHoraBo(x.decidida_en)} · {x.motivo}</dd></>}
              {x.condiciones && <><dt>Condiciones</dt><dd>{x.condiciones}</dd></>}
              {(x.referencia || x.evidencia) && <><dt>Respaldo</dt><dd>{x.referencia}{x.referencia && x.evidencia ? ' · ' : ''}{x.evidencia ? <a href={`${RUTA}/archivo/${x.id}`} target="_blank" rel="noreferrer">Documento</a> : null}</dd></>}
              {x.vence_en && <><dt>Vale hasta</dt><dd>{fechaHoraBo(x.vence_en)}</dd></>}
              {x.estado === 'sin_efecto' && <><dt>Sin efecto</dt><dd>El lote cambió de estado o le falta un requisito sanitario.</dd></>}
              {x.usada_en && <><dt>Salió</dt><dd>{fechaHoraBo(x.usada_en)}</dd></>}
              {x.anulada_en && <><dt>Anuló</dt><dd>{x.anulo ?? 'Sin identificar'} · {fechaHoraBo(x.anulada_en)} · {x.motivo_anulacion}</dd></>}
            </dl>
            {x.puede_decidir && (
              <>
                {propios.has(x.lote_id) ? <p className="mensaje-aviso">{textoPropio(propios.get(x.lote_id)!, 'excepcion')}</p> : <details className="agregar"><summary>Otorgar</summary>
                  <FormularioAccion accion={otorgarExcepcion.bind(null, x.id)} boton="Otorgar la excepción" clase="formulario-salida">
                    <label><span className="etiqueta-campo">Motivo <Req /></span><textarea name="motivo" required minLength={10} maxLength={500} rows={2} /></label>
                    <label><span className="etiqueta-campo">Condiciones <Req /></span><textarea name="condiciones" required minLength={5} maxLength={500} rows={2} /></label>
                    <label><span className="etiqueta-campo">Vale hasta ({HORAS_EXCEPCION} horas como máximo) <Req /></span><input type="datetime-local" name="vence_en" required max={campoDeHora(new Date(Date.now() + HORAS_EXCEPCION * 3_600_000).toISOString())} /></label>
                    <ArchivoErp carpeta="excepciones-calidad" nombre="evidencia" etiqueta="Documento" ayuda="Adjunte el documento o escriba su referencia." />
                    <label><span className="etiqueta-campo">Referencia del documento</span><input name="referencia" maxLength={200} /></label>
                  </FormularioAccion></details>}
                <details className="agregar"><summary>Rechazar</summary>
                  <FormularioAccion accion={rechazarExcepcion.bind(null, x.id)} boton="Rechazar" claseBoton="boton secundario" clase="formulario-salida">
                    <label><span className="etiqueta-campo">Motivo <Req /></span><textarea name="motivo" required minLength={10} maxLength={500} rows={2} /></label></FormularioAccion></details>
              </>
            )}
            {x.puede_anular && (
              <details className="agregar"><summary>Anular</summary>
                <FormularioAccion accion={anularExcepcion.bind(null, x.id)} boton="Anular la excepción" claseBoton="boton peligro" clase="formulario-salida">
                  <label><span className="etiqueta-campo">Motivo <Req /></span><textarea name="motivo" required minLength={10} maxLength={500} rows={2} /></label></FormularioAccion></details>
            )}
          </section>
        );
      })}
    </>
  );
}
