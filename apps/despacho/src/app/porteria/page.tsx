import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import { mensajeLectura } from '@/lib/errores';
import { horaLaPaz } from '@/lib/alarmas';
import { aQuienLlamar, estadoFuente, seLeyo, situacionSalida, textoExcepcion, textoFuente, type EstadoFuente, type FilaRecordada } from '@/lib/porteria';
import { marcarEntrada, marcarSalida, salidaVentaLocal } from './acciones';
import UltimaLista from './UltimaLista';

export const dynamic = 'force-dynamic';

type CamionPorteria = {
  asignacion_id: string; placa: string; chofer: string | null; transportista: string | null; destino: string | null; mision: string | null;
  presentacion: string | null; llegada: string | null; salida: string | null; salida_autorizada: boolean | null;
  puede_salir: boolean; faltantes: string[];
  /** Lo que Gerencia autorizó por excepción para este camión. */
  excepciones?: string[];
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
  const [exc, irr] = await Promise.all([
    ids.length ? supabase.rpc('porteria_excepciones', { p_ids: ids }) : Promise.resolve({ data: [], error: null }),
    supabase.rpc('porteria_irregulares', { p_dias: 30 }),
  ]);
  const excepcionesDe = new Map(((exc.data ?? []) as { asignacion_id: string; excepciones: string[] }[]).map((e) => [e.asignacion_id, e.excepciones]));
  for (const c of [...camiones, ...encontrados]) c.excepciones = excepcionesDe.get(c.asignacion_id) ?? [];
  const irregulares = (irr.data ?? []) as Irregular[];
  // Venta local: cada planta se lee aparte; si una falla, las demás se siguen viendo.
  const lecturaPlantas = await supabase.rpc('vl_plantas_lista');
  const plantas = ((lecturaPlantas.data ?? []) as { unidad_id: string; planta: string; activa: boolean }[]).filter((p) => p.activa);
  const coincide = (n: NotaVl) => !placa || (n.placa ?? '').toUpperCase().includes(placa.toUpperCase()) || n.codigo.toUpperCase().includes(placa.toUpperCase());
  const cargasPlanta = await Promise.all(plantas.map(async (p) => {
    const { data, error } = await supabase.rpc('vl_carga_dia', { p_unidad: p.unidad_id });
    const notas = (data ?? []) as NotaVl[];
    return { ...p, error, notas, estado: estadoFuente(error, notas.length) };
  }));
  const leida = new Date().toISOString();
  const hora = horaLaPaz(leida);
  const estadoCamiones = estadoFuente(hoy.error, (hoy.data ?? []).length);
  const reintentar = placa ? `/porteria?placa=${encodeURIComponent(placa)}` : '/porteria';
  const porEntrar = camiones.filter((c) => !c.llegada && !c.salida);
  const enPlanta = camiones.filter((c) => c.llegada && !c.salida);
  const salieron = camiones.filter((c) => c.salida);

  return (
    <section className="pt-porteria">
      <header className="pt-cabecera">
        <h1>Portería</h1>
        <p>Busque la placa. En verde el camión puede salir; en rojo falta algo: no lo deje salir y llame a quien se indica.</p>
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
            ? <p className="pt-vacio">No hay ningún camión con la placa «{placa}» en los últimos 3 días. Llame a logística antes de dejarlo entrar o salir.</p>
            : encontrados.map((c) => <Tarjeta key={c.asignacion_id} c={c} />)}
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
              {p.notas.filter(coincide).map((n) => <FilaVentaLocal key={n.id} n={n} />)}
            </div>
          ))}
        </section>
      )}

      <section aria-labelledby="pt-hoy" className="pt-hoy">
        <div className="pt-fuente"><h2 id="pt-hoy">Camiones de hoy</h2><Estado estado={estadoCamiones} hora={hora} /></div>
        {!seLeyo(estadoCamiones) && <Falla texto={mensajeLectura('los camiones de hoy', hoy.error)} reintentar={reintentar} />}
        <UltimaLista usuario={usuario} clave="camiones" leida={leida} filas={seLeyo(estadoCamiones) ? camiones.map(recordarCamion) : null} />
        {estadoCamiones === 'sin_cargas' && <p className="pt-vacio">No hay camiones programados para hoy.</p>}
        {enPlanta.length > 0 && <h3>En planta ({enPlanta.length})</h3>}
        {enPlanta.map((c) => <Fila key={c.asignacion_id} c={c} />)}
        {porEntrar.length > 0 && <h3>Por entrar ({porEntrar.length})</h3>}
        {porEntrar.map((c) => <Fila key={c.asignacion_id} c={c} />)}
        {salieron.length > 0 && <h3>Salieron hoy ({salieron.length})</h3>}
        {salieron.map((c) => <Fila key={c.asignacion_id} c={c} />)}
      </section>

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
  return (
    <div className="pt-acciones">
      {!c.llegada && (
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
    </div>
  );
}

/** Resultado de la búsqueda: semáforo grande. */
function Tarjeta({ c }: { c: CamionPorteria }) {
  const estado = c.salida ? (c.salida_autorizada ? 'salio' : 'salio-rojo') : c.puede_salir ? 'verde' : 'rojo';
  return (
    <article className={`pt-tarjeta ${estado}`}>
      <p className="pt-placa"><small>BOLIVIA</small>{c.placa}</p>
      <p className="pt-datos">{c.chofer ?? 'Sin chofer'} · {c.transportista ?? 'Sin transportista'}<br />→ {c.destino ?? '—'} · {c.mision}</p>
      <div className="pt-semaforo" role="status">
        {c.salida
          ? <strong>{c.salida_autorizada ? 'YA SALIÓ' : 'SALIÓ SIN AUTORIZACIÓN'} · {cuando(c.salida)}</strong>
          : c.puede_salir
            ? <><strong>PUEDE SALIR</strong>{situacionSalida(c, c.excepciones ?? []) === 'con_excepcion' && <span>{textoExcepcion(c.excepciones ?? [])}</span>}</>
            : <><strong>NO PUEDE SALIR</strong><span>Falta: {c.faltantes.join(', ')}. Llame a {aQuienLlamar(c.faltantes)}.</span></>}
      </div>
      <p className="pt-horas">Presentación {cuando(c.presentacion)} · Entrada {cuando(c.llegada)}</p>
      <Acciones c={c} />
    </article>
  );
}

/** Fila de «Camiones de hoy». */
function Fila({ c }: { c: CamionPorteria }) {
  const estado = c.salida ? (c.salida_autorizada ? 'salio' : 'salio-rojo') : !c.llegada ? 'gris' : c.puede_salir ? 'verde' : 'rojo';
  const texto = c.salida
    ? `${c.salida_autorizada ? 'Salió' : 'Salió sin autorización'} ${cuando(c.salida)}`
    : !c.llegada ? `Presentación ${cuando(c.presentacion)}` : c.puede_salir ? 'Puede salir' : `No puede salir: falta ${c.faltantes.join(', ').toLowerCase()}`;
  return (
    <div className={`pt-fila ${estado}`}>
      <span className="pt-luz" aria-hidden="true" />
      <div className="pt-fila-datos">
        <strong className="pt-fila-placa">{c.placa}</strong>
        <span>{c.chofer ?? 'Sin chofer'} · {c.transportista ?? '—'}</span>
        <span className="pt-fila-estado">{texto}</span>
        {situacionSalida(c, c.excepciones ?? []) === 'con_excepcion' && <span>{textoExcepcion(c.excepciones ?? [])}</span>}
      </div>
      <Acciones c={c} />
    </div>
  );
}

/** Una nota de venta local: verde si está cargada (puede salir), rojo si falta el cobro o la carga. */
function FilaVentaLocal({ n }: { n: NotaVl }) {
  const estado = n.estado === 'salio' ? 'salio' : n.estado === 'cargada' ? 'verde' : 'rojo';
  const texto = n.estado === 'salio' ? `Salió ${cuando(n.salida_en)}`
    : n.estado === 'cargada' ? 'Puede salir'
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
      </div>
      {n.estado === 'cargada' && (
        <div className="pt-acciones">
          <FormularioAccion accion={salidaVentaLocal.bind(null, n.id)} boton="Marcar salida">
            <label>Placa<input name="placa" defaultValue={n.placa ?? ''} required maxLength={12} autoCapitalize="characters" /></label>
            <label>Conductor o quien retira<input name="conductor" defaultValue={n.conductor ?? ''} required maxLength={80} /></label>
          </FormularioAccion>
        </div>
      )}
    </div>
  );
}
