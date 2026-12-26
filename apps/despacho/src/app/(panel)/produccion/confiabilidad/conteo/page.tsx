import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { corteCampo } from '@/lib/inventarioCorte';
import { detalleError } from '@/lib/errores';
import { CATEGORIA_CONTEO, ESTADO_CONTEO, METODO_CONTEO, opcionesConteo, opcionesReconteo, porContar, respaldoPartida, textoCerteza, type ConteoCorte } from '@/lib/confiabilidad';
import { CLASE_REGISTRO, anotadoPor, explicarDiferencia, type RegistrosConteo } from '@/lib/registrosConteo';
import { TIPOS_MOVIMIENTO } from '@/lib/lotesProducidos';
import { abrirConteo, anotarPartida, anularBigBag, terminarConteo } from './acciones';
import AnotarConteo from './AnotarConteo';
import '../../mezcla/mezcla.css';
import '../confiabilidad.css';

export const dynamic = 'force-dynamic';
const k = (n: number | null | undefined) => (n == null ? '—' : Math.round(Number(n)).toLocaleString('es-BO'));
const s = (n: number | null | undefined) => (n == null ? '—' : Math.round(Number(n)) === 0 ? '0' : `${Number(n) > 0 ? '+' : '−'}${k(Math.abs(Number(n)))}`);
const d1 = (n: number) => Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 });
const pct = (n: number) => `${d1(n)} %`;
const ESTADO = { abierto: 'Abierto', cerrado: 'Cerrado', anulado: 'Anulado' } as Record<string, string>;

/** Conteo físico general con hora de corte. Se anota a ciegas y se compara al cerrar. Nunca ajusta existencias. */
export default async function PaginaConteoFisico({ searchParams }: { searchParams: Promise<{ id?: string }> }) {
  const { id } = await searchParams;
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veBalance && !permisos.operaPlanta) redirect('/produccion');
  const { data, error } = await supabase.rpc('conteo_corte_ver', { p_conteo: id && /^[0-9a-f-]{36}$/i.test(id) ? id : null });
  const v = data as ConteoCorte | null;
  const c = v?.conteo ?? null, abierto = c?.estado === 'abierto', falta = v ? porContar(v) : null, porRecontar = v && c?.estado === 'cerrado' ? opcionesReconteo(v) : [];
  // Lo guardado después del corte y quién hizo cada paso. Si no se puede leer, el conteo sigue igual y se avisa.
  const { data: reg, error: errorReg } = c && c.estado !== 'anulado' && permisos.veBalance ? await supabase.rpc('conteo_corte_registros', { p_conteo: c.id }) : { data: null, error: null };
  const registros = reg as RegistrosConteo | null;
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
          {registros && <p className="mz-gris">Abrió {registros.abierto_por ?? 'sin dato'}, {fechaHoraBo(registros.abierto_en)}{registros.cerrado_en ? `. Cerró ${registros.cerrado_por ?? 'sin dato'}, ${fechaHoraBo(registros.cerrado_en)}` : ''}</p>}
          {errorReg && errorReg.code !== 'PGRST202' && <div className="mensaje-error" role="alert">No se pudieron leer los registros posteriores al corte: {detalleError(errorReg)}</div>}
          {abierto && registros && registros.tardios + registros.por_confirmar > 0 && <div className="mensaje-aviso" role="status">Después del corte se guardaron {registros.tardios + registros.por_confirmar} movimientos que pudieron ocurrir antes. No están en los libros del corte. El detalle aparece al cerrar el conteo.</div>}
          {c.estado === 'cerrado' && v.ve_libros && registros && <p><a className="boton secundario" href={`/produccion/confiabilidad/conteo/exportar?id=${c.id}`}>Excel del conteo</a></p>}
          {abierto && <AnotarConteo accion={anotarPartida.bind(null, c.id)} opciones={opcionesConteo(v)} ahora={corteCampo(new Date())} />}
          {abierto && falta && <p className="mz-gris">{falta.silos.length + falta.lotes.length === 0 ? 'Todas las ubicaciones están contadas.' : `Faltan ${falta.silos.length} silos y ${falta.lotes.length} lotes en sacos o big bags. Si algo está vacío, anótelo también.`}</p>}
          {c.estado === 'cerrado' && porRecontar.length > 0 && (<div className="cf-reconteo"><h3>Volver a contar: {porRecontar.length}</h3>
            <p className="mz-gris">La diferencia pasa el {pct(c.criterio_reconteo_pct)} o hay producto con los libros en cero. Cuenta otra persona. El {pct(c.criterio_reconteo_pct)} es un criterio provisional para recontar, no una tolerancia de ajuste.</p>
            <AnotarConteo accion={anotarPartida.bind(null, c.id)} opciones={porRecontar} reconteo ahora={corteCampo(new Date())} /></div>)}
          {v.partidas.length > 0 && (<div className="mz-tabla cf-partidas"><table>
            <thead><tr><th>Ubicación</th><th className="num">Contado</th><th>Existencia y confiabilidad</th>{v.ve_libros && <><th className="num">En libros</th><th className="num">Diferencia</th></>}{c.estado === 'cerrado' && <th className="num">Reconteo</th>}<th>Respaldo</th><th>Contó</th></tr></thead>
            <tbody>{v.partidas.map((p) => { const z = textoCerteza(p), r = p.reconteo, e = explicarDiferencia(p, registros, c.criterio_reconteo_pct), anoto = anotadoPor(registros, p.id); return <tr key={p.id}><td><strong>{p.nombre}</strong><small>{[CATEGORIA_CONTEO[p.categoria] ?? p.categoria, p.producto, p.ubicacion].filter(Boolean).join(' · ')}</small></td>
              <td className="num">{p.contado_kg == null ? '—' : <><strong>{k(p.contado_kg)} kg</strong>{p.unidades != null ? <small>{k(p.unidades)} unidades</small> : null}</>}</td>
              <td><span className={`mz-sello ${z.clase}`}>{z.texto}</span></td>
              {v.ve_libros && <><td className="num">{k(p.teorico_kg)}</td><td className="num">{s(p.diferencia_kg)}{e && e.tardio_kg !== 0 && <><small>Tardíos {s(e.tardio_kg)}</small><small><strong>{e.explicada ? 'Explicada' : 'Sin explicar'} {s(e.sin_explicar_kg)}</strong></small></>}{e && e.por_confirmar_kg !== 0 && <small>Por confirmar {s(e.por_confirmar_kg)}</small>}</td></>}
              {c.estado === 'cerrado' && <td className="num">{r ? <>{r.contado_kg != null && <strong>{k(r.contado_kg)} kg</strong>}{r.diferencia_kg != null && <small>Diferencia {s(r.diferencia_kg)}</small>}<small>{r.responsable}</small><small>{fechaHoraBo(r.contado_en)}</small></> : p.recontar ? <span className="mz-sello oro">Recontar</span> : '—'}</td>}
              <td className="cf-respaldo">{METODO_CONTEO[p.metodo]}{[...respaldoPartida(p), p.nota].filter(Boolean).map((t) => <small key={t}>{t}</small>)}</td><td>{p.responsable}{anoto && <small>Anotó {anoto}</small>}<small>{fechaHoraBo(p.registrado_en)}</small></td></tr>; })}</tbody></table></div>)}
          {registros?.filas && registros.filas.length > 0 && (<details className="cf-big-bags" open={registros.tardios + registros.por_confirmar > 0}><summary>Guardados después del corte: {registros.filas.length}</summary>
            <p className="mz-gris">Lo tardío ocurrió antes del corte y explica parte de la diferencia. Lo que está por confirmar no tiene hora real: pregunte a quien lo registró. La comparación cerrada no cambia.</p>
            <div className="mz-tabla"><table><thead><tr><th>Ubicación</th><th>Situación</th><th className="num">Kilos</th><th className="num">De antes del corte</th><th>Ocurrió</th><th>Se guardó</th></tr></thead>
              <tbody>{registros.filas.map((f, i) => <tr key={`${f.nombre}-${f.registrado_en}-${i}`}><td><strong>{f.nombre}</strong><small>{TIPOS_MOVIMIENTO[f.tipo] ?? f.tipo}</small></td><td><span className={`mz-sello ${CLASE_REGISTRO[f.clase].clase}`}>{CLASE_REGISTRO[f.clase].texto}</span></td>
                <td className="num">{s(f.kg)}</td><td className="num">{f.clase === 'tardio' ? s(f.al_corte_kg) : '—'}</td><td>{f.ocurrido_en ? fechaHoraBo(f.ocurrido_en) : 'Sin hora'}{f.estimada && <small>fin del turno</small>}</td><td>{fechaHoraBo(f.registrado_en)}<small>{f.registrado_por ?? 'Sin usuario'}</small></td></tr>)}</tbody></table></div></details>)}
          {v.big_bags.length > 0 && (<details className="cf-big-bags"><summary>Big bags anotados: {v.big_bags.length}</summary><div className="mz-tabla"><table>
            <thead><tr><th>Etiqueta</th><th className="num">Bruto</th><th className="num">Tara</th><th className="num">Neto</th><th>Calidad</th><th>Lugar</th>{abierto && <th>Anular</th>}</tr></thead>
            <tbody>{v.big_bags.map((b) => <tr key={b.id}><td><strong>{b.etiqueta}</strong><small>{b.nombre}{b.reservado ? ' · Reservado' : ''}</small></td><td className="num">{d1(b.bruto_kg)}</td><td className="num">{d1(b.tara_kg)}</td><td className="num"><strong>{d1(b.neto_kg)} kg</strong></td>
              <td>{ESTADO_CONTEO[b.estado_calidad]}</td><td>{b.ubicacion}</td>{abierto && <td><FormularioAccion accion={anularBigBag.bind(null, c.id, b.id)} boton="Anular" claseBoton="boton peligro" confirmar={{ titulo: `¿Anular el big bag ${b.etiqueta}?`, texto: 'Queda guardado como anulado y se vuelve a sumar la ubicación.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo' } }}><></></FormularioAccion></td>}</tr>)}</tbody></table></div></details>)}
          {v.sin_contar.length > 0 && (<div><h3>Sin contar: {v.sin_contar.length}</h3><p className="mz-gris">Tienen saldo en libros y nadie los contó. No significa que estén vacíos.</p>
            <ul className="mz-lista">{v.sin_contar.map((x) => <li key={x.nombre}><strong>{x.nombre}</strong>{x.teorico_kg != null ? ` · ${k(x.teorico_kg)} kg en libros` : ''}</li>)}</ul></div>)}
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
