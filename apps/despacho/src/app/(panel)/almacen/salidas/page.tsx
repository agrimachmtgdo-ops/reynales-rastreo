import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { avisoSinAcceso, EnlacePantalla } from '@/componentes/AccesoPantalla';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import ExpedienteSalida from '@/componentes/ExpedienteSalida';
import { FormularioEvidencia, FormularioSalida } from '@/componentes/SalidaIrregular';
import { cerrarSalida, tomarSalida } from '@/app/porteria/salidas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { hoyLaPaz } from '@/lib/erp';
import { contiene } from '@/lib/existencias';
import { antiguedad, ESTADO_SALIDA, type SalidaPorRegularizar } from '@/lib/calidadSalidas';
import ArchivoErp from '../../erp/ArchivoErp';
import { Chip } from '../../erp/Controles';
import { ComoFunciona, Encabezado, FaltaMigracion } from '../../erp/Pestanas';

export const dynamic = 'force-dynamic';
const TITULO = 'Salidas por regularizar';
const RUTA = '/almacen/salidas';

/** Logística y Almacén › Salidas sin autorización: su expediente y su único pendiente, hasta el cierre documentado. */
export default async function PaginaSalidas({ searchParams }: { searchParams: Promise<{ q?: string; ver?: string }> }) {
  const sinAcceso = await avisoSinAcceso(RUTA);
  if (sinAcceso) return sinAcceso;
  const q = await searchParams;
  const cerradas = q.ver === 'regularizadas';
  const supabase = await crearClienteServidor();
  const { data, error } = await supabase.rpc('salidas_irregulares_lista', { p_ver: cerradas ? 'regularizadas' : 'pendientes' });
  if (error) return <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>;
  const filas = ((data ?? []) as SalidaPorRegularizar[]).filter((s) => contiene(q.q, s.placa, s.conductor, s.documento_viaje));
  const hoy = hoyLaPaz();
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Camiones y ventas locales que salieron sin autorización o sin marca de Portería.">
        <Link className="boton secundario erp-boton-link" href="/porteria">Portería</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Cada salida tiene un solo pendiente. Regularizar documenta lo que pasó: no autoriza la salida, no cambia el registro original ni mueve inventario.</p>
        <p>«Sin registro» es un cálculo: un viaje que figura en ruta hace más de 12 horas y nadie marcó en Portería, o una salida anterior a este registro. Se registra desde aquí con su hora real.</p>
        <p>Portería registra y adjunta. Logística, Almacén, Producción o Gerencia toman el pendiente. Lo cierra Gerencia o el administrador, nunca quien marcó la salida, y solo con evidencia y documento.</p>
      </ComoFunciona>
      <nav className="exi-casos" aria-label="Estado">
        <Link href={RUTA} aria-current={cerradas ? undefined : 'page'}>Pendientes</Link>
        <Link href={`${RUTA}?ver=regularizadas`} aria-current={cerradas ? 'page' : undefined}>Regularizadas</Link>
      </nav>
      <form className="erp-filtros-cartera" action={RUTA} role="search">
        {cerradas ? <input type="hidden" name="ver" value="regularizadas" /> : null}
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Placa, conductor o misión" aria-label="Placa, conductor o misión" />
        <button className="boton secundario boton-chico">Buscar</button>
      </form>
      {filas.length === 0 && <section className="erp-tarjeta"><p className="erp-vacio">{q.q ? 'Nada con esa búsqueda.' : cerradas ? 'Todavía no hay salidas regularizadas.' : 'No hay salidas por regularizar.'}</p></section>}
      {filas.map((s) => (
        <section key={s.id ?? s.asignacion_id} className="erp-tarjeta" aria-label={`Salida de ${s.placa ?? 'sin placa'}`}>
          <div className="erp-tarjeta-cabeza">
            <h2>{s.numero ? `N.º ${s.numero} · ` : ''}{s.placa ?? 'Sin placa'} · {s.asignacion_id
              ? <EnlacePantalla href={`/almacen/${s.asignacion_id}`}>{s.documento_viaje ?? 'Camión'}</EnlacePantalla> : s.documento_viaje}</h2>
            <span><Chip tono={s.calculada || s.fuera_de_plazo ? 'error' : s.estado === 'regularizado' ? 'ok' : 'espera'}>{s.calculada ? 'Sin registro' : ESTADO_SALIDA[s.estado]}</Chip>{s.estado !== 'regularizado' ? ` ${antiguedad(s.dias)}` : ''}</span>
          </div>
          <ExpedienteSalida s={s} />
          {s.calculada && s.asignacion_id && (
            <details className="agregar"><summary>{s.origen === 'anterior' ? 'Abrir su expediente' : 'Registrar con su hora real'}</summary>
              <FormularioSalida asignacion={s.asignacion_id} desde={s.desde} hasta={s.hasta} anterior={s.origen === 'anterior'} /></details>
          )}
          {s.id && s.estado !== 'regularizado' && (
            <details className="agregar"><summary>Agregar evidencia</summary><FormularioEvidencia id={s.id} /></details>
          )}
          {s.id && s.puede_tomar && (
            <details className="agregar"><summary>{s.responsable ? 'Tomar o cambiar el plazo' : 'Tomar el pendiente'}</summary>
              <FormularioAccion accion={tomarSalida.bind(null, s.id)} boton="Queda a mi nombre" clase="formulario-salida">
                <label><span className="etiqueta-campo">Plazo para regularizar <Req /></span><input type="date" name="plazo" required min={hoy} defaultValue={s.plazo ?? ''} /></label>
              </FormularioAccion></details>
          )}
          {s.id && s.puede_cerrar && (
            <details className="agregar"><summary>Cerrar la regularización</summary>
              {s.evidencias.length === 0 ? <p>Primero agregue la evidencia de la salida.</p> : (
                <FormularioAccion accion={cerrarSalida.bind(null, s.id)} boton="Cerrar" clase="formulario-salida">
                  <label><span className="etiqueta-campo">Cómo se regularizó <Req /></span><textarea name="cierre" required minLength={10} maxLength={500} rows={3} /></label>
                  <ArchivoErp carpeta="salidas" nombre="documento" etiqueta="Documento de cierre" ayuda="Adjunte el documento o escriba su referencia." />
                  <label><span className="etiqueta-campo">Referencia del documento</span><input name="referencia" maxLength={200} placeholder="Ej. Acta de regularización y su número" /></label>
                </FormularioAccion>
              )}</details>
          )}
        </section>
      ))}
    </>
  );
}
