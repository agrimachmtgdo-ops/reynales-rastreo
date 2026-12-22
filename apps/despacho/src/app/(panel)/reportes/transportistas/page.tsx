import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { notFound } from 'next/navigation';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { armarResumen, type FilaResumen } from '@/lib/evaluacionResumen';
import {
  INDICADORES, MARGEN_PRECIO, rutaDe, MINIMO_VIAJES, MINIMO_VIAJES_ESTADO, PUNTAJE_ATENCION, PUNTAJE_CUMPLE, VENTANA_DIAS,
  type EstadoServicio as Estado, type MetasServicio, type Tramo,
} from '@/lib/evaluacion';
import { formatoBs } from '@/lib/costos';
import { formatoFecha } from '@/lib/pedidos';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import EstadoServicio from '@/componentes/EstadoServicio';
import { formatoPuntaje, leerFiltrosEvaluacion, parametrosEvaluacion, pctEntero, textoIndicador, variacion } from './filtros';

export const dynamic = 'force-dynamic';

const NOMBRE_TRAMO: Record<Tramo, string> = { 1: 'Tramo 1 · fábrica', 2: 'Tramo 2 · desde transbordo' };
const TARJETAS: { estado: Estado; titulo: string; detalle: string }[] = [
  { estado: 'cumple', titulo: `Cumple · ${PUNTAJE_CUMPLE} o más`, detalle: 'Mantener o darles más viajes' },
  { estado: 'atencion', titulo: `Atención · ${PUNTAJE_ATENCION} a ${PUNTAJE_CUMPLE}`, detalle: 'Conversar con datos en la reunión mensual' },
  { estado: 'no_cumple', titulo: `No cumple · bajo ${PUNTAJE_ATENCION}`, detalle: 'Darle menos viajes' },
  { estado: 'pocos_datos', titulo: `Pocos datos · menos de ${MINIMO_VIAJES_ESTADO} viajes`, detalle: 'Se ve el valor, sin estado ni puesto' },
];
const textoDif = (d: number | null) => (d === null ? null : Math.abs(d) < 0.005 ? 'igual que los demás en sus rutas' : `${Math.round(Math.abs(d) * 100)} % más ${d > 0 ? 'caro' : 'barato'} que los demás en sus rutas`);

function Puntaje({ f }: { f: FilaResumen }) {
  const v = variacion(f.puntaje, f.anterior);
  if (f.puntaje === null) return <span className="ayuda-campo">sin puntaje</span>;
  if (f.estado === 'pocos_datos') return <><strong className="puntaje-gris">{formatoPuntaje(f.puntaje)}</strong> <span className="ayuda-campo">valor sin estado</span></>;
  return (
    <span className="puntaje-barra">
      <strong className={`puntaje-${f.estado}`}>{formatoPuntaje(f.puntaje)}</strong>
      <span className={`barra-puntaje barra-${f.estado}`} aria-hidden><span style={{ width: `${Math.max(2, Math.min(100, f.puntaje))}%` }} /></span>
      {v && <span className={`variacion ${v.startsWith('▼') ? 'baja' : 'sube'}`} title={`Frente a los ${VENTANA_DIAS} días anteriores`}>{v}</span>}
    </span>
  );
}

function Fila({ f, tramo, q, veCostos }: { f: FilaResumen; tramo: Tramo; q: string; veCostos: boolean }) {
  const indicadores = INDICADORES.filter((i) => i.peso[tramo] > 0);
  const dif = veCostos ? textoDif(f.costo?.difRuta ?? null) : null;
  return (
    <tr className={f.estado === 'no_cumple' ? 'fila-no-cumple' : undefined}>
      <td data-etiqueta="Puesto" className="numero">{f.puesto ?? '—'}</td>
      <td data-etiqueta="Transportista">
        <Link href={`/reportes/transportistas/${f.transportista_id}?${q}`}><strong>{f.transportista}</strong></Link>
        <span className="sub-celda">{f.viajes} {f.viajes === 1 ? 'viaje' : 'viajes'}</span>
      </td>
      <td data-etiqueta="Puntaje"><Puntaje f={f} /></td>
      {indicadores.map((def) => {
        const ind = f.indicadores.find((x) => x.id === def.id)!;
        const t = textoIndicador(ind);
        return (
          <td key={def.id} data-etiqueta={def.nombre} className="numero">
            <span className={ind.color ? `valor-${ind.color}` : undefined}>{t.valor}</span>
            {t.detalle && <span className="sub-celda">{t.detalle}</span>}
          </td>
        );
      })}
      <td data-etiqueta="Estado"><EstadoServicio estado={f.estado} /></td>
      <td data-etiqueta="Acción sugerida"><strong>{f.accion}</strong>
        {f.estado === 'pocos_datos' && f.viajes < MINIMO_VIAJES_ESTADO && <span className="sub-celda">faltan {MINIMO_VIAJES_ESTADO - f.viajes} viajes</span>}
        {f.estado === 'cumple' && dif && <span className="sub-celda">{dif}</span>}
        {f.riesgos.length > 0 && <span className="sub-celda texto-alerta">{f.riesgos.map((r) => r.texto).join(' · ')}</span>}
      </td>
    </tr>
  );
}

function ComoVale({ metas }: { metas: MetasServicio }) {
  const ej = metas.transito;
  const pisos = INDICADORES.map((i) => `${i.nombre.toLowerCase()} ${pctEntero(metas[i.id].piso)}`).join(' · ');
  const metasT = INDICADORES.map((i) => `${i.nombre.toLowerCase()} ${pctEntero(metas[i.id].meta)}`).join(' · ');
  return (
    <div className="rejilla-evaluacion">
      <section className="tarjeta">
        <h2 style={{ marginTop: 0 }}>Cómo vale cada indicador</h2>
        <p className="ayuda">De 0 en el piso a 100 en la meta, en línea recta. Ejemplo: tránsito a tiempo, piso {pctEntero(ej.piso)} %, meta {pctEntero(ej.meta)} %.</p>
        <div className="escala-indicador" aria-hidden><span className="rojo" /><span className="dorado" /><span className="verde" /></div>
        <p className="ayuda" style={{ display: 'flex', justifyContent: 'space-between', gap: 8 }}>
          <span className="valor-rojo">0 · hasta {pctEntero(ej.piso)} %</span>
          <span>{pctEntero((ej.piso + ej.meta) / 2)} % vale 50</span>
          <span className="valor-verde">{pctEntero(ej.meta)} % o más vale 100</span>
        </p>
        <p className="ayuda" style={{ marginBottom: 0 }}>Pisos: {pisos}.<br />Metas: {metasT}.</p>
      </section>
      <section className="tarjeta">
        <h2 style={{ marginTop: 0 }}>Qué cuenta en cada tramo</h2>
        {([1, 2] as Tramo[]).map((t) => (
          <p key={t} style={{ margin: '0 0 8px' }}>Tramo {t}: {INDICADORES.filter((i) => i.peso[t] > 0).map((i) => `${i.nombre.toLowerCase()} ${i.peso[t]}`).join(' · ')}.</p>
        ))}
        <p className="ayuda" style={{ marginBottom: 0 }}>
          Tránsito a tiempo = llegó al final del tramo (transbordo o destino) antes de la llegada estimada al salir + 2 h (más las horas de bloqueo).
          Faltante = solo lo que quedó a cargo del transportista (confirmado por logística o, sin confirmar, el sugerido).
          Incidencias = desvío de ruta o precinto roto. Sin medir un indicador, su peso se reparte entre los demás.
          «Cumple» desde {PUNTAJE_CUMPLE}; «Atención» de {PUNTAJE_ATENCION} a {PUNTAJE_CUMPLE}; «No cumple» bajo {PUNTAJE_ATENCION}.
          Con {MINIMO_VIAJES} a {MINIMO_VIAJES_ESTADO - 1} viajes se ve el valor sin estado; desde {MINIMO_VIAJES_ESTADO}, estado y puesto.
        </p>
      </section>
    </div>
  );
}

/** Reportes R3a: evaluación de transportistas v2 (ventana de 90 días, por tramo, escala piso → meta). */
export default async function PaginaTransportistas({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const f = leerFiltrosEvaluacion(await searchParams);
  const supabase = await crearClienteServidor();
  const [{ data: permisos }, { data: transportistas }] = await Promise.all([
    consultarPermisos(supabase),
    supabase.from('transportistas').select('id, razon_social').order('razon_social'),
  ]);
  if (permisos.soloClientesPropios) notFound();
  const veCostos = permisos.veCostos;
  const pestana = veCostos ? f.pestana : 'puntaje';
  const r = await armarResumen(f.desde, f.hasta, veCostos);
  const delTramo = r.filas.filter((x) => x.tramo === f.tramo && (!f.transportista || x.transportista_id === f.transportista));
  const conEstado = delTramo.filter((x) => x.estado !== 'pocos_datos');
  const pocos = delTramo.filter((x) => x.estado === 'pocos_datos');
  const cuenta = (e: Estado) => delTramo.filter((x) => x.estado === e).length;
  const indicadores = INDICADORES.filter((i) => i.peso[f.tramo] > 0);
  const q = parametrosEvaluacion({ hasta: f.hasta, tramo: f.tramo });
  const base = { hasta: f.hasta, tramo: f.tramo, transportista: f.transportista };

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="transportistas" esComercial={permisos.soloClientesPropios} veCostos={veCostos}
        titulo="Evaluación de transportistas"
        descripcion={<>El puntaje decide a quién se dan los viajes. Ventana de {VENTANA_DIAS} días: del {formatoFecha(f.desde)} al {formatoFecha(f.hasta)}, por fecha de salida.</>}
        acciones={<>
          {!r.error && <a className="boton secundario" href={`/reportes/transportistas/exportar?${parametrosEvaluacion(base)}`}>Excel</a>}
          <Link className="boton secundario" href="/reportes/transportistas/novedades">Novedades de entrega</Link>
          <BotonImprimir principal texto="Imprimir" />
        </>} />

      {veCostos && (
        <nav className="pestanas no-imprimir" aria-label="Vista">
          <Link href={`/reportes/transportistas?${parametrosEvaluacion(base)}`} className={pestana === 'puntaje' ? 'activa' : undefined} aria-current={pestana === 'puntaje' ? 'page' : undefined}>Puntaje</Link>
          <Link href="/reportes/transportistas/eventos">Eventos y liquidación</Link>
          <Link href={`/reportes/transportistas?${parametrosEvaluacion({ ...base, pestana: 'costos' })}`} className={pestana === 'costos' ? 'activa' : undefined} aria-current={pestana === 'costos' ? 'page' : undefined}>Costo por ruta</Link>
        </nav>
      )}

      <section className="tarjeta">
        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          <label>Ventana de {VENTANA_DIAS} días hasta<input type="date" name="hasta" defaultValue={f.hasta} /></label>
          <div className="campo-segmento">
            <span className="etiqueta-campo">Tramo</span>
            <nav className="segmento-estado" aria-label="Tramo">
              {([1, 2] as Tramo[]).map((t) => (
                <Link key={t} href={`/reportes/transportistas?${parametrosEvaluacion({ ...base, tramo: t, pestana })}`} className={f.tramo === t ? 'activo' : undefined} aria-current={f.tramo === t ? 'true' : undefined}>{NOMBRE_TRAMO[t]}</Link>
              ))}
            </nav>
          </div>
          {f.tramo === 2 && <input type="hidden" name="tramo" value="2" />}
          {pestana === 'costos' && <input type="hidden" name="pestana" value="costos" />}
          <label>Transportistas
            <select name="transportista" defaultValue={f.transportista ?? ''}>
              <option value="">Todos</option>
              {(transportistas ?? []).map((x) => <option key={x.id} value={x.id}>{x.razon_social}</option>)}
            </select>
          </label>
          <div className="acciones-filtro"><button className="boton">Aplicar</button></div>
        </FiltrosAutomaticos>
        {r.error && <p className="mensaje-error">Algunas cifras no se pudieron calcular: {r.error}</p>}
      </section>

      {pestana === 'puntaje' && (
        <>
          <div className="tarjetas-estado">
            {TARJETAS.map((t) => (
              <div key={t.estado} className={`tarjeta tarjeta-estado borde-${t.estado}`}>
                <span className="cifra-titulo">{t.titulo}</span>
                <span className={`cifra-valor puntaje-${t.estado}`}>{cuenta(t.estado)}</span>
                <span className="cifra-detalle">{t.detalle}</span>
              </div>
            ))}
          </div>

          <section className="tarjeta">
            <div className="titulo-reporte">
              <div>
                <h2 style={{ margin: 0 }}>Ranking del tramo {f.tramo} · {delTramo.length} {delTramo.length === 1 ? 'transportista' : 'transportistas'}</h2>
                <p className="ayuda" style={{ margin: '4px 0 0' }}>Cada celda: valor del indicador y n (viajes medidos). Verde = en la meta · dorado = entre el piso y la meta · rojo = en el piso o debajo.</p>
              </div>
              <span className="etiqueta-estado alerta">Variación: contra los {VENTANA_DIAS} días anteriores</span>
            </div>
            {delTramo.length === 0 ? <p>No hubo viajes del tramo {f.tramo} en la ventana.</p> : (
              <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-evaluacion">
                <thead><tr>
                  <th className="numero">#</th><th>Transportista · viajes</th><th>Puntaje</th>
                  {indicadores.map((i) => <th key={i.id} className="numero" title={i.calculo}>{i.nombre} · {i.peso[f.tramo]}</th>)}
                  <th>Estado</th><th>Acción sugerida</th>
                </tr></thead>
                <tbody>
                  {conEstado.map((x) => <Fila key={x.transportista_id} f={x} tramo={f.tramo} q={q} veCostos={veCostos} />)}
                  {pocos.length > 0 && (
                    <tr className="fila-pocos-datos"><td colSpan={indicadores.length + 5}>Pocos datos · menos de {MINIMO_VIAJES_ESTADO} viajes en la ventana · sin estado ni puesto</td></tr>
                  )}
                  {pocos.map((x) => <Fila key={x.transportista_id} f={x} tramo={f.tramo} q={q} veCostos={veCostos} />)}
                </tbody>
              </table></div>
            )}
          </section>

          <ComoVale metas={r.metas} />
          <p className="aviso-piloto">Al tocar un transportista se abre su ficha con los viajes que explican cada celda. Durante el piloto casi todos estarán en «Pocos datos»: es normal hasta juntar {MINIMO_VIAJES_ESTADO} viajes en {VENTANA_DIAS} días. El comercial no ve esta pantalla.</p>
        </>
      )}

      {pestana === 'costos' && r.rutas && r.costos && (
        <>
          <section className="tarjeta">
            <h2 style={{ marginTop: 0 }}>Costo por transportista · tramo {f.tramo}</h2>
            <div className="tabla-desplazable"><table className="tabla-tarjetas tabla-totales">
              <thead><tr><th>Transportista</th><th className="numero">Viajes</th><th className="numero">Costo total</th><th className="numero">Bs por TN</th><th className="numero">Bs por t-km</th><th className="numero">Vs. los demás en sus rutas</th></tr></thead>
              <tbody>{r.costos[f.tramo].filter((c) => !f.transportista || c.transportista_id === f.transportista).map((c) => (
                <tr key={c.transportista_id}>
                  <td><Link href={`/reportes/transportistas/${c.transportista_id}?${q}`}>{c.transportista}</Link></td>
                  <td data-etiqueta="Viajes" className="numero">{c.viajes}{c.conCosto < c.viajes && <span className="sub-celda">{c.viajes - c.conCosto} sin costo</span>}</td>
                  <td data-etiqueta="Costo total" className="numero">{formatoBs(c.costoBs, 0)}</td>
                  <td data-etiqueta="Bs por TN" className="numero">{formatoBs(c.porTnBs, 0)}</td>
                  <td data-etiqueta="Bs por t-km" className="numero">{c.porTnKmBs === null ? '—' : c.porTnKmBs.toLocaleString('es-BO', { maximumFractionDigits: 2, minimumFractionDigits: 2 })}</td>
                  <td data-etiqueta="Vs. los demás" className={`numero${c.difRuta !== null && c.difRuta > MARGEN_PRECIO ? ' texto-alerta' : ''}`}>
                    {c.difRuta === null ? 'sin comparación' : `${c.difRuta > 0 ? '+' : '−'}${Math.round(Math.abs(c.difRuta) * 100)} %`}
                  </td>
                </tr>
              ))}</tbody>
            </table></div>
            <p className="ayuda" style={{ marginBottom: 0 }}>
              Cada viaje se compara con la ruta de su tramo (fábrica → transbordo, transbordo → destino) y con el promedio de los DEMÁS transportistas en esa ruta.
              «Negociar el precio» se sugiere solo si cumple y cuesta más de {Math.round(MARGEN_PRECIO * 100)} % sobre los demás. Bs por t-km usa la distancia de la ruta aprobada.
            </p>
          </section>
          <section className="tarjeta">
            <h2 style={{ marginTop: 0 }}>Rutas del tramo {f.tramo}</h2>
            <div className="tabla-desplazable"><table className="tabla-tarjetas">
              <thead><tr><th>Ruta</th><th className="numero">Km</th><th className="numero">Viajes</th><th className="numero">Promedio Bs por TN</th><th className="numero">Bs por t-km</th><th>Transportistas (Bs por TN · frente a los demás)</th></tr></thead>
              <tbody>{r.rutas.filter((ruta) => (r.viajesCosto ?? []).some((v) => (f.tramo === 1 ? v.tramo === 1 : v.tramo >= 2) && rutaDe(v) === ruta.ruta)).map((ruta) => (
                <tr key={ruta.ruta}>
                  <td>{ruta.ruta}</td>
                  <td data-etiqueta="Km" className="numero">{ruta.distanciaKm === null ? '—' : Math.round(ruta.distanciaKm)}</td>
                  <td data-etiqueta="Viajes" className="numero">{ruta.viajes}</td>
                  <td data-etiqueta="Bs por TN" className="numero">{formatoBs(ruta.porTnBs, 0)}</td>
                  <td data-etiqueta="Bs por t-km" className="numero">{ruta.porTnKmBs === null ? '—' : ruta.porTnKmBs.toLocaleString('es-BO', { maximumFractionDigits: 2, minimumFractionDigits: 2 })}</td>
                  <td data-etiqueta="Transportistas">{ruta.transportistas.map((t) => `${t.transportista} (${t.porTnBs === null ? 'sin costo' : formatoBs(t.porTnBs, 0)}${t.difOtros === null ? '' : ` · ${t.difOtros > 0 ? '+' : '−'}${Math.round(Math.abs(t.difOtros) * 100)} %`})`).join(' · ')}</td>
                </tr>
              ))}</tbody>
            </table></div>
          </section>
        </>
      )}
      {pestana === 'costos' && !r.costos && <section className="tarjeta"><p className="mensaje-error">{r.errorCostos ?? 'No se pudieron leer los costos.'}</p></section>}
    </>
  );
}
