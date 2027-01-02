import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import { faltaMigracion, mensajeLectura } from '@/lib/errores';
import { horaLaPaz } from '@/lib/alarmas';
import { aQuienLlamar, AVISO_CALIDAD, estadoFuente, luzPorteria, mismaPlaca, puertaVencida, seLeyo, situacionSalida, textoExcepcion, textoFuente, textoLotes, type AvisosCamion, type EstadoFuente, type FilaRecordada } from '@/lib/porteria';
import { marcarEntrada, marcarSalida, salidaVentaLocal } from './acciones';
import UltimaLista from './UltimaLista';
import AvisoContado from '@/componentes/AvisoContado';
import AvisoLotes from '@/componentes/AvisoLotes';
import type { ContadoRechazado } from '@/lib/contadoImpago';
import { leerContadoRechazados } from '@/lib/contadoImpagoServidor';
import ExpedienteSalida from '@/componentes/ExpedienteSalida';
import { FormularioEvidencia, FormularioSalida } from '@/componentes/SalidaIrregular';
import { antiguedad, comoObjecion, ESTADO_SALIDA, type LoteAntesDeSalir, type SalidaPorRegularizar } from '@/lib/calidadSalidas';
import { objecionesAntesDeSalir } from '@/lib/calidadSalidasServidor';

export const dynamic = 'force-dynamic';

type CamionPorteria = {
  asignacion_id: string; placa: string; chofer: string | null; transportista: string | null; destino: string | null; mision: string | null;
  presentacion: string | null; llegada: string | null; salida: string | null; salida_autorizada: boolean | null;
  puede_salir: boolean; faltantes: string[];
  /** Lo que Gerencia autorizó por excepción para este camión. */
  excepciones?: string[];
  /** Aviso de Calidad y señal de viaje; null si no se pudo leer. */
  avisos?: AvisosCamion | null;
  /** Qué lote objeta Calidad y qué falta; vacío si nada o si la base aún no lo entrega. */
  objeciones?: LoteAntesDeSalir[];
  /** Su venta es al contado y el cobro se rechazó. */
  contado?: ContadoRechazado;
  /** La base ya admite registrar la salida con su hora real. */
  registra?: boolean;
};

/** Expediente de una salida que ocurrió sin autorización. */
type Irregular = {
  asignacion_id: string; salida: string; registro: string | null; placa: string | null; conductor: string | null; pedido: string | null; mision: string | null;
  motivo: string | null; faltaron: string[]; alarma_id: string | null; responsable: string | null; tomada_en: string | null; cerrada_en: string | null; cerrada_por: string | null; cierre: string | null;
};

/** Venta local (VL4): notas del día de cada planta, sin montos. */
type NotaVl = {
  id: string; codigo: string; cliente: string; modalidad: string; estado: string; placa: string | null; conductor: string | null;
  lineas: { producto: string; sacos: number }[] | null; salida_en: string | null;
};

const ZONA = 'America/La_Paz';
/** Pendientes que se muestran al guardia; la lista completa está en el panel. */
const VISIBLES = 20;
const dia = (iso: string) => new Date(iso).toLocaleDateString('en-CA', { timeZone: ZONA });
function cuando(iso: string | null): string {
  if (!iso) return '—';
  const hora = new Date(iso).toLocaleTimeString('es-BO', { timeZone: ZONA, hour: '2-digit', minute: '2-digit', hour12: false });
  const d = dia(iso);
  return d === dia(new Date().toISOString()) ? hora : `${d.slice(8, 10)}/${d.slice(5, 7)}/${d.slice(0, 4)} ${hora}`;
}

/** Pantalla del guardia: buscar la placa, ver si puede salir y marcar entrada o salida. */
export default async function PaginaPorteria({ searchParams }: { searchParams: Promise<{ placa?: string }> }) {
  const { placa: placaBuscada } = await searchParams;
  const placa = (placaBuscada ?? '').slice(0, 20).trim();
  const supabase = await crearClienteServidor();
  // La última lista guardada en el equipo es de esta persona y de nadie más.
  const { data: sesion } = await supabase.auth.getClaims();
  const usuario = sesion?.claims.sub ?? '';
  const [hoy, buscados] = await Promise.all([
    supabase.rpc('porteria_camiones', { p_placa: null }),
    placa ? supabase.rpc('porteria_camiones', { p_placa: placa }) : Promise.resolve({ data: null, error: null }),
  ]);
  const camiones = (hoy.data ?? []) as CamionPorteria[];
  const encontrados = (buscados.data ?? []) as CamionPorteria[];
  const ids = [...new Set([...camiones, ...encontrados].map((c) => c.asignacion_id))];
  const [exc, avi, irr, obj, pen, contado] = await Promise.all([
    ids.length ? supabase.rpc('porteria_excepciones', { p_ids: ids }) : Promise.resolve({ data: [], error: null }),
    ids.length ? supabase.rpc('porteria_avisos', { p_ids: ids }) : Promise.resolve({ data: [], error: null }),
    supabase.rpc('porteria_irregulares', { p_dias: 30 }),
    ids.length ? objecionesAntesDeSalir(supabase, ids) : null,
    supabase.rpc('salidas_irregulares_lista', { p_ver: 'pendientes' }),
    leerContadoRechazados(supabase),
  ]);
  const excepcionesDe = new Map(((exc.data ?? []) as { asignacion_id: string; excepciones: string[] }[]).map((e) => [e.asignacion_id, e.excepciones]));
  const avisosDe = new Map(((avi.data ?? []) as AvisosCamion[]).map((a) => [a.asignacion_id, a]));
  const registra = !pen.error && Array.isArray(pen.data);
  const todas = registra ? pen.data as SalidaPorRegularizar[] : [];
  // Por placa se buscan todas las pendientes, sin límite de días: no se repiten abajo.
  const historicas = placa ? todas.filter((s) => mismaPlaca(s.placa, placa)) : [];
  const pendientes = todas.filter((s) => !historicas.includes(s));
  for (const c of [...camiones, ...encontrados]) {
    c.excepciones = excepcionesDe.get(c.asignacion_id) ?? [];
    c.avisos = avisosDe.get(c.asignacion_id) ?? null;
    c.objeciones = obj?.get(c.asignacion_id) ?? [];
    c.registra = registra;
    c.contado = c.salida ? undefined : contado.find((v) => v.camiones?.includes(c.asignacion_id));
    // La base no lo deja salir ni con motivo escrito: se dice antes de intentarlo.
    if (c.contado?.bloqueada) { c.puede_salir = false; c.faltantes = [...(c.faltantes ?? []), 'Cobro rechazado e impago']; }
  }
  // Lo que ya está entre los pendientes no se repite en la lista de la alarma.
  const irregulares = ((irr.data ?? []) as Irregular[]).filter((i) => !todas.some((p) => p.asignacion_id === i.asignacion_id));
  // Venta local: cada planta se lee aparte; si una falla, las demás se siguen viendo.
  const lecturaPlantas = await supabase.rpc('vl_plantas_lista');
  const plantas = ((lecturaPlantas.data ?? []) as { unidad_id: string; planta: string; activa: boolean }[]).filter((p) => p.activa);
  const coincide = (n: NotaVl) => !placa || mismaPlaca(n.placa, placa) || n.codigo.toUpperCase().includes(placa.toUpperCase());
  const cargasPlanta = await Promise.all(plantas.map(async (p) => {
    const { data, error } = await supabase.rpc('vl_carga_dia', { p_unidad: p.unidad_id });
    const notas = (data ?? []) as NotaVl[];
    return { ...p, error, notas, estado: estadoFuente(error, notas.length) };
  }));
  const objecionesNota = await objecionesAntesDeSalir(supabase, [], cargasPlanta.flatMap((p) => p.notas.filter((n) => n.estado === 'cargada').map((n) => n.id)));
  const leida = new Date().toISOString();
  const hora = horaLaPaz(leida);
  const estadoCamiones = estadoFuente(hoy.error, (hoy.data ?? []).length);
  const reintentar = placa ? `/porteria?placa=${encodeURIComponent(placa)}` : '/porteria';
  const sinPuerta = camiones.filter((c) => !c.salida && c.avisos?.viaje_sin_puerta);
  const enEspera = camiones.filter((c) => !c.salida && !c.avisos?.viaje_sin_puerta);
  // Con la carga cerrada el camión está en planta aunque nadie anotara su llegada.
  const enPlanta = enEspera.filter((c) => c.llegada || c.avisos?.carga);
  const porEntrar = enEspera.filter((c) => !c.llegada && !c.avisos?.carga);
  const salieron = camiones.filter((c) => c.salida);

  return (
    <section className="pt-porteria">
      <header className="pt-cabecera">
        <h1>Portería</h1>
        <p>Busque la placa. En verde el camión puede salir; en ámbar consulte antes de darle salida; en rojo falta algo: no lo deje salir y llame a quien se indica.</p>
      </header>

      <form className="pt-buscar" action="/porteria" method="get" role="search">
        <label htmlFor="pt-placa" className="visualmente-oculto">Placa</label>
        <input id="pt-placa" name="placa" defaultValue={placa} placeholder="Placa, por ejemplo 6273PFK" autoComplete="off"
          autoCapitalize="characters" inputMode="text" maxLength={20} />
        <button className="boton" type="submit">Buscar</button>
      </form>

      {placa && (
        <section aria-labelledby="pt-resultado">
          <h2 id="pt-resultado" className="visualmente-oculto">Resultado de la búsqueda</h2>
          {buscados.error ? (
            <Falla texto={`No se pudo buscar la placa «${placa}». ${mensajeLectura('los camiones', buscados.error)} No significa que el camión no esté registrado: llame a logística antes de dejarlo entrar o salir.`} reintentar={reintentar} />
          ) : encontrados.length === 0
            ? <p className="pt-vacio">Búsqueda reciente: ningún camión con la placa «{placa}» en los últimos 3 días.{historicas.length ? ' Tiene salidas anteriores por regularizar, que se ven abajo.' : ' Llame a logística antes de dejarlo entrar o salir.'}</p>
            : encontrados.map((c) => <Tarjeta key={c.asignacion_id} c={c} />)}
          {pen.error && !faltaMigracion(pen.error) ? <Falla texto={`${mensajeLectura('las salidas por regularizar', pen.error)} Puede haber un pendiente anterior de esta placa.`} reintentar={reintentar} />
            : historicas.length > 0 && <><h3>Pendientes de regularización de esta placa, sin límite de fecha ({historicas.length})</h3>{historicas.map((s) => <Pendiente key={s.id ?? s.asignacion_id} s={s} abierta={historicas.length === 1} />)}<p className="pt-vacio">Ya salieron o su viaje ya inició: aquí no se marca otra salida.</p></>}
        </section>
      )}

      {(lecturaPlantas.error || plantas.length > 0) && (
        <section aria-labelledby="pt-vl" className="pt-hoy">
          <div className="pt-fuente">
            <h2 id="pt-vl">Ventas locales de hoy</h2>
            {lecturaPlantas.error && <Estado estado={estadoFuente(lecturaPlantas.error, 0)} hora={hora} />}
          </div>
          {lecturaPlantas.error && <Falla texto={mensajeLectura('las plantas con venta local', lecturaPlantas.error)} reintentar={reintentar} />}
          {cargasPlanta.map((p) => (
            <div key={p.unidad_id} className="pt-planta">
              <div className="pt-fuente"><h3>{p.planta}</h3><Estado estado={p.estado} hora={hora} /></div>
              {!seLeyo(p.estado) && <Falla texto={mensajeLectura(`las ventas locales de ${p.planta}`, p.error)} reintentar={reintentar} />}
              <UltimaLista usuario={usuario} clave={`vl-${p.unidad_id}`} leida={leida} filas={seLeyo(p.estado) ? p.notas.map(recordarNota) : null} />
              {p.estado === 'con_datos' && !p.notas.some(coincide) && <p className="pt-vacio">Ninguna nota de hoy coincide con «{placa}».</p>}
              {p.notas.filter(coincide).map((n) => <FilaVentaLocal key={n.id} n={n} objeciones={objecionesNota?.get(n.id) ?? []} contado={contado.find((v) => v.id === n.id)} registra={registra} />)}
            </div>
          ))}
        </section>
      )}

      <section aria-labelledby="pt-hoy" className="pt-hoy">
        <div className="pt-fuente"><h2 id="pt-hoy">Camiones de hoy</h2><Estado estado={estadoCamiones} hora={hora} /></div>
        {!seLeyo(estadoCamiones) && <Falla texto={mensajeLectura('los camiones de hoy', hoy.error)} reintentar={reintentar} />}
        <UltimaLista usuario={usuario} clave="camiones" leida={leida} filas={seLeyo(estadoCamiones) ? camiones.map(recordarCamion) : null} />
        {estadoCamiones === 'sin_cargas' && <p className="pt-vacio">No hay camiones programados para hoy.</p>}
        {avi.error && <Falla texto={`${mensajeLectura('los avisos de Calidad de los camiones', avi.error)} Consulte a Calidad antes de dar salida.`} reintentar={reintentar} />}
        {sinPuerta.length > 0 && <h3>Viaje iniciado, puerta sin marcar ({sinPuerta.length})</h3>}
        {sinPuerta.map((c) => <Fila key={c.asignacion_id} c={c} />)}
        {enPlanta.length > 0 && <h3>En planta ({enPlanta.length})</h3>}
        {enPlanta.map((c) => <Fila key={c.asignacion_id} c={c} />)}
        {porEntrar.length > 0 && <h3>Por entrar ({porEntrar.length})</h3>}
        {porEntrar.map((c) => <Fila key={c.asignacion_id} c={c} />)}
        {salieron.length > 0 && <h3>Salieron hoy ({salieron.length})</h3>}
        {salieron.map((c) => <Fila key={c.asignacion_id} c={c} />)}
      </section>

      {((pen.error && !faltaMigracion(pen.error)) || pendientes.length > 0) && (
        <section aria-labelledby="pt-pendientes" className="pt-hoy">
          <h2 id="pt-pendientes">Salidas por regularizar{pendientes.length ? ` (${pendientes.length})` : ''}</h2>
          {pen.error && <Falla texto={mensajeLectura('las salidas por regularizar', pen.error)} reintentar={reintentar} />}
          {pendientes.slice(0, VISIBLES).map((s) => <Pendiente key={s.id ?? s.asignacion_id} s={s} />)}
          {pendientes.length > VISIBLES && <p className="pt-vacio">Se muestran {VISIBLES} de {pendientes.length}. Las demás están en el panel, en «Salidas por regularizar».</p>}
        </section>
      )}

      {(irr.error || irregulares.length > 0) && (
        <section aria-labelledby="pt-irregulares" className="pt-hoy">
          <h2 id="pt-irregulares">Salidas sin autorización, últimos 30 días</h2>
          {irr.error && <Falla texto={mensajeLectura('las salidas sin autorización', irr.error)} reintentar={reintentar} />}
          {irregulares.map((i) => (
            <details key={i.asignacion_id} className="pt-irregular">
              <summary><strong>{i.placa ?? 'Sin placa'}</strong> · {cuando(i.salida)} · {i.cerrada_en ? 'Cerrada' : i.responsable ? `En revisión: ${i.responsable}` : 'Sin responsable'}</summary>
              <dl>
                <dt>Faltaba</dt><dd>{i.faltaron.join(', ')}</dd>
                <dt>Qué pasó</dt><dd>{i.motivo ?? '—'}</dd>
                <dt>Conductor</dt><dd>{i.conductor ?? 'Sin chofer'}</dd>
                <dt>Pedido</dt><dd>{i.pedido ?? 'Sin pedido'} · {i.mision}</dd>
                <dt>Registró</dt><dd>{i.registro ?? '—'}</dd>
                <dt>Alarma</dt><dd>{!i.alarma_id ? 'Se genera en unos minutos' : i.tomada_en ? `La tomó ${i.responsable ?? '—'} · ${cuando(i.tomada_en)}` : 'Abierta, nadie la tomó'}</dd>
                {i.cerrada_en && <><dt>Cierre</dt><dd>{i.cerrada_por ?? 'Automático'} · {cuando(i.cerrada_en)}{i.cierre ? ` · ${i.cierre}` : ''}</dd></>}
              </dl>
            </details>
          ))}
        </section>
      )}
    </section>
  );
}

/** Lo que se recuerda de cada fila para un corte: sin decir «puede salir», porque eso solo vale en el momento. */
const recordarCamion = (c: CamionPorteria): FilaRecordada => ({
  titulo: c.placa,
  texto: `${c.chofer ?? 'Sin chofer'} · ${c.salida ? `salió ${cuando(c.salida)}` : c.llegada ? `entró ${cuando(c.llegada)}` : `presentación ${cuando(c.presentacion)}`}`,
});
const recordarNota = (n: NotaVl): FilaRecordada => ({ titulo: n.placa ?? n.cliente, texto: `${n.codigo}${n.salida_en ? ` · salió ${cuando(n.salida_en)}` : ''}` });

/** Una salida pendiente: su expediente y el formulario que ya existe para regularizarla. */
function Pendiente({ s, abierta }: { s: SalidaPorRegularizar; abierta?: boolean }) {
  return (
    <details className="pt-irregular" open={abierta || undefined}>
      <summary><strong>{s.placa ?? 'Sin placa'}</strong> · {s.calculada ? 'Sin registro' : ESTADO_SALIDA[s.estado]} · {antiguedad(s.dias)}{!s.calculada && s.evidencias.length === 0 ? ' · falta evidencia' : ''}</summary>
      <ExpedienteSalida s={s} />
      {s.id ? <FormularioEvidencia id={s.id} /> : s.asignacion_id ? <FormularioSalida asignacion={s.asignacion_id} desde={s.desde} hasta={s.hasta} anterior={s.origen === 'anterior'} /> : null}
    </details>
  );
}

function Estado({ estado, hora }: { estado: EstadoFuente; hora: string }) {
  return <span className={`pt-estado${seLeyo(estado) ? '' : ' falla'}`}>{textoFuente(estado, hora)}</span>;
}

/** Aviso de una consulta que falló, con el botón para volver a intentarla. */
function Falla({ texto, reintentar }: { texto: string; reintentar: string }) {
  return (
    <div className="pt-falla" role="alert">
      <p>{texto}</p>
      <a className="boton secundario" href={reintentar}>Volver a intentar</a>
    </div>
  );
}

function Acciones({ c }: { c: CamionPorteria }) {
  const soloApp = c.faltantes.length > 0 && c.faltantes.every((f) => f.startsWith('Aplicación'));
  const cargaCerrada = !c.faltantes.includes('Cierre de carga');
  if (c.salida) return null;
  if (c.avisos?.viaje_sin_puerta && puertaVencida(c.avisos.viaje)) return <p className="pt-registros">Ya no se marca aquí: {c.registra ? 'regístrela con su hora real en «Salidas por regularizar».' : 'avise a Logística para que confirme la hora real de salida.'}</p>;
  // El viaje ya inició: la salida se registra con su hora y su evidencia, no se marca una segunda.
  if (c.avisos?.viaje_sin_puerta && c.registra) return <div className="pt-acciones"><p className="pt-registros">El viaje ya inició: no se marca otra salida. Registre la hora real en que cruzó la puerta.</p><details className="pt-ya-salio"><summary>Registrar la salida con su hora</summary><FormularioSalida asignacion={c.asignacion_id} desde={c.avisos.carga ?? c.llegada} /></details></div>;
  return (
    <div className="pt-acciones">
      {!c.llegada && !c.avisos?.viaje_sin_puerta && (
        <FormularioAccion accion={marcarEntrada.bind(null, c.asignacion_id)} boton="Marcar entrada" claseBoton="boton secundario"><span hidden /></FormularioAccion>
      )}
      {c.puede_salir ? (
        <FormularioAccion accion={marcarSalida.bind(null, c.asignacion_id)} boton="Marcar salida"><span hidden /></FormularioAccion>
      ) : c.llegada || cargaCerrada ? (
        <FormularioAccion accion={marcarSalida.bind(null, c.asignacion_id)} boton="Salió igual: registrar" claseBoton="boton peligro"
          confirmar={{
            titulo: soloApp ? `¿El camión ${c.placa} sale sin la aplicación verificada?` : `¿El camión ${c.placa} salió sin autorización?`,
            texto: soloApp
              ? 'La carga está cerrada, pero el teléfono del chofer no se comunicó. Se registra la salida con el motivo y logística recibe el aviso.'
              : `Falta: ${c.faltantes.join(', ')}. Se registra la salida y se avisa de inmediato a gerencia, logística y almacén.`,
            accion: 'Sí, registrar la salida', peligro: true,
            motivo: { etiqueta: 'Qué pasó (al menos 10 letras)', minimo: 10 },
          }}>
          <span hidden />
        </FormularioAccion>
      ) : null}
      {c.registra && (c.llegada || cargaCerrada || c.avisos?.viaje_sin_puerta) && (
        <details className="pt-ya-salio"><summary>Ya salió hace rato: registrar con su hora</summary><FormularioSalida asignacion={c.asignacion_id} desde={c.avisos?.carga ?? c.llegada} /></details>
      )}
    </div>
  );
}

/** Aviso de Calidad: advierte y no impide la salida. En un camión que ya salió, dice con qué aviso salió. */
function AvisoCalidad({ c }: { c: CamionPorteria }) {
  const calidad = c.avisos?.calidad ?? [];
  if (!c.salida && c.objeciones?.length) return <AvisoLotes titulo={c.objeciones.some((o) => o.impide) ? 'No puede salir: falta Calidad' : AVISO_CALIDAD} objeciones={c.objeciones.map(comoObjecion)} />;
  if (calidad.length === 0) return null;
  return (
    <p className="pt-aviso" role="note">
      <strong>{c.salida ? 'Salió con aviso de Calidad' : AVISO_CALIDAD}</strong>
      <span>{textoLotes(calidad)}.{c.salida ? '' : ' Llame a Calidad.'}</span>
    </p>
  );
}

/** Carga, puerta y viaje son tres registros distintos: ninguno reemplaza a otro. */
function Registros({ c }: { c: CamionPorteria }) {
  if (!c.avisos || (!c.avisos.carga && !c.avisos.viaje)) return null;
  return (
    <span className="pt-registros">
      Carga cerrada: {c.avisos.carga ? cuando(c.avisos.carga) : 'sin registro'} · Puerta: {c.salida ? cuando(c.salida) : 'sin marcar'} · Viaje: {c.avisos.viaje ? cuando(c.avisos.viaje) : 'sin señal'}
    </span>
  );
}

/** Resultado de la búsqueda: semáforo grande. */
function Tarjeta({ c }: { c: CamionPorteria }) {
  const luz = luzPorteria(c, c.avisos);
  const estado = luz === 'gris' ? (c.puede_salir ? 'verde' : 'rojo') : luz;
  return (
    <article className={`pt-tarjeta ${estado}`}>
      <p className="pt-placa"><small>BOLIVIA</small>{c.placa}</p>
      <p className="pt-datos">{c.chofer ?? 'Sin chofer'} · {c.transportista ?? 'Sin transportista'}<br />→ {c.destino ?? '—'} · {c.mision}</p>
      <div className="pt-semaforo" role="status">
        {c.salida
          ? <strong>{c.salida_autorizada ? 'YA SALIÓ' : 'SALIÓ SIN AUTORIZACIÓN'} · {cuando(c.salida)}</strong>
          : c.puede_salir
            ? <><strong>{estado === 'ambar' ? 'CONSULTE ANTES DE DAR SALIDA' : 'PUEDE SALIR'}</strong>
              {estado === 'ambar' && !c.avisos && <span>No se pudo comprobar si Calidad liberó los lotes. Llame a Calidad.</span>}
              {situacionSalida(c, c.excepciones ?? []) === 'con_excepcion' && <span>{textoExcepcion(c.excepciones ?? [])}</span>}</>
            : <><strong>NO PUEDE SALIR</strong><span>Falta: {c.faltantes.join(', ')}. Llame a {aQuienLlamar(c.faltantes)}.</span></>}
      </div>
      <AvisoCalidad c={c} />
      <p className="pt-horas">Presentación {cuando(c.presentacion)} · Entrada {cuando(c.llegada)}<br /><Registros c={c} /></p>
      <Acciones c={c} />
    </article>
  );
}

/** Fila de «Camiones de hoy». */
function Fila({ c }: { c: CamionPorteria }) {
  const estado = luzPorteria(c, c.avisos);
  const texto = c.salida
    ? `${c.salida_autorizada ? 'Salió' : 'Salió sin autorización'} ${cuando(c.salida)}`
    : estado === 'gris' ? `Presentación ${cuando(c.presentacion)}`
    : estado === 'ambar' ? (c.avisos ? 'Consulte antes de dar salida' : 'Calidad sin comprobar: consulte antes de dar salida')
    : c.puede_salir ? 'Puede salir' : `No puede salir: falta ${c.faltantes.join(', ').toLowerCase()}`;
  return (
    <div className={`pt-fila ${estado}`}>
      <span className="pt-luz" aria-hidden="true" />
      <div className="pt-fila-datos">
        <strong className="pt-fila-placa">{c.placa}</strong>
        <span>{c.chofer ?? 'Sin chofer'} · {c.transportista ?? '—'}</span>
        <span className="pt-fila-estado">{texto}</span>
        {situacionSalida(c, c.excepciones ?? []) === 'con_excepcion' && <span>{textoExcepcion(c.excepciones ?? [])}</span>}
        <Registros c={c} />
        <AvisoContado venta={c.contado} />
        <AvisoCalidad c={c} />
      </div>
      <Acciones c={c} />
    </div>
  );
}

/** Una nota de venta local: verde si está cargada (puede salir), rojo si falta el cobro o la carga. */
function FilaVentaLocal({ n, objeciones, contado, registra }: { n: NotaVl; objeciones: LoteAntesDeSalir[]; contado?: ContadoRechazado; registra: boolean }) {
  const impide = objeciones.some((o) => o.impide);
  const impaga = n.estado !== 'salio' && !!contado?.bloqueada;
  const estado = n.estado === 'salio' ? 'salio' : n.estado === 'cargada' ? (impide || impaga ? 'rojo' : objeciones.length ? 'ambar' : 'verde') : 'rojo';
  const texto = n.estado === 'salio' ? `Salió ${cuando(n.salida_en)}`
    : impaga ? 'No puede salir: cobro rechazado e impago'
    : n.estado === 'cargada' ? (impide ? 'No puede salir: falta Calidad' : objeciones.length ? 'Puede salir con la excepción de Gerencia' : 'Puede salir')
    : n.estado === 'lista' ? 'No puede salir: falta cargar en almacén' : 'No puede salir: falta el cobro';
  const productos = (n.lineas ?? []).map((l) => `${l.sacos} ${l.producto}`).join(' · ');
  return (
    <div className={`pt-fila ${estado}`}>
      <span className="pt-luz" aria-hidden="true" />
      <div className="pt-fila-datos">
        <strong className="pt-fila-placa">{n.placa ?? n.cliente}</strong>
        <span>{n.codigo}{n.placa ? ` · ${n.cliente}` : ''}{n.conductor ? ` · ${n.conductor}` : ''}</span>
        <span>{productos}</span>
        <span className="pt-fila-estado">{texto}</span>
        {n.estado !== 'salio' && <AvisoContado venta={contado} />}
        <AvisoLotes titulo="Calidad" objeciones={objeciones.map(comoObjecion)} />
      </div>
      {n.estado === 'cargada' && (
        <div className="pt-acciones">
          <FormularioAccion accion={salidaVentaLocal.bind(null, n.id)} boton="Marcar salida">
            <label>Placa<input name="placa" defaultValue={n.placa ?? ''} required maxLength={12} autoCapitalize="characters" /></label>
            <label>Conductor o quien retira<input name="conductor" defaultValue={n.conductor ?? ''} required maxLength={80} /></label>
          </FormularioAccion>
          {registra && <details className="pt-ya-salio"><summary>Ya salió sin marcar: registrar con su hora</summary><FormularioSalida nota={n.id} placa={n.placa} conductor={n.conductor} /></details>}
        </div>
      )}
    </div>
  );
}
