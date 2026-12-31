import { CampoFechaHora } from '@/componentes/CampoHora';
import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { Req } from '@/componentes/Obligatorio';
import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { corteCampo } from '@/lib/inventarioCorte';
import { METODO_CONTEO, opcionesConteo, opcionesReconteo, porContar, type ConteoCorte } from '@/lib/confiabilidad';
import { METODO_ALMACEN } from '@/lib/kardexLotes';
import { kg } from '@/lib/almacenes';
import { cambioDeLugar, resultadoLote, type ConteoPorSector, type PendienteCorte } from '@/lib/inventarioFisico';
import { falloAlmacen, leerSectores } from '@/lib/almacenesServidor';
import { anotarPartida, terminarConteo } from '../../../produccion/confiabilidad/conteo/acciones';
import AnotarConteo from '../../../produccion/confiabilidad/conteo/AnotarConteo';
import AnotarSector from './AnotarSector';
import { abrirInventario, anotarSector } from './acciones';
import '../../../produccion/mezcla/mezcla.css';
import '../../../produccion/confiabilidad/confiabilidad.css';
import '../../almacenes.css';

export const dynamic = 'force-dynamic';
const RUTA = '/almacen/inventario/corte', COMPLETO = '/produccion/confiabilidad/conteo';
const ESTADO: Record<string, string> = { abierto: 'Abierto', cerrado: 'Cerrado', anulado: 'Anulado' };
const signo = (n: number | null, u = '') => (n == null ? '—' : Math.abs(n) < 0.05 ? '0' : `${n > 0 ? '+' : '−'}${Math.abs(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })}${u}`);
const num = (n: number | null) => (n == null ? '—' : Number(n).toLocaleString('es-BO'));

/** Almacenes › Inventario físico: corte, conteo a ciegas por sector y comparación. Nunca ajusta existencias. */
export default async function PaginaInventarioFisico({ searchParams }: { searchParams: Promise<{ id?: string }> }) {
  const sinAcceso = await avisoSinAcceso(RUTA);
  if (sinAcceso) return sinAcceso;
  const { id } = await searchParams, supabase = await crearClienteServidor();
  const [{ data: permisos }, ver, pen, sec] = await Promise.all([consultarPermisos(supabase), supabase.rpc('conteo_corte_ver', { p_conteo: id && /^[0-9a-f-]{36}$/i.test(id) ? id : null }), supabase.rpc('alm_pendientes_corte'), leerSectores(supabase)]);
  const v = ver.data as ConteoCorte | null, c = v?.conteo ?? null, abierto = c?.estado === 'abierto', cerrado = c?.estado === 'cerrado';
  const det = c ? await supabase.rpc('alm_conteo_ver', { p_conteo: c.id }) : null, s = det?.data as ConteoPorSector | null;
  const pendientes = (pen.data ?? []) as PendienteCorte[], hayAbierto = v?.anteriores.some((x) => x.estado === 'abierto'), cuenta = permisos.operaPlanta || permisos.registraLotes;
  const falta = v && abierto ? porContar(v) : null, recontar = v && cerrado ? opcionesReconteo(v) : [], ahora = corteCampo(new Date());
  const otras = v?.partidas.filter((p) => !(cerrado ? s?.comparacion : s?.detalle)?.some((x) => x.lote_id === (p as { lote_id?: string | null }).lote_id)) ?? [];
  const enCurso = pendientes.length > 0 && (<ul className="alm-docs">{pendientes.map((p, i) => <li key={`${p.ruta}-${i}`}><Link href={p.ruta}><span>{p.clase}<small>{p.documento ?? 'Sin referencia'}</small></span><small>{p.desde ? `Desde ${fechaHoraBo(p.desde)}` : 'Sin hora'}</small></Link></li>)}</ul>);

  return (<><AvisoLectura />
    <section className="tarjeta pagina-lotes">
      <div className="almacen-cabecera"><div><h1>Conteo de corte</h1><p>Se cuenta sin ver los libros. La comparación aparece al cerrar. Ninguna existencia cambia sola.</p></div>
        {(permisos.veBalance || permisos.operaPlanta) && c && <div className="acciones-lotes no-imprimir"><Link className="boton secundario" href={`${COMPLETO}?id=${c.id}`}>Detalle completo</Link></div>}</div>
      {ver.error && <div className="mensaje-error" role="alert">{falloAlmacen('pudo leer el conteo', ver.error)}</div>}
      {pen.error && <div className="mensaje-error" role="alert">{falloAlmacen('pudieron leer las operaciones en curso', pen.error)}</div>}
      {det?.error && <div className="mensaje-error" role="alert">{falloAlmacen('pudo leer el conteo por sector', det.error)}</div>}

      {v && !pen.error && permisos.veBalance && !hayAbierto && (<section className="alm-seccion"><h2>Abrir un conteo</h2>
        {pendientes.length > 0 ? <><p role="status"><strong>{pendientes.length} {pendientes.length === 1 ? 'operación puede cruzar' : 'operaciones pueden cruzar'} la hora de corte.</strong> Termínelas antes o escriba qué se hará con ellas.</p>{enCurso}</> : <p className="kx-gris">No hay operaciones en curso.</p>}
        <div className="alm-conteo"><FormularioAccion accion={abrirInventario} boton="Abrir conteo" confirmar={{ titulo: '¿Abrir el conteo?', texto: 'Hasta que se cierre, Almacén y Logística no ven saldos ni registran movimientos en Almacenes.', accion: 'Sí, abrir' }}><div className="alm-campos">
          <label>Fecha y hora de corte <Req /><CampoFechaHora name="corte" etiqueta="Corte" required defaultValue={ahora} max={ahora} /></label>
          <label>Qué se cuenta <Req /><input name="alcance" required maxLength={80} placeholder="Ej. Toda la planta" autoComplete="off" /></label>
          <label>Quiénes cuentan <Req /><input name="contadores" required maxLength={90} autoComplete="off" /></label>
          {pendientes.length > 0 && <label>Qué se hará con lo que está en curso <Req /><input name="tratamiento" required maxLength={90} placeholder="Ej. Se cuenta aparte" autoComplete="off" /></label>}
        </div></FormularioAccion></div></section>)}
      {v && !c && !permisos.veBalance && <p role="status">No hay ningún conteo. Lo abre Producción, Gerencia o el administrador.</p>}

      {v && c && (<section className="alm-seccion"><h2>Corte del {fechaHoraBo(c.corte)} <span className={`mz-sello ${abierto ? 'oro' : cerrado ? 'verde' : ''}`}>{ESTADO[c.estado]}</span></h2>
        {c.nota && <p className="kx-gris">{c.nota}</p>}
        {abierto && pendientes.length > 0 && <details><summary>Operaciones en curso: {pendientes.length}</summary>{enCurso}</details>}
        {abierto && cuenta && (<>
          <h3>Sacos y big bags, por sector</h3>
          <AnotarSector accion={anotarSector.bind(null, c.id)} lotes={v.lotes.map((l) => ({ id: l.id, nombre: l.nombre, detalle: l.detalle ?? '' }))} sectores={sec.sectores.filter((x) => x.activo).map((x) => ({ id: x.id, nombre: `${x.nave} · ${x.sector}` }))} />
          <details><summary>Silos y hallazgos sin registro</summary><div className="cf"><AnotarConteo accion={anotarPartida.bind(null, c.id)} opciones={opcionesConteo(v).filter((o) => o.tipo === 'silo' || o.tipo === 'hallazgo')} ahora={ahora} /></div></details>
        </>)}
        {falta && <p role="status">{falta.silos.length + falta.lotes.length === 0 ? 'Todo está contado.' : `Faltan ${falta.silos.length} silos y ${falta.lotes.length} lotes. Lo que nadie contó no se toma como cero: si está vacío, anótelo como «Vacío, comprobado».`}</p>}
        {!cerrado && s && s.detalle.length > 0 && (<><h3>Anotado por sector</h3><div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada"><thead><tr><th>Lote</th><th>Lugar</th><th className="num">Completos</th><th className="num">Parciales</th><th>Cómo</th><th>Contó</th></tr></thead>
          <tbody>{s.detalle.map((d) => <tr key={d.id}><td data-etiqueta="Lote">{d.codigo}<div className="detalle">{d.producto}</div></td><td data-etiqueta="Lugar">{d.nave ? `${d.nave} · ${d.sector}` : 'Sin sector'}</td><td data-etiqueta="Completos" className="num">{d.metodo === 'vacio' ? 'Vacío' : num(d.completos)}</td>
            <td data-etiqueta="Parciales" className="num">{d.parciales.length ? d.parciales.map((x) => kg(x)).join(', ') : '—'}</td><td data-etiqueta="Cómo">{METODO_ALMACEN[d.metodo]}</td><td data-etiqueta="Contó">{d.responsable}<div className="detalle">{fechaHoraBo(d.registrado_en)}</div></td></tr>)}</tbody></table></div></>)}
        {cerrado && !v.ve_libros && <p role="status">El conteo está cerrado. La comparación la ven Producción, Gerencia y el administrador.</p>}
        {cerrado && s?.ve_libros && s.comparacion.length > 0 && (<><h3>Diferencias por lote y sector</h3><div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada">
          <thead><tr><th>Lote</th><th className="num">Contado</th><th className="num">En libros</th><th className="num">Diferencia</th><th>Por sector</th><th>Resultado</th></tr></thead>
          <tbody>{s.comparacion.map((x) => { const r = resultadoLote(x); return (<tr key={x.lote_id}><td data-etiqueta="Lote">{x.codigo}<div className="detalle">{x.producto}</div></td>
            <td data-etiqueta="Contado" className="num">{num(x.contado_unidades)} envases<div className="detalle">{x.contado_kg == null ? '—' : kg(x.contado_kg)}</div></td><td data-etiqueta="En libros" className="num">{num(x.libro_unidades)} envases<div className="detalle">{kg(x.libro_kg)}</div></td>
            <td data-etiqueta="Diferencia" className="num">{signo(x.diferencia_unidades)} envases<div className="detalle">{signo(x.diferencia_kg, ' kg')}</div>{x.reconteo_kg != null && <div className="detalle">Reconteo: {num(x.reconteo_unidades)} envases, {kg(x.reconteo_kg)}</div>}</td>
            <td data-etiqueta="Por sector">{x.sectores.map((z) => <div key={`${z.nave}-${z.sector}`}>{z.sector ? `${z.nave} · ${z.sector}` : 'Sin sector'}: {z.contado_unidades == null ? 'sin contar' : `${num(z.contado_unidades)} contados`}, {z.libro_unidades == null ? 'sin registro' : `${num(z.libro_unidades)} en libros`}</div>)}</td>
            <td data-etiqueta="Resultado"><span className={`mz-sello ${r.clase}`}>{r.texto}</span>{cambioDeLugar(x) && <div className="detalle">Está en otro sector: registre el traslado.</div>}{r.texto === 'Conteo incompleto' && <div className="detalle">Falta un sector: vuelva a contar antes de pedir un ajuste.</div>}{r.texto !== 'Coincide' && r.texto !== 'Conteo incompleto' && <div className="alm-enlaces"><Link href={`/lotes/${x.lote_id}`}>Solicitar ajuste</Link></div>}</td></tr>); })}</tbody></table></div></>)}
        {v.partidas.length > 0 && otras.length > 0 && (<><h3>Silos y hallazgos</h3><div className="tabla-desplazable"><table className="tabla-tarjetas tabla-pedidos tabla-apilada"><thead><tr><th>Qué</th><th className="num">Contado</th>{v.ve_libros && <><th className="num">En libros</th><th className="num">Diferencia</th></>}<th>Cómo</th><th>Contó</th></tr></thead>
          <tbody>{otras.map((p) => <tr key={p.id}><td data-etiqueta="Qué">{p.nombre}<div className="detalle">{p.producto ?? 'Sin referencia en el sistema'}</div></td><td data-etiqueta="Contado" className="num">{p.contado_kg == null ? '—' : p.metodo === 'vacio' ? 'Vacío, comprobado' : kg(p.contado_kg)}</td>
            {v.ve_libros && <><td data-etiqueta="En libros" className="num">{p.teorico_kg == null ? '—' : kg(p.teorico_kg)}</td><td data-etiqueta="Diferencia" className="num">{signo(p.diferencia_kg ?? null, ' kg')}</td></>}<td data-etiqueta="Cómo">{METODO_CONTEO[p.metodo] ?? p.metodo}</td><td data-etiqueta="Contó">{p.responsable}<div className="detalle">{fechaHoraBo(p.registrado_en)}</div></td></tr>)}</tbody></table></div></>)}
        {cerrado && v.sin_contar.length > 0 && <p role="status"><strong>Sin contar: {v.sin_contar.length}.</strong> {v.sin_contar.map((x) => x.nombre).join(', ')}. No significa que estén vacíos.</p>}
        {cerrado && cuenta && recontar.length > 0 && (<details><summary>Volver a contar: {recontar.length}</summary><p className="kx-gris">Cuenta otra persona. El primer conteo se conserva.</p><div className="cf"><AnotarConteo accion={anotarPartida.bind(null, c.id)} opciones={recontar} reconteo ahora={ahora} /></div></details>)}
        {cerrado && permisos.veBalance && <p className="kx-gris">El cierre no se modifica. Lo que se registre después con hora anterior al corte aparece en <Link href={`${COMPLETO}?id=${c.id}`}>el detalle completo</Link> y se resuelve en <Link href="/produccion/confiabilidad#registros-tardios">Registros tardíos</Link>.</p>}
        {abierto && permisos.veBalance && (<>{v.partidas.length > 0 && <FormularioAccion accion={terminarConteo.bind(null, c.id, false)} boton="Cerrar y comparar" confirmar={{ titulo: '¿Cerrar el conteo?', texto: `Ya no se podrá anotar.${falta && falta.silos.length + falta.lotes.length ? ` Quedan ${falta.silos.length} silos y ${falta.lotes.length} lotes sin contar.` : ''} No se ajusta ningún saldo.`, accion: 'Sí, cerrar' }}><></></FormularioAccion>}
          <details><summary>Anular este conteo</summary><FormularioAccion accion={terminarConteo.bind(null, c.id, true)} boton="Anular conteo" claseBoton="boton peligro" confirmar={{ titulo: '¿Anular el conteo?', texto: 'Lo anotado se conserva, sin comparación.', accion: 'Sí, anular', peligro: true, motivo: { etiqueta: 'Motivo' } }}><></></FormularioAccion></details></>)}
      </section>)}
      {v && v.anteriores.length > 1 && (<section className="alm-seccion"><h2>Conteos anteriores</h2><div className="alm-enlaces">{v.anteriores.map((x) => <Link key={x.id} href={`${RUTA}?id=${x.id}`} aria-current={x.id === c?.id ? 'page' : undefined}>{fechaHoraBo(x.corte)}, {ESTADO[x.estado]?.toLowerCase()}</Link>)}</div></section>)}
    </section></>);
}
