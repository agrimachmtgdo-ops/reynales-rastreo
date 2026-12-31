import Link from 'next/link';
import { redirect } from 'next/navigation';
import { cargarContramuestras, cargarDesviacion, cargarProceso, contextoCalidad, firmar, uuidDe, type Desviacion } from '@/lib/calidadOperativaServidor';
import { NOMBRE_RESOLUCION, puntosProceso, vigentes, type PuntoProceso, type TurnoProceso } from '@/lib/calidadOperativa';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import AvisoLectura from '@/componentes/AvisoLectura';
import MarcoCalidad, { ListaPendientes, SinModulo, type Pendiente } from '../MarcoCalidad';
import { Archivos, ListaMuestras } from '../Muestras';
import { FormularioRojo, FormularioSeleccion } from './FormularioMuestra';
import { FormularioCierre, FormularioSeguimiento } from './FormularioDesviacion';

export const dynamic = 'force-dynamic';

const TONO: Record<PuntoProceso['situacion']['tipo'], Pendiente['tono']> = { atrasado: 'pendiente', sin_horario: 'alerta', al_dia: 'ok', parado: 'gris', cerrado: 'gris' };
const nombreTurno = (t: Pick<TurnoProceso, 'fecha' | 'turno'>) => `Turno ${t.turno.replace(/^turno\s+/i, '').toLowerCase()} del ${fechaBo(t.fecha)}`;
const enlacePunto = (p: PuntoProceso) => `/calidad/proceso?turno=${p.turno.id}${p.equipo ? `&equipo=${p.equipo.id}` : ''}`;

/** Vista 2 · Control en proceso: cada extrusora con su propio reloj, la selección de soya y las desviaciones. */
export default async function PaginaCalidadProceso({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const s = await searchParams;
  const { supabase, permisos, planta, funcion, usuario, tolerancia } = await contextoCalidad();
  const datos = await cargarProceso(supabase);
  const marco = (cuerpo: React.ReactNode) => <><AvisoLectura /><MarcoCalidad vista="/calidad/proceso" planta={planta} funcion={funcion} bajada="Pruebas por extrusora y control de selección, con la hora real de la muestra. Una extrusora nunca cubre a la otra.">{cuerpo}</MarcoCalidad></>;
  if (datos === 'sin_modulo') return marco(<SinModulo href="/produccion/turnos" texto="Ir a Turnos" />);
  if (datos === 'sin_permiso') return marco(<p className="mensaje-error">No tiene permiso para ver el control en proceso, o no se pudo leer. Vuelva a intentarlo.</p>);
  const puntos = puntosProceso(datos.estado.turnos, new Date().getTime());
  const desviacionId = uuidDe(s.desviacion); const corregirId = uuidDe(s.corregir);
  const desviacion = desviacionId ? datos.abiertas.find((d) => d.id === desviacionId) ?? await cargarDesviacion(supabase, desviacionId) : null;
  const corregirRojo = datos.rojo.find((m) => m.id === corregirId) ?? null; const corregirSel = datos.seleccion.find((m) => m.id === corregirId) ?? null;
  const turnoId = corregirRojo?.turno_id ?? corregirSel?.turno_id ?? uuidDe(s.turno); const equipoId = corregirRojo?.equipo_id ?? uuidDe(s.equipo);
  const punto = desviacionId ? null : puntos.find((p) => p.turno.id === turnoId && (!equipoId || p.equipo?.id === equipoId)) ?? (turnoId ? null : puntos[0] ?? null);
  // El que pulsa una desviación que ya no existe vuelve a la lista.
  if (desviacionId && !desviacion) redirect('/calidad/proceso');

  const observada = (d: Desviacion): Pendiente => ({
    id: d.id, href: `/calidad/proceso?desviacion=${d.id}`, titulo: d.descripcion, detalle: d.prueba?.lote?.codigo ?? d.seleccion?.lote?.codigo ?? 'Sin lote todavía',
    estado: d.seguimientos.some((x) => x.contramuestra_prueba_id || x.contramuestra_seleccion_id) ? 'Con contramuestra: la cierra Calidad' : d.seguimientos.length ? 'Falta la nueva muestra' : 'Falta el seguimiento', tono: 'pendiente',
  });
  const lista = puntos.map((p): Pendiente => ({ id: p.clave, href: enlacePunto(p), titulo: p.equipo?.nombre ?? `Selección · ${p.turno.linea_nombre}`, detalle: nombreTurno(p.turno), estado: [p.situacion.texto, p.equipo?.omitidos ? `${p.equipo.omitidos} ${p.equipo.omitidos === 1 ? 'omitido' : 'omitidos'}` : null].filter(Boolean).join(' · '), tono: TONO[p.situacion.tipo] }));

  let detalle: React.ReactNode;
  if (desviacion) {
    const rojo = desviacion.prueba; const sel = desviacion.seleccion; const lote = rojo?.lote_id ?? sel?.lote_id ?? null;
    const contra = await cargarContramuestras(supabase, desviacion);
    const enlaces = await firmar(supabase, [...desviacion.seguimientos.flatMap((x) => x.evidencias), ...(rojo?.fotos ?? []), ...contra.rojo.flatMap((m) => m.fotos)]);
    const abierta = !desviacion.cerrada_en;
    // La contramuestra es del mismo turno, equipo o punto y lote que la observada, con su hora real aunque el turno haya terminado.
    // Una prueba del formulario anterior no dice de qué extrusora salió: se ofrece cada una de las que trabajaron para su lote.
    const codigo = rojo?.lote?.codigo ?? sel?.lote?.codigo ?? '';
    const datosDesviacion = { id: desviacion.id, lote: lote ? { id: lote, codigo } : null };
    const opciones = rojo ? (rojo.turno_id && rojo.equipo_id ? [{ turno: rojo.turno_id, equipo: { id: rojo.equipo_id, nombre: rojo.equipo?.nombre ?? 'Extrusora' } }]
      : datos.estado.turnos.filter((t) => lote && t.lotes.some((l) => l.id === lote)).flatMap((t) => t.equipos.map((e) => ({ turno: t.id, equipo: { id: e.id, nombre: `${e.nombre} · ${nombreTurno(t)}` } })))) : [];
    const productoSel = sel ? datos.productos.find((p) => p.parametros.some((x) => sel.limites.some((l) => l.id === x.id))) : undefined;
    const conSeguimiento = desviacion.seguimientos.some((x) => x.accion); const sinContra = !contra.rojo.length && !contra.seleccion.length;
    detalle = (
      <>
        <section className="cal-tarjeta" aria-label="Desviación">
          <div className="cal-encabezado"><h2>{desviacion.descripcion}</h2><span className={`etiqueta-estado ${abierta ? 'pendiente' : 'gris'}`}>{abierta ? 'Abierta' : 'Cerrada'}</span></div>
          <p className="detalle">La abrió el registro de {desviacion.abrio?.nombre ?? '—'} el {fechaHoraBo(desviacion.abierta_en)}.{lote && <> <Link href={`/calidad/terminado?lote=${lote}`}>Ver el lote ›</Link></>}</p>
          <h3>Prueba observada</h3>
          <ListaMuestras rojo={rojo ? [rojo] : []} seleccion={sel ? [sel] : []} enlaces={enlaces} />
          {!abierta && <p className="mensaje-ok">{NOMBRE_RESOLUCION[desviacion.resolucion!] ?? desviacion.resolucion}: {desviacion.resolucion_motivo}. Cerró {desviacion.cerro?.nombre ?? '—'} el {fechaHoraBo(desviacion.cerrada_en)}.</p>}
        </section>
        <section className="cal-tarjeta" aria-label="Seguimiento">
          <h2>Seguimiento</h2>
          {desviacion.seguimientos.filter((x) => x.accion).length === 0 && <p className="cal-nada">Todavía no se anotó a quién se avisó ni qué se hizo.</p>}
          <ul className="cal-linea">{desviacion.seguimientos.filter((x) => x.accion).sort((a, b) => a.creado_en.localeCompare(b.creado_en)).map((x) => (
            <li key={x.id}><p><strong>{x.accion}</strong></p><p className="detalle">Se avisó a {x.avisado_a} · registró {x.usuario?.nombre ?? '—'} el {fechaHoraBo(x.creado_en)}</p>
              {x.sin_evidencia && <p className="detalle">Sin evidencia: {x.sin_evidencia}</p>}<Archivos rutas={x.evidencias} enlaces={enlaces} texto="Evidencia" /></li>))}</ul>
          {abierta && permisos.registraLotes && <details open={!desviacion.seguimientos.some((x) => x.accion)}><summary>Anotar seguimiento</summary><FormularioSeguimiento key={desviacion.seguimientos.length} id={desviacion.id} usuario={usuario} lote={lote} /></details>}
        </section>
        <section className="cal-tarjeta" aria-label="Contramuestra">
          <h2>Contramuestra</h2>
          <ListaMuestras rojo={contra.rojo} seleccion={contra.seleccion} enlaces={enlaces} />
          {abierta && permisos.registraLotes && opciones.map((o) => (
            <details key={`${o.turno}:${o.equipo.id}`} open={conSeguimiento && sinContra && opciones.length === 1}><summary>Registrar nueva muestra · {o.equipo.nombre}</summary>
              <FormularioRojo usuario={usuario} turno={{ id: o.turno, lotes: [], equipo: o.equipo }} tolerancia={tolerancia} desviacion={datosDesviacion} /></details>))}
          {abierta && permisos.registraLotes && sel && productoSel && (
            <details open={conSeguimiento && sinContra}><summary>Registrar nueva muestra · {sel.punto}</summary>
              <FormularioSeleccion usuario={usuario} turno={{ id: sel.turno_id, lotes: [], equipo: null }} tolerancia={tolerancia} productos={datos.productos} puntos={[]}
                desviacion={{ ...datosDesviacion, seleccion: { punto: sel.punto, producto: productoSel.id, medir: sel.limites.filter((l) => !sel.fuera_limite.length || sel.fuera_limite.includes(l.nombre)).map((l) => l.nombre) } }} /></details>)}
          {abierta && permisos.registraLotes && !opciones.length && !productoSel && <p className="mensaje-aviso">No se encontró el turno en que se produjo ese lote. Calidad decide el lote en su ficha.</p>}
        </section>
        {abierta && <section className="cal-tarjeta" aria-label="Cierre de Calidad"><h2>Cierre de Calidad</h2>
          {datos.estado.autorizado ? <FormularioCierre id={desviacion.id} /> : <p className="mensaje-aviso">La cierra una persona autorizada para Calidad que no haya tomado la muestra. Una prueba conforme posterior no la cierra sola.</p>}</section>}
      </>
    );
  } else if (punto) {
    const { turno, equipo, situacion } = punto;
    const rojo = datos.rojo.filter((m) => m.turno_id === turno.id && m.equipo_id === equipo?.id); const seleccion = equipo ? [] : datos.seleccion.filter((m) => m.turno_id === turno.id);
    const enlaces = await firmar(supabase, rojo.flatMap((m) => m.fotos));
    const sinLote = vigentes(rojo).filter((m) => !m.lote_id).length + vigentes(seleccion).filter((m) => !m.lote_id).length;
    detalle = (
      <>
        <section className="cal-tarjeta" aria-label="Punto de control">
          <div className="cal-encabezado"><h2>{equipo?.nombre ?? 'Control de selección'}</h2><span className={`etiqueta-estado ${TONO[situacion.tipo]}`}>{situacion.texto}</span></div>
          <dl className="cal-datos">
            <div><dt>Turno</dt><dd>{nombreTurno(turno)} · {turno.estado === 'abierto' ? 'abierto' : 'cerrado'}</dd></div>
            <div><dt>Línea</dt><dd>{turno.linea_nombre}</dd></div>
            <div><dt>Jefe de turno</dt><dd>{turno.jefe ?? '—'}</dd></div>
            <div><dt>Lote</dt><dd>{turno.lotes.map((l) => l.codigo).join(', ') || 'Todavía sin lote'}</dd></div>
            {equipo && <div><dt>Arranque declarado</dt><dd>{equipo.sin_trabajo ? 'No trabajó en el turno' : equipo.arranque ? fechaHoraBo(equipo.arranque) : 'Sin declarar'}</dd></div>}
            {equipo && <div><dt>Última prueba</dt><dd>{equipo.ultima ? fechaHoraBo(equipo.ultima) : 'Ninguna'} · se pide cada {turno.intervalo} min</dd></div>}
            {equipo && !!equipo.omitidos && <div><dt>Controles omitidos</dt><dd>{equipo.omitidos} según la marcha declarada. Los revisa Calidad antes del dictamen.</dd></div>}
          </dl>
          {situacion.tipo === 'sin_horario' && <p className="mensaje-aviso">Producción todavía no declaró a qué hora arrancó esta extrusora: no se puede saber si está atrasada. <Link href={`/produccion/turnos/${turno.id}`}>Abrir el turno ›</Link></p>}
          {sinLote > 0 && turno.lotes.length > 0 && <p className="mensaje-aviso">{sinLote === 1 ? 'Una muestra sigue' : `${sinLote} muestras siguen`} sin lote. {turno.lotes.map((l) => <Link key={l.id} href={`/calidad/terminado?lote=${l.id}`}>Vincular en {l.codigo} › </Link>)}</p>}
        </section>
        {permisos.registraLotes ? (
          <section className="cal-tarjeta" aria-label="Registrar control">
            <h2>{corregirRojo || corregirSel ? 'Corregir el control' : 'Registrar control'}</h2>
            {equipo ? <FormularioRojo key={`${punto.clave}:${corregirRojo?.id ?? rojo.length}`} usuario={usuario} turno={{ id: turno.id, lotes: turno.lotes, equipo }} tolerancia={tolerancia} corrige={corregirRojo} />
              : <FormularioSeleccion key={`${punto.clave}:${corregirSel?.id ?? seleccion.length}`} usuario={usuario} turno={{ id: turno.id, lotes: turno.lotes, equipo: null }} tolerancia={tolerancia} productos={datos.productos} puntos={[...new Set(datos.seleccion.map((m) => m.punto))]} corrige={corregirSel} />}
          </section>
        ) : <p className="mensaje-aviso">Usted puede consultar. Los controles los registran producción, almacén, logística o el administrador.</p>}
        <section className="cal-tarjeta" aria-label="Muestras del turno"><h2>Muestras de este turno</h2>
          <ListaMuestras rojo={rojo} seleccion={seleccion} enlaces={enlaces} corregir={permisos.registraLotes ? (id) => `${enlacePunto(punto)}&corregir=${id}` : undefined} /></section>
      </>
    );
  } else detalle = <div className="cal-vacio"><p>{turnoId ? 'Ese turno ya no está en curso ni es reciente. Sus pruebas están en el historial.' : 'No hay turnos en curso ni recientes.'}</p><Link className="boton secundario" href={turnoId ? '/calidad/historial' : '/produccion/turnos'}>{turnoId ? 'Ir al historial' : 'Ir a Turnos'}</Link></div>;

  return marco(
    <div className="cal-cuerpo">
      <div className="cal-detalle">
        {datos.abiertas.length > 0 && <ListaPendientes titulo="Desviaciones abiertas" lista={datos.abiertas.map(observada)} activo={desviacion?.id ?? null} vacio="" />}
        <ListaPendientes titulo="Puntos de control" lista={lista} activo={punto?.clave ?? null} vacio="No hay turnos en curso ni recientes." />
      </div>
      <div className="cal-detalle">{detalle}</div>
    </div>,
  );
}
