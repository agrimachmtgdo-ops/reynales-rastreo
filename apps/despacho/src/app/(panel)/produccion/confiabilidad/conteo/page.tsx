import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { corteCampo } from '@/lib/inventarioCorte';
import { detalleError } from '@/lib/errores';
import { CATEGORIA_CONTEO, METODO_CONTEO, porContar, type ConteoCorte } from '@/lib/confiabilidad';
import { abrirConteo, anotarPartida, terminarConteo } from './acciones';
import '../../mezcla/mezcla.css';
import '../confiabilidad.css';

export const dynamic = 'force-dynamic';
const k = (n: number | null | undefined) => (n == null ? '—' : Math.round(Number(n)).toLocaleString('es-BO'));
const s = (n: number | null | undefined) => (n == null ? '—' : Math.round(Number(n)) === 0 ? '0' : `${Number(n) > 0 ? '+' : '−'}${k(Math.abs(Number(n)))}`);
const ESTADO = { abierto: 'Abierto', cerrado: 'Cerrado', anulado: 'Anulado' } as Record<string, string>;

/** Conteo físico general con hora de corte. Se anota a ciegas y se compara al cerrar. Nunca ajusta existencias. */
export default async function PaginaConteoFisico({ searchParams }: { searchParams: Promise<{ id?: string }> }) {
  const { id } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veBalance && !permisos.operaPlanta) redirect('/produccion');
  const { data, error } = await supabase.rpc('conteo_corte_ver', { p_conteo: id && /^[0-9a-f-]{36}$/i.test(id) ? id : null });
  const v = data as ConteoCorte | null;
  const c = v?.conteo ?? null, abierto = c?.estado === 'abierto', falta = v ? porContar(v) : null;
  const hayAbierto = v?.anteriores.some((x) => x.estado === 'abierto');
  return (<><AvisoLectura />
    <section className="rp-pagina mz cf"><div className="rp-cabecera"><p className="rp-migas"><Link href="/produccion/confiabilidad">Confiabilidad</Link> › <span>Conteo físico</span></p><h1>Conteo físico con hora de corte</h1>
      <p className="rp-bajada">Anote lo contado sin mirar los libros. La comparación aparece al cerrar el conteo. No cambia ninguna existencia.</p></div>
      {error || !v ? <div className="mensaje-error">{error?.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div> : (<>
        {permisos.veBalance && !hayAbierto && (
          <section className="mz-tarjeta"><h2>Abrir un conteo</h2><p className="mz-gris">Elija la hora en que se detuvieron los movimientos. Antes de abrirlo, registre los envasados, cargas y recepciones hechos hasta esa hora.</p>
            <FormularioAccion accion={abrirConteo} boton="Abrir conteo" clase="cf-conteo-form">
              <label>Fecha y hora de corte *<input type="datetime-local" name="corte" required defaultValue={corteCampo(new Date())} max={corteCampo(new Date())} /></label>
              <label>Nota<input name="nota" maxLength={300} placeholder="Ej. Conteo general de fin de mes" /></label>
            </FormularioAccion></section>)}
        {c && (<section className="mz-tarjeta"><div className="mz-cabeza"><h2>Corte del {fechaHoraBo(c.corte)}</h2><span className={`mz-sello ${abierto ? 'oro' : c.estado === 'cerrado' ? 'verde' : ''}`}>{ESTADO[c.estado]}</span></div>
          {c.nota && <p className="mz-gris">{c.nota}</p>}
          {abierto && falta && (falta.silos.length + falta.lotes.length > 0 ? (
            <FormularioAccion accion={anotarPartida.bind(null, c.id)} boton="Anotar" clase="cf-conteo-form">
              <label>Qué se contó *<select name="ubicado" required defaultValue=""><option value="" disabled>Elija</option>
                {falta.silos.length > 0 && <optgroup label="Silos y ubicaciones (en kg)">{falta.silos.map((x) => <option key={x.id} value={`silo:${x.id}`}>{x.nombre}{x.detalle ? ` · ${x.detalle}` : ''}</option>)}</optgroup>}
                {falta.lotes.length > 0 && <optgroup label="Sacos y big bags (en unidades)">{falta.lotes.map((x) => <option key={x.id} value={`lote:${x.id}`}>{x.nombre} · {x.detalle}{x.ubicacion ? ` · ${x.ubicacion}` : ''}</option>)}</optgroup>}</select></label>
              <label>Cantidad contada *<input name="cantidad" required inputMode="decimal" autoComplete="off" placeholder="Kg en silos; unidades en sacos" /></label>
              <label>Cómo se midió *<select name="metodo" required defaultValue=""><option value="" disabled>Elija</option>{Object.entries(METODO_CONTEO).map(([x, t]) => <option key={x} value={x}>{t}</option>)}</select></label>
              <label>Quién contó *<input name="responsable" required minLength={3} maxLength={80} /></label>
              <label>Lugar<input name="ubicacion" maxLength={80} placeholder="Ej. Nave 1, estiba 3" /></label>
              <label>Nota<input name="nota" maxLength={300} placeholder="Ej. 4 sacos rotos aparte" /></label>
            </FormularioAccion>) : <p className="mz-gris">Todas las ubicaciones están contadas.</p>)}
          {abierto && falta && falta.silos.length + falta.lotes.length > 0 && <p className="mz-gris">Faltan {falta.silos.length} silos y {falta.lotes.length} lotes en sacos o big bags. Si una ubicación está vacía, anote 0.</p>}
          {v.partidas.length > 0 && (<div className="mz-tabla"><table>
            <thead><tr><th>Ubicación</th><th>Tipo</th><th className="num">Contado</th>{!abierto && <><th className="num">En libros</th><th className="num">Diferencia</th></>}<th>Medición</th><th>Contó</th></tr></thead>
            <tbody>{v.partidas.map((p) => <tr key={p.id}><td><strong>{p.nombre}</strong><small>{[p.producto, p.ubicacion].filter(Boolean).join(' · ')}</small></td><td>{CATEGORIA_CONTEO[p.categoria] ?? p.categoria}</td>
              <td className="num"><strong>{k(p.contado_kg)} kg</strong>{p.unidades != null ? <small>{k(p.unidades)} unidades</small> : null}</td>
              {!abierto && <><td className="num">{k(p.teorico_kg)}</td><td className="num">{s(p.diferencia_kg)}</td></>}
              <td>{METODO_CONTEO[p.metodo]}{p.nota ? <small>{p.nota}</small> : null}</td><td>{p.responsable}<small>{fechaHoraBo(p.registrado_en)}</small></td></tr>)}</tbody></table></div>)}
          {abierto && permisos.veBalance && (<>
            {v.partidas.length > 0 && <FormularioAccion accion={terminarConteo.bind(null, c.id, false)} boton="Cerrar y comparar" clase="cf-cerrar" confirmar="Al cerrar ya no se puede anotar. ¿Cerrar el conteo?"><span className="mz-gris">Las diferencias quedan por investigar; no se ajusta ningún saldo.</span></FormularioAccion>}
            <details><summary>Anular este conteo</summary><FormularioAccion accion={terminarConteo.bind(null, c.id, true)} boton="Anular conteo" claseBoton="boton peligro" clase="cf-conteo-form"><label>Motivo *<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></details></>)}
        </section>)}
        {v.aparte.length > 0 && <section className="mz-tarjeta"><h2>Mercadería que no se cuenta en planta</h2>
          <p className="mz-gris">Ya se descontó de su lote al cargarla. Si un camión sigue en el patio, no sume sus sacos al conteo.</p>
          <div className="mz-tabla"><table><thead><tr><th>Misión</th><th>Situación</th><th className="num">Kilogramos</th></tr></thead>
            <tbody>{v.aparte.map((x) => <tr key={`${x.situacion}-${x.mision}`}><td>{x.mision}</td><td>{x.situacion === 'cargado' ? 'Cargado, pendiente de salida' : 'En tránsito'}</td><td className="num">{k(x.kg)}</td></tr>)}</tbody></table></div></section>}
        {v.anteriores.length > 1 && <section className="mz-tarjeta"><h2>Conteos</h2><ul className="mz-lista">{v.anteriores.map((x) => <li key={x.id}><Link href={`/produccion/confiabilidad/conteo?id=${x.id}`}>{fechaHoraBo(x.corte)}</Link> · {ESTADO[x.estado]}</li>)}</ul></section>}
      </>)}
    </section></>);
}
