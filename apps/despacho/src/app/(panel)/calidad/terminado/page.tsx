import Link from 'next/link';
import { cargarLoteParaEvaluar, hayModulo, cargarLotesPorDictaminar, contextoCalidad, textoDe, uuidDe, type LoteCalidad } from '@/lib/calidadOperativaServidor';
import { ordenarLotes, textoFaltante, textoRequisito, vigentes } from '@/lib/calidadOperativa';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { nombrePresentacion } from '@/lib/lotes';
import { claseEstadoLote, nombreEstadoLote } from '@/lib/lotesProducidos';
import { kg } from '@/lib/recepciones';
import AvisoLectura from '@/componentes/AvisoLectura';
import MarcoCalidad, { ListaPendientes, SinModulo, type Pendiente } from '../MarcoCalidad';
import { ListaMuestras } from '../Muestras';
import TablaEvaluacion from '../TablaEvaluacion';
import { VincularMuestras } from '../proceso/FormularioDesviacion';
import FormularioEvaluacion, { FormularioDictamen, RevisionFaltantes } from './FormularioEvaluacion';

export const dynamic = 'force-dynamic';

const ETAPAS = [['inicio', 'Inicio'], ['medio', 'Medio'], ['final', 'Final']] as const;
const pendiente = (l: LoteCalidad): Pendiente => ({
  id: l.id, href: `/calidad/terminado?lote=${l.id}`, titulo: l.codigo, detalle: `${l.producto?.nombre ?? '—'} · ${nombrePresentacion(l.presentacion)}`,
  estado: [nombreEstadoLote(l.estado), l.abiertas ? `${l.abiertas} ${l.abiertas === 1 ? 'desviación abierta' : 'desviaciones abiertas'}` : null, fechaBo(l.fecha_produccion)].filter(Boolean).join(' · '),
  tono: l.estado === 'retenido' || l.abiertas ? 'pendiente' : l.estado === 'en_analisis' ? 'alerta' : 'gris',
});

/** Vista 3 · Producto terminado: una evaluación por lote, con sus turnos, silos y controles a la vista. */
export default async function PaginaCalidadTerminado({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const s = await searchParams;
  const elegido = uuidDe(s.lote); const corregir = uuidDe(s.corregir); const q = textoDe(s.q);
  const { supabase, permisos, planta, funcion, usuario, tolerancia } = await contextoCalidad();
  const marco = (cuerpo: React.ReactNode) => <><AvisoLectura /><MarcoCalidad vista="/calidad/terminado" planta={planta} funcion={funcion} bajada="Una evaluación por lote representativo. La ubicación del producto la lleva Almacenes.">{cuerpo}</MarcoCalidad></>;
  if (!(await hayModulo())) return marco(<SinModulo href={elegido ? `/lotes/${elegido}` : '/lotes'} texto="Abrir la calidad del lote" />);
  const lotes = ordenarLotes(await cargarLotesPorDictaminar(supabase, q));
  const id = elegido ?? lotes[0]?.id ?? null;
  const x = id ? await cargarLoteParaEvaluar(supabase, id) : null;
  if (x === 'sin_modulo') return marco(<SinModulo href={elegido ? `/lotes/${elegido}` : '/lotes'} texto="Abrir la calidad del lote" />);

  let detalle: React.ReactNode;
  if (!x) detalle = <div className="cal-vacio"><p>{elegido ? 'Ese lote no existe o no es de producto terminado.' : 'No hay lotes por dictaminar.'}</p></div>;
  else {
    const { lote, ficha, plantilla } = x;
    const enTramite = !['rechazado', 'en_reproceso'].includes(lote.estado);
    const faltan = x.requisitos.filter((r) => !r.cumple && !r.exige_motivo); const pideMotivo = x.requisitos.some((r) => !r.cumple && r.exige_motivo);
    const heredado = lote.presentacion !== 'granel' && ficha.origenes.length > 0;
    const vig = vigentes(x.analisis);
    const activos = x.parametros.filter((p) => p.activo); const dePlanta = activos.filter((p) => p.momento === 'planta'); const deLab = activos.filter((p) => p.momento === 'laboratorio');
    const faltantes = ficha.faltantes ?? []; const porRevisar = faltantes.some((f) => !f.revisado_en);
    const kilos = kg(Number(lote.kg_producidos));
    const formulario = (tipo: 'planta' | 'laboratorio', etapa: 'inicio' | 'medio' | 'final' | null) => {
      const ultimo = vig.find((a) => a.tipo === tipo && a.etapa === etapa) ?? null;
      const previa = ultimo && (ultimo.parcial || ultimo.id === corregir) ? ultimo : null;
      // En tres etapas cada informe trae sus aflatoxinas; lo demás puede venir en cualquiera y se exige al liberar.
      const campos = (tipo === 'planta' ? dePlanta : deLab).map((p) => (etapa && !/aflatoxina/i.test(p.nombre) ? { ...p, obligatorio: false } : p));
      return <FormularioEvaluacion key={`${lote.id}:${tipo}:${etapa}:${previa?.id ?? ultimo?.id ?? 'nueva'}:${ficha.version}`} lote={lote.id} usuario={usuario} tipo={tipo} etapa={etapa} parametros={campos} version={ficha.version} kg={kilos} claseRegistrada={lote.producto?.clase_tamano ?? null} tolerancia={tolerancia} previa={previa} />;
    };
    const cubre = (tipo: 'planta' | 'laboratorio', etapa: string | null = null) => {
      const a = vig.find((y) => y.tipo === tipo && y.etapa === etapa);
      if (!a) return { texto: 'Pendiente', clase: 'alerta' };
      if (a.parcial) return { texto: 'Avance sin terminar', clase: 'alerta' };
      if (a.cubre_lote === null) return { texto: 'Registrado antes del módulo', clase: 'gris' };
      if (!a.cubre_lote) return { texto: 'Cubre solo una parte', clase: 'alerta' };
      return a.version_lote === ficha.version ? { texto: 'Cubre el lote', clase: 'ok' } : { texto: 'El lote recibió producción: reevaluar', clase: 'pendiente' };
    };
    const seccion = (tipo: 'planta' | 'laboratorio', etapa: 'inicio' | 'medio' | 'final' | null, titulo: string) => {
      const c = cubre(tipo, etapa); const ultimo = vig.find((a) => a.tipo === tipo && a.etapa === etapa); const corrigiendo = !!ultimo && ultimo.id === corregir;
      return (
        <section key={`${tipo}:${etapa}`} className="cal-tarjeta" aria-label={titulo}>
          <div className="cal-encabezado"><h2>{titulo}</h2><span className={`etiqueta-estado ${c.clase}`}>{c.texto}</span></div>
          {ultimo && <p className="detalle">Muestra {ultimo.tomada_en ? fechaHoraBo(ultimo.tomada_en) : fechaBo(ultimo.fecha_muestra)} · registró {ultimo.usuario?.nombre ?? '—'}{ultimo.numero_informe ? ` · informe ${ultimo.numero_informe}` : ''}{tipo === 'laboratorio' && !ultimo.archivos.length ? ' · sin archivo de respaldo' : ''}. <Link href={`/calidad/historial?lote=${lote.id}`}>Ver versiones ›</Link></p>}
          {permisos.registraLotes && enTramite && (
            <details open={corrigiendo || (!heredado && (!ultimo || ultimo.parcial || c.clase === 'pendiente'))}>
              <summary>{corrigiendo ? 'Corregir la última versión' : ultimo?.parcial ? 'Continuar el avance' : ultimo ? 'Registrar otra muestra' : tipo === 'laboratorio' ? 'Cargar informe externo' : 'Registrar control'}</summary>
              {formulario(tipo, etapa)}
            </details>
          )}
          {ultimo && !ultimo.parcial && !corrigiendo && permisos.registraLotes && enTramite && <p><Link className="boton secundario boton-chico" href={`/calidad/terminado?lote=${lote.id}&corregir=${ultimo.id}`}>Corregir</Link></p>}
        </section>
      );
    };
    detalle = (
      <>
        <section className="cal-tarjeta" aria-label="Lote">
          <div className="cal-encabezado"><h2>{lote.codigo}</h2><span className={`etiqueta-estado ${claseEstadoLote(lote.estado)}`}>{nombreEstadoLote(lote.estado)}</span>{!!ficha.abiertas && <Link href="/calidad/proceso" className="etiqueta-estado pendiente">{ficha.abiertas} {ficha.abiertas === 1 ? 'desviación abierta' : 'desviaciones abiertas'}</Link>}</div>
          <dl className="cal-datos">
            <div><dt>Producto</dt><dd>{lote.producto?.nombre}</dd></div>
            <div><dt>Presentación</dt><dd>{nombrePresentacion(lote.presentacion)}</dd></div>
            <div><dt>Producido</dt><dd>{kilos} · {fechaBo(lote.fecha_produccion)}</dd></div>
            <div><dt>Turnos</dt><dd>{ficha.turnos.map((t) => `${t.turno} ${fechaBo(t.fecha)}${t.silos.length ? ` (silo ${t.silos.join(', ')})` : ''}`).join(' · ') || 'Sin turno vinculado'}</dd></div>
            {ficha.origenes.length > 0 && <div><dt>Lotes de silo de origen</dt><dd>{ficha.origenes.map((o) => <span key={o.id}><Link href={`/calidad/terminado?lote=${o.id}`}>{o.codigo}</Link> · {nombreEstadoLote(o.estado)} </span>)}</dd></div>}
          </dl>
          {heredado && <p className="ayuda-campo">Estos sacos heredan la calidad de todos sus lotes de silo: ninguno puede estar retenido ni pendiente.</p>}
          {lote.presentacion !== 'granel' && !lote.nave && <p className="mensaje-aviso">Falta la ubicación del lote. La registra Almacenes; mientras tanto no se libera. <Link href={`/lotes/${lote.id}`}>Abrir la ficha del lote ›</Link></p>}
          <VincularMuestras lote={lote.id} muestras={permisos.registraLotes ? x.sinVincular : []} />
        </section>

        {plantilla.control_fisico && seccion('planta', null, 'Control de planta (IR-FT-001)')}
        {!plantilla.control_fisico && dePlanta.length > 0 && seccion('planta', null, 'Control de planta')}
        {!ficha.externo ? (
          <section className="cal-tarjeta" aria-label="Informe externo"><h2>Informe externo</h2><p>La plantilla autorizada de {plantilla.nombre} no exige informe externo.</p>
            {deLab.length > 0 && permisos.registraLotes && enTramite && <details open={vig.some((a) => a.tipo === 'laboratorio' && (a.parcial || a.id === corregir))}><summary>Cargar un informe de todos modos</summary>{formulario('laboratorio', null)}</details>}</section>
        ) : plantilla.muestreo_tres_etapas ? ETAPAS.map(([e, n]) => seccion('laboratorio', e, `Informe externo · muestra de ${n.toLowerCase()}`)) : seccion('laboratorio', null, 'Informe externo')}

        <section className="cal-tarjeta" aria-label="Evaluación"><h2>Resultados frente a la ficha</h2><TablaEvaluacion filas={ficha.evaluacion} /></section>
        {(plantilla.control_rojo_fenol || x.rojo.length > 0 || x.seleccion.length > 0) && <section className="cal-tarjeta" aria-label="Controles en proceso"><h2>Controles en proceso vinculados</h2><details open={x.rojo.length + x.seleccion.length <= 4}><summary>{x.rojo.length + x.seleccion.length} {x.rojo.length + x.seleccion.length === 1 ? 'muestra' : 'muestras'}</summary><ListaMuestras rojo={x.rojo} seleccion={x.seleccion} enlaces={x.enlaces} /></details></section>}

        {faltantes.length > 0 && <section className="cal-tarjeta" aria-label="Controles omitidos">
          <div className="cal-encabezado"><h2>Controles de rojo fenol omitidos</h2><span className={`etiqueta-estado ${porRevisar ? 'alerta' : 'gris'}`}>{porRevisar ? 'Por revisar' : 'Revisados'}</span></div>
          <ul className="cal-linea">{faltantes.map((f) => <li key={`${f.equipo}:${f.fecha}:${f.desde}`}><p><strong>{f.equipo}</strong> · {fechaHoraBo(f.desde)} a {fechaHoraBo(f.hasta)}</p><p className="detalle">{textoFaltante(f)}{f.revisado_en && ` Revisado el ${fechaHoraBo(f.revisado_en)}: ${f.nota}`}</p></li>)}</ul>
          {porRevisar && lote.estado !== 'liberado' && enTramite && (ficha.autorizado && !ficha.impedido ? <RevisionFaltantes lote={lote.id} />
            : <p className="ayuda-campo">{ficha.activo ? 'Los revisa una persona autorizada para Calidad antes del dictamen.' : 'Se revisan antes del dictamen: quien libera escribe el fundamento.'}</p>)}
        </section>}

        <section className="cal-tarjeta" aria-label="Dictamen">
          <h2>Dictamen</h2>
          <ul className="requisitos-liberar">{x.requisitos.map((r) => <li key={r.requisito} className={r.cumple ? 'cumple' : r.exige_motivo ? 'aviso' : 'falta'}><span aria-hidden="true">{r.cumple ? '✓' : r.exige_motivo ? '!' : '○'}</span><div className="texto-requisito">{textoRequisito(r.requisito)}<span className="solo-lector">{r.cumple ? ' (cumplido)' : ' (pendiente)'}</span>{!r.cumple && r.exige_motivo && <small> Lo decide Calidad y queda escrito.</small>}</div></li>)}</ul>
          {!permisos.registraLotes ? <p className="mensaje-aviso">Usted puede consultar. El dictamen lo registra el personal autorizado.</p>
            : !enTramite ? <p className="mensaje-aviso">El lote está {nombreEstadoLote(lote.estado).toLowerCase()}. <Link href={`/lotes/${lote.id}`}>Continuar en su ficha ›</Link></p>
            : lote.estado === 'liberado' ? <><p className="mensaje-ok">Lote liberado. <Link href={`/lotes/${lote.id}/coa`}>Ver el certificado ›</Link></p><FormularioDictamen lote={lote.id} version={ficha.version} estado={lote.estado} faltan={1} pideMotivo={false} impedido={null} /></>
            : <FormularioDictamen lote={lote.id} version={ficha.version} estado={lote.estado} faltan={faltan.length} pideMotivo={pideMotivo}
                impedido={ficha.impedido ? `Usted ${ficha.impedido}: no puede liberar este lote. Retenerlo sí.` : ficha.activo && !ficha.autorizado ? 'La liberación la da una persona autorizada para Calidad. Usted puede retener.' : null} />}
          {lote.estado !== 'liberado' && <p className="ayuda-campo">Rechazo, reproceso y separación de una fracción: en la <Link href={`/lotes/${lote.id}`}>ficha del lote</Link>.</p>}
        </section>
      </>
    );
  }
  return marco(
    <div className="cal-cuerpo">
      <ListaPendientes titulo="Lotes por dictaminar" lista={lotes.slice(0, 80).map(pendiente)} activo={x ? x.lote.id : null} buscar={{ ruta: '/calidad/terminado', q, texto: 'Lote, producto o fecha' }} vacio={q ? 'Ningún lote coincide.' : 'No hay lotes por dictaminar.'} />
      <div className="cal-detalle">{detalle}</div>
    </div>,
  );
}
