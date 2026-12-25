import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { detalleError } from '@/lib/errores';
import { comparar, porTurno, veSimulacionSilos, type RespuestaSimulacion } from '@/lib/rebalse';
import Llenado from './Llenado';
import '../../mezcla/mezcla.css';
import '../../confiabilidad/confiabilidad.css';
import './simulacion.css';

export const metadata = { title: 'Simulación de llenado de silos' };
export const dynamic = 'force-dynamic';

const RUTA = '/produccion/silos/simulacion';
const kilos = (n: number) => `${Math.round(n).toLocaleString('es-BO')} kg`;
const signo = (n: number) => (Math.round(n) === 0 ? 'Igual' : `${n > 0 ? '+' : '−'}${kilos(Math.abs(n))}`);
const reparto = (r: Record<string, number> | null) => Object.entries(r ?? {}).sort().map(([s, k]) => `${s}: ${kilos(k)}`).join(' · ') || 'Ninguno';
const HORA = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/;
/** Instante → valor de datetime-local en hora de La Paz (UTC−4, sin cambio de horario). */
const local = (ms: number) => new Date(ms - 4 * 3600e3).toISOString().slice(0, 16);

export default async function PaginaSimulacion({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const sp = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!veSimulacionSilos(permisos)) redirect('/produccion');
  const desde = HORA.test(sp.desde ?? '') ? sp.desde! : local(Math.floor((Date.now() - 72 * 3600e3) / 3600e3) * 3600e3);
  const hasta = HORA.test(sp.hasta ?? '') ? sp.hasta! : null;
  // Kilos medidos en planta para empezar, uno por silo (k_<id>). Lo que queda en blanco parte del saldo del sistema.
  const medidos = Object.fromEntries(Object.entries(sp).filter(([k, v]) => k.startsWith('k_') && v && /^\d{1,6}$/.test(v)).map(([k, v]) => [k.slice(2), Number(v)]));
  const { data, error } = await supabase.rpc('simular_silos_harina', {
    p_desde: `${desde}:00-04:00`, ...(hasta ? { p_hasta: `${hasta}:00-04:00` } : {}), ...(Object.keys(medidos).length ? { p_inicial: medidos } : {}),
  });
  const r = data as RespuestaSimulacion | null, s = r?.simulacion;
  const cabecera = (
    <div className="rp-cabecera"><p className="rp-migas"><Link href="/produccion/silos">Silos</Link> › <span>Simulación de llenado</span></p><h1>Simulación de llenado por rebalse</h1>
      <p className="rp-bajada">Cómo se habrían llenado los silos con lo registrado. Es solo un cálculo: no mueve existencias ni cambia los turnos.</p></div>
  );
  const consulta = (
    <form className="mz-tarjeta sm-consulta">
      <label>Desde<input type="datetime-local" name="desde" defaultValue={desde} required /></label>
      <label>Hasta<input type="datetime-local" name="hasta" defaultValue={hasta ?? ''} /><small>En blanco: hasta ahora</small></label>
      <button className="boton">Simular</button>
      {s && <details open={Object.keys(medidos).length > 0}><summary>Partir de kilos medidos en planta</summary>
        <div>{s.silos.map((x) => <label key={x.id}>{x.codigo}<input name={`k_${x.id}`} inputMode="numeric" pattern="[0-9]{1,6}" defaultValue={medidos[x.id] ?? ''} placeholder="Según el sistema" /></label>)}</div></details>}
    </form>
  );
  if (error || !r) {
    return <><AvisoLectura /><section className="rp-pagina mz cf sm">{cabecera}{consulta}
      <div className="mensaje-error" role="alert"><strong>No se pudo simular.</strong> {error?.code === 'PGRST202' ? 'Esta función todavía no está habilitada: avise al administrador del sistema.' : detalleError(error)}</div></section></>;
  }
  if (!s) {
    return <><AvisoLectura /><section className="rp-pagina mz cf sm">{cabecera}
      <div className="mensaje-aviso" role="status"><strong>Hay un conteo físico abierto, con corte del {fechaHoraBo(r.conteo_abierto)}.</strong> Se cuenta sin ver los saldos: la simulación vuelve cuando el conteo se cierre.</div></section></>;
  }
  const t = s.total, c = comparar(s, r.sistema), turnos = porTurno(r);
  return (<><AvisoLectura />
    <section className="rp-pagina mz cf sm">{cabecera}{consulta}
      {t.por_ubicar_kg > 0 && <div className="mensaje-error" role="alert"><strong>{kilos(t.por_ubicar_kg)} producidos no cabían en ningún silo.</strong> Suele indicar envasado registrado más tarde de lo que se hizo, o sin registrar. No se cargan a ningún silo.</div>}
      {t.faltante_kg > 0 && <div className="mensaje-aviso" role="status"><strong>Se envasaron {kilos(t.faltante_kg)} más de los que había según el cálculo.</strong> El silo de origen, el saldo de partida o la hora pueden estar mal anotados.</div>}
      {r.avisos.map((a) => <p key={a} className="mensaje-aviso">{a}</p>)}
      <dl className="cf-cifras">
        <div><dt>Había al empezar</dt><dd>{kilos(t.inicial_kg)}</dd></div>
        <div><dt>Se produjo</dt><dd>{kilos(t.producido_kg)}<small>una sola vez, por turno</small></dd></div>
        <div><dt>Se envasó</dt><dd>{kilos(t.envasado_kg)}<small>pasa de granel a producto envasado</small></dd></div>
        <div className="cf-principal"><dt>Queda en los silos</dt><dd>{kilos(t.final_kg)}<small>{fechaHoraBo(s.hasta)}</small></dd></div>
      </dl>
      <Llenado key={`${s.desde}${s.hasta}`} s={s} />
      <div className="mz-tarjeta">
        <h2>Simulación y sistema</h2>
        <p className="mz-gris"><strong>{kilos(c.ubicacion_kg)}</strong> están en otro lugar. {c.cantidad_kg === 0 ? 'La cantidad total es la misma.' : <>En total, la simulación tiene <strong>{signo(c.cantidad_kg)}</strong> que el sistema.</>}</p>
        <div className="mz-tabla"><table className="sm-tabla"><thead><tr><th>Silo</th><th className="num">Simulación</th><th className="num">Sistema</th><th className="num">Diferencia</th><th>Confianza</th></tr></thead>
          <tbody>{c.filas.map((f) => <tr key={f.silo.id}><td data-etiqueta="Silo"><strong>{f.silo.codigo}</strong></td><td className="num" data-etiqueta="Simulación">{kilos(f.silo.final_kg)}</td><td className="num" data-etiqueta="Sistema">{kilos(f.sistema)}</td>
            <td className="num" data-etiqueta="Diferencia">{signo(f.diferencia)}</td><td data-etiqueta="Confianza"><strong className={`sm-${f.silo.confianza}`}>{f.silo.confianza === 'alta' ? 'Alta' : f.silo.confianza === 'media' ? 'Media' : 'Baja'}</strong>{f.silo.motivos.length > 0 && <small>{f.silo.motivos.join('. ')}.</small>}</td></tr>)}
            {t.por_ubicar_kg > 0 && <tr><td data-etiqueta="Silo"><strong>Pendiente de ubicación</strong></td><td className="num" data-etiqueta="Simulación">{kilos(t.por_ubicar_kg)}</td><td className="num" data-etiqueta="Sistema">No lo separa</td><td className="num" /><td data-etiqueta="Confianza">No se ofrece a la venta hasta ubicarla.</td></tr>}
          </tbody></table></div>
      </div>
      <div className="mz-tarjeta">
        <h2>Dónde cayó cada turno</h2>
        {turnos.length === 0 ? <p>No hay producción cargada en este período.</p> : <div className="mz-tabla"><table className="sm-tabla"><thead><tr><th>Turno</th><th className="num">Producción</th><th>Simulación</th><th>Sistema</th></tr></thead>
          <tbody>{turnos.map((x) => <tr key={x.id}><td data-etiqueta="Turno"><strong>{x.nombre}</strong><small>{fechaHoraBo(x.desde)} a {fechaHoraBo(x.hasta)}{x.tarde ? ' · cargado tarde' : ''}{x.completo ? '' : ' · entra solo una parte'}</small></td><td className="num" data-etiqueta="Producción">{kilos(x.kg)}</td>
            <td data-etiqueta="Simulación">{reparto(x.silos)}{x.por_ubicar_kg > 0.5 && <small className="sm-rojo">{kilos(x.por_ubicar_kg)} sin lugar</small>}</td><td data-etiqueta="Sistema">{reparto(x.sistema)}</td></tr>)}</tbody></table></div>}
      </div>
      {s.controles.length > 0 && <div className="mz-tarjeta"><h2>Mediciones en planta</h2>
        <ul className="sm-lista">{s.controles.map((x) => <li key={`${x.silo}${x.en}`}><span><strong>{x.silo}</strong> · {fechaHoraBo(x.en)} · {x.medido_kg === 0 && !x.comprobado ? 'declarado vacío, sin comprobar' : `medido ${kilos(x.medido_kg)}`}</span><span>La simulación tenía {kilos(x.simulado_kg)}</span></li>)}</ul></div>}
      {s.salidas.length > 0 && <details className="mz-tarjeta sm-envasados"><summary><h2>Envasados y de qué harina pudieron salir</h2></summary>
        <p className="mz-gris">En un silo la harina se mezcla. Por eso se nombran todos los orígenes posibles y no se supone que salió primero la más antigua.</p>
        <ul className="sm-lista">{s.salidas.map((x) => <li key={x.id}><span><strong>{x.silo}</strong> · {fechaHoraBo(x.desde)} · {kilos(x.kg)}{x.faltante_kg > 0.5 && <strong className="sm-rojo"> · faltaban {kilos(x.faltante_kg)}</strong>}</span><span>{x.origenes.join(', ') || 'Sin origen registrado'}</span></li>)}</ul></details>}
    </section></>);
}
