import Link from 'next/link';
import { cargarCertificados, cargarHistorial, cargarLoteParaEvaluar, hayModulo, contextoCalidad, textoDe, uuidDe } from '@/lib/calidadOperativaServidor';
import { diferencias, filtrarHistorial, TEXTO_DICTAMEN_PARAMETRO, type DictamenParametro } from '@/lib/calidadOperativa';
import { textoLimite, textoValor } from '@/lib/calidad';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { claseEstadoLote, nombreEstadoLote } from '@/lib/lotesProducidos';
import { hoyBolivia } from '@/lib/reportes';
import AvisoLectura from '@/componentes/AvisoLectura';
import MarcoCalidad, { SinModulo } from '../MarcoCalidad';
import { Archivos, ListaMuestras } from '../Muestras';
import TablaEvaluacion from '../TablaEvaluacion';

export const dynamic = 'force-dynamic';

const TIPOS = [['Recepción', 'Recepciones'], ['Rojo fenol', 'Rojo fenol'], ['Selección', 'Selección'], ['Análisis de planta', 'Análisis de planta'], ['Informe externo', 'Informes externos'], ['Certificado', 'Certificados']] as const;
const ESTADOS = ['Vigente', 'Corregida', 'Avance', 'Histórica'];
const fechaValida = (v: string) => /^\d{4}-\d{2}-\d{2}$/.test(v) && !Number.isNaN(Date.parse(v));
const MAXIMO = 300;

/** Vista 4 · Historial y certificados: registros originales y correcciones, y las versiones del certificado. */
export default async function PaginaCalidadHistorial({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const s = await searchParams;
  const { supabase, permisos, planta, funcion } = await contextoCalidad();
  const lote = uuidDe(s.lote);
  const marco = (cuerpo: React.ReactNode, acciones?: React.ReactNode) => <><AvisoLectura /><MarcoCalidad vista="/calidad/historial" planta={planta} funcion={funcion} bajada="Nada se borra: una corrección crea otra versión con su motivo, y la anterior queda a la vista." acciones={acciones}>{cuerpo}</MarcoCalidad></>;

  if (!(await hayModulo())) return marco(<SinModulo href={lote ? `/lotes/${lote}` : '/lotes'} texto="Ir a Lotes" />);
  if (lote) {
    const [x, c] = await Promise.all([cargarLoteParaEvaluar(supabase, lote), cargarCertificados(supabase, lote)]);
    if (x === 'sin_modulo') return marco(<SinModulo href={`/lotes/${lote}`} texto="Abrir la ficha del lote" />);
    if (!x) return marco(<div className="cal-vacio"><p>Ese lote no existe o no es de producto terminado.</p><Link className="boton secundario" href="/calidad/historial">Volver al historial</Link></div>);
    const corregidas = new Map(x.analisis.filter((a) => a.corrige_id).map((a) => [a.corrige_id!, a]));
    const porId = new Map(x.analisis.map((a) => [a.id, a])); const nombre = new Map(x.parametros.map((p) => [p.id, p]));
    const vigente = c.versiones.find((v) => !v.sustituida_en);
    const comparar = (a: (typeof x.analisis)[number]) => {
      const antes = a.corrige_id ? porId.get(a.corrige_id) : null;
      if (!antes) return [];
      const plano = (y: typeof a) => ({ ...y.valores, 'Hora de la muestra': y.tomada_en, Laboratorio: y.laboratorio, Informe: y.numero_informe, 'Cubre el lote': y.cubre_lote, 'Archivos de respaldo': y.archivos.length });
      return diferencias(plano(antes), plano(a), (k) => nombre.get(k)?.nombre ?? k);
    };
    return marco(
      <div className="cal-detalle">
        <section className="cal-tarjeta" aria-label="Lote">
          <div className="cal-encabezado"><h2>{x.lote.codigo}</h2><span className={`etiqueta-estado ${claseEstadoLote(x.lote.estado)}`}>{nombreEstadoLote(x.lote.estado)}</span></div>
          <p className="detalle">{x.lote.producto?.nombre} · producido el {fechaBo(x.lote.fecha_produccion)} · <Link href={`/calidad/terminado?lote=${lote}`}>Evaluar el lote ›</Link> · <Link href={`/lotes/${lote}`}>Ficha del lote ›</Link></p>
        </section>
        <section className="cal-tarjeta" aria-label="Certificado">
          <h2>Certificado {c.numero ?? ''}</h2>
          {vigente && x.lote.estado === 'liberado' ? <p className="mensaje-ok">Vigente: versión {vigente.version}, emitida el {fechaHoraBo(vigente.emitido_en)}{vigente.conforme ? '' : '. Liberado con revisión pendiente'}. <Link href={`/lotes/${lote}/coa`}>Abrir el certificado ›</Link></p>
            : x.lote.estado === 'liberado' ? <p className="mensaje-aviso">El lote se liberó antes de este módulo: su certificado no guarda versiones. <Link href={`/lotes/${lote}/coa`}>Abrir el certificado ›</Link></p>
            : <p className="mensaje-aviso">Sin certificado vigente: el lote no está liberado.{c.versiones.length > 0 && ' Las versiones de abajo son históricas y no respaldan una entrega.'}</p>}
          <ul className="cal-linea">{c.versiones.map((v) => (
            <li key={v.id} className={v.sustituida_en ? 'cal-tachado' : undefined}>
              <div className="fila-calidad"><strong>Versión {v.version}</strong><span className={`etiqueta-estado ${v.sustituida_en ? 'gris' : v.conforme ? 'ok' : 'alerta'}`}>{v.sustituida_en ? 'Histórica' : v.conforme ? 'Vigente · conforme' : 'Vigente · revisión pendiente'}</span><span className="detalle">Emitió {v.emitio?.nombre ?? '—'} el {fechaHoraBo(v.emitido_en)}{v.respaldo.ficha ? ` · ficha ${v.respaldo.ficha}` : ' · sin ficha vigente'}</span></div>
              {v.sustituida_en && <p className="detalle">Sustituida el {fechaHoraBo(v.sustituida_en)}: {v.sustituida_motivo}</p>}
              {v.respaldo.motivo && <p className="detalle">Fundamento de la liberación: {v.respaldo.motivo}</p>}
              <details><summary>Resultados con que se emitió</summary>
                <div className="tabla-desplazable"><table className="tabla-valores"><thead><tr><th>Parámetro</th><th className="num">Resultado</th><th>Límite de ese momento</th><th>Dictamen</th></tr></thead><tbody>
                  {v.respaldo.resultados.map((r, i) => { const t = typeof r.valor === 'boolean' ? 'si_no' as const : 'numero' as const; return <tr key={i}><td>{r.nombre}{r.etapa ? ` · ${r.etapa}` : ''}</td><td className="num">{textoValor({ tipo: t, unidad: r.unidad }, r.valor)}</td><td>{textoLimite({ ...r, tipo: t })}</td><td>{TEXTO_DICTAMEN_PARAMETRO[r.dictamen as DictamenParametro]?.texto ?? r.dictamen}</td></tr>; })}
                </tbody></table></div></details>
            </li>))}</ul>
          {c.consultas.length > 0 && <details><summary>Quién lo consultó o emitió ({c.consultas.length})</summary><ul className="cal-linea">{c.consultas.map((q) => <li key={q.id}><p className="detalle">{fechaHoraBo(q.creado_en)} · {q.usuario?.nombre ?? '—'} · {q.accion === 'emision' ? 'Emitió' : 'Consultó'}{q.version ? ` la versión ${q.version}` : ''}</p></li>)}</ul></details>}
        </section>
        <section className="cal-tarjeta" aria-label="Resultados vigentes"><h2>Resultados vigentes</h2><TablaEvaluacion filas={x.ficha.evaluacion} /></section>
        <section className="cal-tarjeta" aria-label="Análisis"><h2>Análisis e informes</h2>
          {x.analisis.length === 0 && <p className="cal-nada">Todavía no hay análisis.</p>}
          <ul className="cal-linea">{x.analisis.map((a) => {
            const nueva = corregidas.get(a.id); const dif = comparar(a); const lim = a.limites ?? x.parametros.filter((p) => p.momento === a.tipo);
            return (
              <li key={a.id} className={nueva ? 'cal-tachado' : undefined}>
                <div className="fila-calidad"><strong>{a.tipo === 'planta' ? 'Control de planta' : `Informe externo${a.numero_informe ? ` ${a.numero_informe}` : ''}`}{a.etapa ? ` · ${a.etapa}` : ''}</strong>
                  <span className={`etiqueta-estado ${nueva ? 'gris' : a.parcial ? 'alerta' : 'ok'}`}>{nueva ? (a.parcial ? 'Avance completado' : 'Corregida') : a.parcial ? 'Avance' : 'Vigente'}</span>
                  {!nueva && permisos.registraLotes && <Link className="boton secundario boton-chico" href={`/calidad/terminado?lote=${lote}&corregir=${a.id}`}>{a.parcial ? 'Continuar' : 'Corregir'}</Link>}</div>
                <p className="detalle">Muestra {a.tomada_en ? fechaHoraBo(a.tomada_en) : fechaBo(a.fecha_muestra)} · registró {a.usuario?.nombre ?? '—'} el {fechaHoraBo(a.creado_en)}{a.laboratorio ? ` · ${a.laboratorio}` : ''}</p>
                {a.tardio_motivo && <p className="detalle">Registro tardío: {a.tardio_motivo}</p>}
                {a.correccion_motivo && <p>Motivo de la corrección: {a.correccion_motivo}</p>}
                {dif.map((y) => <p key={y.campo} className="detalle">{y.campo}: {y.antes} → <strong>{y.despues}</strong></p>)}
                {Object.keys(a.valores).length === 0 ? <p className="mensaje-aviso">Este registro no tiene resultados.</p> : <details><summary>{Object.keys(a.valores).length} {Object.keys(a.valores).length === 1 ? 'resultado' : 'resultados'} y sus límites</summary>
                  <div className="tabla-desplazable"><table className="tabla-valores"><thead><tr><th>Parámetro</th><th className="num">Resultado</th><th>{a.limites ? 'Límite de ese momento' : 'Límite actual (el de entonces no se guardó)'}</th></tr></thead><tbody>
                    {lim.filter((p) => a.valores[p.id] !== undefined || a.valores[p.nombre] !== undefined).map((p) => { const v = a.valores[p.id] ?? a.valores[p.nombre]; const t = typeof v === 'boolean' ? 'si_no' as const : 'numero' as const; return <tr key={p.id} className={a.fuera_limite.includes(p.nombre) ? 'fuera-evaluacion' : undefined}><td>{p.nombre}</td><td className="num">{textoValor({ tipo: t, unidad: p.unidad }, v)}</td><td>{textoLimite({ ...p, tipo: t })}</td></tr>; })}
                  </tbody></table></div></details>}
                <Archivos rutas={a.archivos} enlaces={x.enlaces} texto="Respaldo" />{a.nota && <p className="detalle">Nota: {a.nota}</p>}
              </li>);
          })}</ul></section>
        {(x.rojo.length > 0 || x.seleccion.length > 0) && <section className="cal-tarjeta" aria-label="Controles en proceso"><h2>Controles en proceso</h2><ListaMuestras rojo={x.rojo} seleccion={x.seleccion} enlaces={x.enlaces} corregir={permisos.registraLotes ? (id) => { const m = [...x.rojo, ...x.seleccion].find((y) => y.id === id); return m?.turno_id && x.ficha.turnos.some((t) => t.id === m.turno_id) ? `/calidad/proceso?turno=${m.turno_id}&corregir=${id}` : null; } : undefined} /></section>}
        <section className="cal-tarjeta" aria-label="Decisiones"><h2>Decisiones</h2>
          {c.cambios.length === 0 && <p className="cal-nada">Todavía no hay decisiones.</p>}
          <ul className="cal-linea">{c.cambios.filter((k) => k.tipo !== 'reclasificacion').map((k) => <li key={k.id}><p><strong>{nombreEstadoLote(k.estado_anterior)} → {nombreEstadoLote(k.estado_nuevo)}</strong></p><p className="detalle">{fechaHoraBo(k.creado_en)} · {k.automatico ? 'Automático' : k.usuario?.nombre ?? '—'}{k.motivo ? ` · ${k.motivo}` : ''}</p></li>)}</ul></section>
      </div>,
      <Link className="boton secundario" href="/calidad/historial">← Volver al historial</Link>,
    );
  }

  const hoy = hoyBolivia(); const hace30 = new Date(Date.parse(`${hoy}T12:00:00Z`) - 30 * 86_400_000).toISOString().slice(0, 10);
  const hasta = fechaValida(textoDe(s.hasta)) ? textoDe(s.hasta) : hoy; const desde0 = fechaValida(textoDe(s.desde)) ? textoDe(s.desde) : hace30; const desde = desde0 > hasta ? hasta : desde0;
  const f = { q: textoDe(s.q), tipo: textoDe(s.tipo), estado: textoDe(s.estado), responsable: textoDe(s.responsable) };
  const { modulo, filas } = await cargarHistorial(supabase, desde, hasta);
  if (!modulo) return marco(<SinModulo href="/lotes" texto="Ir a Lotes" />);
  const lista = filtrarHistorial(filas, f); const responsables = [...new Set(filas.map((x) => x.responsable))].sort((a, b) => a.localeCompare(b));
  return marco(
    <div className="cal-detalle">
      <form action="/calidad/historial" className="cal-tarjeta cal-filtros" role="search" aria-label="Filtros del historial">
        <label><span className="etiqueta-campo">Lote, producto o ticket</span><input type="search" name="q" defaultValue={f.q} /></label>
        <label><span className="etiqueta-campo">Desde</span><input type="date" name="desde" defaultValue={desde} max={hoy} /></label>
        <label><span className="etiqueta-campo">Hasta</span><input type="date" name="hasta" defaultValue={hasta} max={hoy} /></label>
        <label><span className="etiqueta-campo">Registro</span><select name="tipo" defaultValue={f.tipo}><option value="">Todos</option>{TIPOS.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select></label>
        <label><span className="etiqueta-campo">Estado</span><select name="estado" defaultValue={f.estado}><option value="">Todos</option>{ESTADOS.map((e) => <option key={e}>{e}</option>)}</select></label>
        <label><span className="etiqueta-campo">Responsable</span><select name="responsable" defaultValue={f.responsable}><option value="">Todos</option>{responsables.map((r) => <option key={r}>{r}</option>)}</select></label>
        <button className="boton">Buscar</button>
      </form>
      <section className="cal-tarjeta" aria-label="Registros">
        <h2>Registros <span className="cal-cuenta">{lista.length} entre el {fechaBo(desde)} y el {fechaBo(hasta)}</span></h2>
        {lista.length === 0 ? <p className="cal-nada">No hay registros con esos filtros. Amplíe las fechas o quite un filtro.</p> : (
          <div className="tabla-desplazable"><table className="tabla-valores"><thead><tr><th>Fecha y hora</th><th>Registro</th><th>Referencia</th><th>Producto</th><th>Resultado</th><th>Estado</th><th>Responsable</th></tr></thead><tbody>
            {lista.slice(0, MAXIMO).map((x) => <tr key={x.clave}><td>{fechaHoraBo(x.en)}</td><td>{x.que}</td><td>{x.href ? <Link href={x.href}>{x.referencia}</Link> : x.referencia}</td><td>{x.producto}</td><td><span className={`etiqueta-estado ${x.tono}`}>{x.resultado}</span></td><td>{x.estado}</td><td>{x.responsable}</td></tr>)}
          </tbody></table></div>)}
        {lista.length > MAXIMO && <p className="ayuda-campo">Se muestran los {MAXIMO} más recientes. Acorte las fechas para ver el resto.</p>}
      </section>
    </div>,
  );
}
