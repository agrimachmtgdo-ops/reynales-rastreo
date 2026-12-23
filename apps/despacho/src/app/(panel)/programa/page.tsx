import AvisoLectura from '@/componentes/AvisoLectura';
import { diaCortoBo, fechaBo } from '@/lib/fechas';
import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FormularioAccion from '@/componentes/FormularioAccion';
import ChipPrioridad from '@/componentes/ChipPrioridad';
import { COLUMNAS_DESPACHO, ESTADO_ENVIO, TONELADAS_POR_CAMION, formatoFecha, formatoToneladas, plural, porPrioridad, resumenDespacho, sumarDias, type CamionDespacho } from '@/lib/pedidos';
import { tramosPlaneados } from '@/lib/tramosPlaneados';
import { camionesCubiertos, etapaEnvio, fechaCarga, formatoCosto, horaBolivia, nombreEtapa, nombreSemaforoTramo2, NOMBRE_RIESGO, RANGO_MAXIMO_DIAS, riesgoDe, semaforo, semaforoTramo2, type FilaPrograma, type Semaforo } from '@/lib/programa';
import { cobertura, envioTransporte, necesidadTransporte, resumenTransporte, textoReferencia, type CamionTransporte, type EnvioTransporte } from '@/lib/necesidadTransporte';
import { fijarDiasAnticipacion } from './acciones';
import { consultarPermisos } from '@/lib/permisosServidor';
import { mensajeLectura } from '@/lib/errores';
import { todasLasFilas } from '@/lib/paginar';

export const dynamic = 'force-dynamic';

const esFecha = (v: string | undefined): v is string => !!v && /^\d{4}-\d{2}-\d{2}$/.test(v);
const DIAS = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'];
const diaSemana = (f: string) => DIAS[new Date(`${f}T12:00:00Z`).getUTCDay()];
const diasEntre = (a: string, b: string) => Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86400000);
const textoDias = (d: number) => d === 0 ? 'hoy' : d === 1 ? 'mañana' : d === -1 ? 'ayer' : d > 0 ? `en ${d} días` : `hace ${-d} días`;
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
const DIAS_CORTOS = ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb'];
const mayuscula = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);
/** «Vie 04/12/2026» */
const fechaCorta = (f: string) => diaCortoBo(f.slice(0, 10));

/** Programa de envíos: envíos confirmados por fecha de carga, con su etapa y su riesgo. */
export default async function PaginaPrograma({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string; cliente?: string; plan?: string }> }) {
  const sp = await searchParams;
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const desde = esFecha(sp.desde) ? sp.desde : sumarDias(hoy, -2);
  let hasta = esFecha(sp.hasta) ? sp.hasta : sumarDias(hoy, 21);
  // Rango máximo de 90 días; fechas al revés se acomodan.
  const rangoInvertido = hasta < desde;
  if (rangoInvertido) hasta = desde;
  const rangoRecortado = diasEntre(desde, hasta) > RANGO_MAXIMO_DIAS;
  if (rangoRecortado) hasta = sumarDias(desde, RANGO_MAXIMO_DIAS);
  const conPlanificados = sp.plan === '1';
  const fin14 = sumarDias(hoy, 13);
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: dias }, { data: permisos }, { filas: pasados, error: errPasados }, { data: catorce, error: err14 }, { data: planData, error: errPlan }] = await Promise.all([
    supabase.rpc('resumen_programa', { p_desde: desde, p_hasta: hasta }),
    supabase.rpc('dias_anticipacion_camiones'),
    consultarPermisos(supabase),
    // Atrasados: confirmados cuya carga ya pasó y que no salieron, sin importar el período elegido.
    todasLasFilas<FilaPrograma>((d, h) => supabase.rpc('resumen_programa', { p_desde: '2020-01-01', p_hasta: sumarDias(hoy, -1) }).order('envio_id').range(d, h)),
    // Vista de 14 días (M8): confirmados de hoy a 13 días y, si se pide, los planificados.
    supabase.rpc('resumen_programa', { p_desde: hoy, p_hasta: fin14 }),
    conPlanificados
      ? supabase.from('programa_envios').select('id, toneladas, fecha_carga_planificada, entrega_vigente, pedido:pedidos(producto, cliente:clientes(razon_social), destino:ubicaciones!pedidos_destino_id_fkey(nombre))')
        .eq('estado', 'planificado').or(`and(fecha_carga_planificada.gte.${hoy},fecha_carga_planificada.lte.${fin14}),and(fecha_carga_planificada.is.null,entrega_vigente.gte.${hoy},entrega_vigente.lte.${fin14})`)
      : Promise.resolve({ data: [], error: null }),
  ]);
  if (error) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta"><h1>Programa de despachos</h1>
        <div className="mensaje-error">
          {mensajeLectura('el programa de envíos', error)}
        </div>
      </section>
      </>
    );
  }
  const diasAnticipacion = Number(dias ?? 4);
  const todas = ((data ?? []) as FilaPrograma[]).map((f) => ({ ...f, luz: semaforo(f, hoy, diasAnticipacion) }));
  // Filtro por empresa (cliente): las opciones salen de los envíos del período, sin filtrar.
  const empresas = [...new Set(todas.map((f) => f.cliente).filter(Boolean))].sort((a, b) => a.localeCompare(b, 'es'));
  const cliente = sp.cliente?.trim() || '';
  const filas = cliente ? todas.filter((f) => f.cliente === cliente) : todas;
  const atrasados = pasados
    .filter((f) => f.estado === 'pendiente' && (!cliente || f.cliente === cliente))
    .sort((a, b) => fechaCarga(a).localeCompare(fechaCarga(b)));
  // Toneladas que ya salieron de fábrica y entregadas por envío (camiones de todos los tramos de cada misión).
  const misiones = filas.map((f) => f.mision_id).filter((m): m is string => !!m);
  const { filas: camData, error: errCam } = misiones.length
    ? await todasLasFilas((d, h) => supabase.from('asignaciones').select(`mision_id, ${COLUMNAS_DESPACHO}`).in('mision_id', misiones).order('id').range(d, h))
    : { filas: [], error: undefined };
  const camionesPorMision = new Map<string, CamionDespacho[]>();
  for (const c of camData as unknown as (CamionDespacho & { mision_id: string })[]) {
    camionesPorMision.set(c.mision_id, [...(camionesPorMision.get(c.mision_id) ?? []), c]);
  }
  const tramos = await tramosPlaneados(supabase, filas.map((f) => f.envio_id));
  const despachoDe = (f: FilaPrograma) =>
    resumenDespacho(Number(f.toneladas), f.camiones_necesarios, f.mision_id ? camionesPorMision.get(f.mision_id) ?? [] : [], tramos.get(f.envio_id) ?? (f.transbordo ? 2 : 1));
  // Prioridad de despacho de cada pedido (urgente y alta van primero dentro de cada día de carga).
  const idsPedido = [...new Set(filas.map((f) => f.pedido_id))];
  const { data: prioData, error: errPrio } = idsPedido.length
    ? await supabase.from('pedidos').select('id, prioridad, prioridad_motivo').in('id', idsPedido)
    : { data: [] };
  const prioridadDe = new Map(((prioData ?? []) as { id: string; prioridad: string | null; prioridad_motivo: string | null }[]).map((x) => [x.id, x]));
  // Vista de 14 días: toneladas por día de carga, confirmadas y planificadas aparte.
  type EnvioPlanificado = {
    id: string; toneladas: number; fecha_carga_planificada: string | null; entrega_vigente: string;
    pedido: { producto: string; cliente: { razon_social: string } | null; destino: { nombre: string } | null } | null;
  };
  type DiaBarra = { fecha: string; confirmadas: number; planificadas: number; envios: number };
  let camionesPedidos14 = 0;
  const barras: DiaBarra[] = Array.from({ length: 14 }, (_, i) => ({ fecha: sumarDias(hoy, i), confirmadas: 0, planificadas: 0, envios: 0 }));
  const barraDe = new Map(barras.map((b) => [b.fecha, b]));
  for (const f of (catorce ?? []) as FilaPrograma[]) {
    if (f.estado === 'cancelado' || (cliente && f.cliente !== cliente)) continue;
    const b = barraDe.get(fechaCarga(f));
    if (b) { b.confirmadas += Number(f.toneladas); b.envios += 1; camionesPedidos14 += f.camiones_necesarios; }
  }
  for (const e of (planData ?? []) as unknown as EnvioPlanificado[]) {
    if (cliente && e.pedido?.cliente?.razon_social !== cliente) continue;
    const b = barraDe.get(e.fecha_carga_planificada ?? e.entrega_vigente);
    if (b) { b.planificadas += Number(e.toneladas); b.envios += 1; }
  }
  // F6: viajes que hacen falta por fecha y por grupo que puede compartir camión, descontando la capacidad confirmada.
  const vivos14 = ((catorce ?? []) as FilaPrograma[]).filter((f) => ['pendiente', 'en_curso'].includes(f.estado) && (!cliente || f.cliente === cliente));
  const misiones14 = vivos14.map((f) => f.mision_id).filter((m): m is string => !!m);
  const { filas: cam14, error: errCam14 } = misiones14.length
    ? await todasLasFilas((d, h) => supabase.from('asignaciones').select('mision_id, etapa, tramo, ausencia_causa, toneladas_cargadas, toneladas_declaradas, vehiculo:vehiculos(capacidad_tn)').in('mision_id', misiones14).order('id').range(d, h))
    : { filas: [], error: undefined };
  const camionesDe14 = cam14 as unknown as (CamionTransporte & { mision_id: string })[];
  const planificados14: EnvioTransporte[] = ((planData ?? []) as unknown as EnvioPlanificado[])
    .filter((e) => !cliente || e.pedido?.cliente?.razon_social === cliente)
    .map((e) => ({
      id: e.id, fecha: e.fecha_carga_planificada ?? e.entrega_vigente, destino: e.pedido?.destino?.nombre ?? '—', cliente: e.pedido?.cliente?.razon_social ?? '—',
      producto: e.pedido?.producto ?? '—', transbordo: false, pendiente: Number(e.toneladas), pendienteTramo2: 0, capacidad: 0, capacidadTramo2: 0,
    }));
  const grupos14 = necesidadTransporte([...vivos14.map((f) => envioTransporte(f, camionesDe14.filter((c) => c.mision_id === f.mision_id))), ...planificados14]);
  const transporte14 = resumenTransporte(grupos14);
  // Lo comprometido es del pedido completo, aunque parte de él todavía no esté en el programa.
  const pedidos14 = [...new Set(vivos14.map((f) => f.pedido_id))];
  const { data: comprometidos, error: errComp } = pedidos14.length ? await supabase.from('pedidos').select('toneladas').in('id', pedidos14) : { data: [], error: null };
  const comprometidas14 = (comprometidos ?? []).reduce((t, p) => t + Number(p.toneladas), 0);
  const cobertura48 = cobertura(grupos14, sumarDias(hoy, 2));
  const maxBarra = Math.max(1, ...barras.map((b) => b.confirmadas + b.planificadas));
  const tn14 = barras.reduce((t, b) => t + b.confirmadas + b.planificadas, 0);
  // Avisos cuando falla una consulta secundaria (M11): las cifras de esa parte pueden estar incompletas.
  const fallas = [
    errCam && 'los camiones de los envíos (saldo y avance)',
    errPrio && 'la prioridad de los pedidos',
    errPasados && 'los envíos atrasados',
    (err14 || errPlan) && 'la vista de 14 días',
    errCam14 && 'los camiones de los próximos 14 días (viajes por contratar)',
  ].filter(Boolean) as string[];
  const cuenta = (s: Semaforo) => filas.filter((f) => f.luz === s).length;
  const porFecha = new Map<string, typeof filas>();
  for (const f of filas) {
    const k = fechaCarga(f);
    porFecha.set(k, [...(porFecha.get(k) ?? []), f]);
  }
  // Orden estable: dentro de cada día, primero por prioridad; si empatan, como venían.
  for (const [k, lista] of porFecha) {
    porFecha.set(k, lista.map((f, i) => ({ f, i }))
      .sort(porPrioridad((x) => prioridadDe.get(x.f.pedido_id)?.prioridad, (a, b) => a.i - b.i)).map((x) => x.f));
  }
  const esLogistica = permisos.editaOperacion;
  const activos = filas.filter((f) => f.estado !== 'cancelado');
  // Programado = toneladas originales del envío; por cargar = lo que todavía no salió de fábrica (mismo cálculo que el saldo de cada fila).
  const tnTotal = activos.reduce((t, f) => t + Number(f.toneladas), 0);
  const tnPorCargar = activos.reduce((t, f) => t + despachoDe(f).saldo, 0);
  const faltanCamiones = activos.reduce((t, f) => t + Math.max(0, f.camiones_necesarios - camionesCubiertos(f)), 0);

  // Los atajos de período conservan la empresa elegida.
  const conCliente = (q: string) => {
    const extra = cliente ? `cliente=${encodeURIComponent(cliente)}` : '';
    return q && extra ? `/programa?${q}&${extra}` : q || extra ? `/programa?${q || extra}` : '/programa';
  };
  const atajos = [
    { texto: 'Próximas 3 semanas', href: conCliente(''), activo: !sp.desde && !sp.hasta },
    { texto: 'Esta semana', href: conCliente(`desde=${hoy}&hasta=${sumarDias(hoy, 6)}`), activo: desde === hoy && hasta === sumarDias(hoy, 6) },
    { texto: 'Últimas 2 semanas', href: conCliente(`desde=${sumarDias(hoy, -14)}&hasta=${hoy}`), activo: desde === sumarDias(hoy, -14) && hasta === hoy },
  ];
  const urgentes = cuenta('rojo') + cuenta('parcial');
  const enviosIncompletos = activos.filter((f) => camionesCubiertos(f) < f.camiones_necesarios).length;

  return (
    <>
    <AvisoLectura />
    <div className="pagina-programa">
      <div className="cabecera-pagina">
        <div>
          <h1>Programa de envíos</h1>
          <p className="ayuda">Envíos confirmados por fecha de carga en fábrica · {formatoFecha(desde)} – {formatoFecha(hasta)}. Las fechas se aplican con «Aplicar»; rango máximo {RANGO_MAXIMO_DIAS} días.</p>
        </div>
        <div className="controles-programa">
          <nav className="segmento-estado" aria-label="Período">
            {atajos.map((a) => (
              <Link key={a.texto} href={a.href} className={a.activo ? 'activo' : undefined} aria-current={a.activo ? 'page' : undefined}>{a.texto}</Link>
            ))}
          </nav>
          <form className="filtros-programa" method="get" action="/programa">
            <label className="rango-programa filtro-empresa">
              <Icono d="M3 21h18M5 21V7l7-4 7 4v14M9 21v-6h6v6M9 10h.01M15 10h.01" />
              <span className="solo-lector">Empresa</span>
              <select name="cliente" defaultValue={cliente}>
                <option value="">Todas las empresas</option>
                {cliente && !empresas.includes(cliente) && <option value={cliente}>{cliente}</option>}
                {empresas.map((e) => <option key={e} value={e}>{e}</option>)}
              </select>
            </label>
            <div className="rango-programa">
              <Icono d="M8 2v4M16 2v4M3 10h18M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z" />
              <label><span className="solo-lector">Carga desde</span><input type="date" name="desde" defaultValue={desde} /></label>
              <span aria-hidden="true">–</span>
              <label><span className="solo-lector">Hasta</span><input type="date" name="hasta" defaultValue={hasta} /></label>
            </div>
            <label className="interruptor-planificados">
              <input type="checkbox" name="plan" value="1" defaultChecked={conPlanificados} />
              <span>Incluir planificados</span>
            </label>
            <button className="boton boton-aplicar" type="submit">Aplicar</button>
          </form>
        </div>
      </div>

      {(rangoRecortado || rangoInvertido) && (
        <div className="mensaje-aviso" role="status">
          {rangoInvertido ? 'La fecha «hasta» era anterior a «desde»: se muestra un solo día.' : `El rango se limitó a ${RANGO_MAXIMO_DIAS} días (hasta el ${formatoFecha(hasta)}).`}
        </div>
      )}
      {fallas.length > 0 && (
        <div className="aviso-datos" role="alert">
          <strong>No se pudieron cargar {fallas.join(', ')}.</strong>
          <span> Las cifras de esa parte pueden estar incompletas. Recargue la página; si sigue, avise al administrador.</span>
          <Link className="boton secundario" href={conCliente(`desde=${desde}&hasta=${hasta}${conPlanificados ? '&plan=1' : ''}`)}>Recargar</Link>
        </div>
      )}

      <section className="tarjeta vista-14" aria-labelledby="titulo-14">
        <div className="cabeza-14">
          <h2 id="titulo-14">Próximos 14 días: toneladas por día de carga</h2>
          <ul className="leyenda-14">
            <li><span className="muestra-14 confirmada" aria-hidden="true" />Confirmado</li>
            {conPlanificados && <li><span className="muestra-14 planificada" aria-hidden="true" />Planificado</li>}
          </ul>
        </div>
        <ol className="barras-14">
          {barras.map((b) => {
            const total = b.confirmadas + b.planificadas;
            const d = Number(b.fecha.slice(8, 10));
            const etiqueta = `${DIAS_CORTOS[new Date(`${b.fecha}T12:00:00Z`).getUTCDay()]} ${d}`;
            return (
              <li key={b.fecha} aria-label={`${etiqueta}: ${total ? `${formatoToneladas(total)}, ${plural(b.envios, 'envío', 'envíos')}` : 'sin carga'}`}>
                <span className="valor-14">{total ? Math.round(total) : '—'}</span>
                <span className="columna-14" aria-hidden="true">
                  {b.planificadas > 0 && <span className="parte-14 planificada" style={{ height: `${(b.planificadas / maxBarra) * 100}%` }} />}
                  {b.confirmadas > 0 && <span className="parte-14 confirmada" style={{ height: `${(b.confirmadas / maxBarra) * 100}%` }} />}
                  {total === 0 && <span className="parte-14 vacia" />}
                </span>
                {total > 0
                  ? <Link className="dia-14" href={conCliente(`desde=${b.fecha}&hasta=${b.fecha}${conPlanificados ? '&plan=1' : ''}`)}>{etiqueta}</Link>
                  : <span className="dia-14">{etiqueta}</span>}
              </li>
            );
          })}
        </ol>
        <p className="ayuda">Toque un día para ver sus envíos. Total programado de los 14 días: <strong>{formatoToneladas(tn14)}</strong>.
          {' '}Los envíos confirmados piden {plural(camionesPedidos14, 'camión', 'camiones')}.{conPlanificados ? '' : ' Encienda «Incluir planificados» para ver también lo que aún no se confirmó.'}</p>
      </section>

      {grupos14.length > 0 && (
        <section className="tarjeta" aria-labelledby="titulo-viajes14">
          <h2 id="titulo-viajes14">Camiones por contratar en 14 días</h2>
          <p className="ayuda">
            Pendiente de cargar: <strong>{formatoToneladas(transporte14.pendiente)} · {plural(transporte14.viajes, 'viaje', 'viajes')}</strong>
            {transporte14.equivalentes < transporte14.viajes && ` (equivalen a ${plural(transporte14.equivalentes, 'camión lleno', 'camiones llenos')}, pero no todos comparten carga)`}.
            {' '}Programado: {formatoToneladas(tn14)}. {!errComp && comprometidas14 > 0 && `Comprometido en esos pedidos: ${formatoToneladas(comprometidas14)}.`}
            {errCam14 ? ' No se pudo leer qué camiones ya están confirmados.' : <> {plural(transporte14.confirmados, 'camión confirmado', 'camiones confirmados')}. Faltan contratar <strong>{transporte14.faltan}</strong>{transporte14.capacidadFaltante > 0 && ` para ${formatoToneladas(transporte14.capacidadFaltante)}`}{transporte14.faltanTramo2 > 0 && <> y <strong>{transporte14.faltanTramo2}</strong> del segundo tramo</>}.
              {cobertura48 && <> Cargas de hoy a 2 días con camión: <strong>{cobertura48.pct} %</strong> ({formatoToneladas(cobertura48.cubierto)} de {formatoToneladas(cobertura48.pendiente)}).</>}</>}
          </p>
          {!errCam14 && transporte14.referencia > 0 && (
            <p className="aviso-datos">{transporte14.referencia === 1 ? 'Un camión confirmado no tiene' : `${transporte14.referencia} camiones confirmados no tienen`} placa o capacidad registrada: se cuenta{transporte14.referencia === 1 ? '' : 'n'} con {TONELADAS_POR_CAMION} t de referencia, sin confirmar.</p>
          )}
          <div className="tabla-desplazable">
            <table className="tabla-tarjetas">
              <thead><tr><th>Carga</th><th>Destino y cliente</th><th>Producto</th><th className="cifra-tabla">Pendiente</th><th className="cifra-tabla">Viajes</th><th className="cifra-tabla">Confirmados</th><th className="cifra-tabla">Por contratar</th></tr></thead>
              <tbody>
                {grupos14.map((g) => (
                  <tr key={g.clave}>
                    <td data-etiqueta="Carga">{fechaCorta(g.fecha)}</td>
                    <td data-etiqueta="Destino"><div>{g.destino}<span className="sub-celda">{g.cliente}{g.envios > 1 ? ` · ${g.envios} envíos juntos` : ''}</span></div></td>
                    <td data-etiqueta="Producto">{g.producto}</td>
                    <td data-etiqueta="Pendiente" className="cifra-tabla">{formatoToneladas(g.pendiente)}</td>
                    <td data-etiqueta="Viajes" className="cifra-tabla"><div>{g.viajes}{g.transbordo && <span className="sub-celda">2.º tramo: {g.viajesTramo2}</span>}</div></td>
                    <td data-etiqueta="Confirmados" className="cifra-tabla"><div>{errCam14 ? '—' : g.confirmados}{!errCam14 && textoReferencia(g) && <span className="sub-celda plazo-cerca">{textoReferencia(g)}</span>}</div></td>
                    <td data-etiqueta="Por contratar" className="cifra-tabla"><div>{errCam14 ? '—' : <strong>{g.faltan}</strong>}{!errCam14 && g.capacidadFaltante > 0 && <span className="sub-celda">{formatoToneladas(g.capacidadFaltante)}</span>}{g.transbordo && !errCam14 && <span className="sub-celda">2.º tramo: {g.faltanTramo2}</span>}</div></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <p className="ayuda">Un viaje se calcula con {TONELADAS_POR_CAMION} t de referencia. Comparten camión los envíos de la misma fecha, cliente, destino y producto. Es una guía: la contratación la decide Logística.</p>
        </section>
      )}

      <div className="cifras-programa">
        <div className="cifra-pedido">
          <span className="cifra-titulo">Envíos en el período</span>
          <strong>{activos.length}</strong>
          <span className="cifra-detalle">{formatoToneladas(tnTotal)} programadas · {errCam ? 'saldo sin leer' : `${formatoToneladas(tnPorCargar)} por cargar`}</span>
        </div>
        <div className={`cifra-pedido ${faltanCamiones > 0 ? 'cifra-dorada' : 'cifra-bien'}`}>
          <span className="cifra-titulo">Camiones por confirmar</span>
          <strong>{faltanCamiones}</strong>
          <span className="cifra-detalle">
            {faltanCamiones > 0 ? `${plural(enviosIncompletos, 'envío', 'envíos')} todavía sin todos sus camiones` : 'Todos los envíos tienen sus camiones'}
          </span>
        </div>
        <div className="cifra-pedido semaforo-programa">
          <span className="cifra-titulo">Riesgo de camiones</span>
          <ul>
            <li className="luz-chip chip-rojo"><strong>{urgentes}</strong> Riesgo alto</li>
            <li className="luz-chip chip-amarillo"><strong>{cuenta('amarillo')}</strong> Atención</li>
            <li className="luz-chip chip-verde"><strong>{cuenta('a_tiempo') + cuenta('listo') + cuenta('en_curso')}</strong> Sin riesgo</li>
          </ul>
          <span className="cifra-detalle">Riesgo alto: carga en 2 días o menos y faltan camiones. Atención: en {diasAnticipacion} días o menos.</span>
        </div>
      </div>

      {atrasados.length > 0 && (
        <section className="tarjeta bloque-atrasados" aria-labelledby="titulo-atrasados">
          <h2 id="titulo-atrasados">Atrasados <span className="chip-semaforo luz-rojo">{atrasados.length}</span></h2>
          <p className="ayuda">Envíos confirmados cuya fecha de carga ya pasó y que todavía no salieron de fábrica. Reprograme la fecha o cargue los camiones.</p>
          <ul className="lista-atrasados">
            {atrasados.map((f) => {
              const d = -diasEntre(hoy, fechaCarga(f));
              return (
                <li key={f.envio_id}>
                  <Link href={`/programa/${f.envio_id}`}>
                    <strong>{f.cliente}</strong>
                    <span className="sub-dato">{f.pedido_codigo} · envío {f.numero} · {formatoToneladas(Number(f.toneladas))} · {camionesCubiertos(f)} de {f.camiones_necesarios} camiones</span>
                    <span className="chip-semaforo luz-rojo">Carga {fechaCorta(fechaCarga(f))}: hace {plural(d, 'día', 'días')}</span>
                  </Link>
                </li>
              );
            })}
          </ul>
        </section>
      )}

      {filas.length === 0 && (
        <section className="tarjeta vacio-pedidos">
          No hay envíos confirmados{cliente ? <> de <strong>{cliente}</strong></> : null} con carga entre el {formatoFecha(desde)} y el {formatoFecha(hasta)}.
          {cliente && <> <Link href={`/programa?desde=${desde}&hasta=${hasta}`}>Ver todas las empresas</Link></>}
        </section>
      )}

      {[...porFecha.entries()].map(([fecha, lista]) => {
        const d = diasEntre(hoy, fecha);
        const vivos = lista.filter((f) => f.estado !== 'cancelado');
        const tono = d < 0 ? 'pasada' : d <= 2 ? 'cerca' : 'lejos';
        return (
          <section className="tarjeta grupo-carga" key={fecha}>
            <header className="cabeza-grupo">
              <span className={`dia-carga dia-${tono}`} aria-hidden="true">
                <strong>{Number(fecha.slice(8, 10))}</strong>{MESES[Number(fecha.slice(5, 7)) - 1]}
              </span>
              <div>
                <h2>
                  Carga del {diaSemana(fecha)} {fechaBo(fecha)}
                  <span className={`chip-dia dia-${tono}`}>{mayuscula(textoDias(d))}</span>
                </h2>
                <span className="meta-fecha-carga">
                  {plural(lista.length, 'envío', 'envíos')} · {formatoToneladas(vivos.reduce((t, f) => t + Number(f.toneladas), 0))} · {plural(vivos.reduce((t, f) => t + f.camiones_necesarios, 0), 'camión', 'camiones')}
                </span>
              </div>
            </header>
            <ul className="envios-programa">
              {lista.map((f) => {
                const desp = despachoDe(f);
                const pct = (n: number) => `${Math.min(100, (n / Math.max(1, f.camiones_necesarios)) * 100)}%`;
                const cubiertos = camionesCubiertos(f);
                const etapa = etapaEnvio(f);
                const riesgo = riesgoDe(f.luz);
                const luz2 = semaforoTramo2(f, hoy);
                const detalle = [
                  f.camiones_pedidos > f.camiones_confirmados && `${f.camiones_pedidos - f.camiones_confirmados} sin respuesta`,
                  f.camiones_asignados > 0 && `${f.camiones_asignados} con placa`,
                  f.camiones_en_fabrica > 0 && `${f.camiones_en_fabrica} en fábrica`,
                  f.camiones_ausentes > 0 && (f.camiones_ausentes === 1 ? '1 no se presentó' : `${f.camiones_ausentes} no se presentaron`),
                ].filter(Boolean).join(' · ');
                return (
                  <li key={f.envio_id} className={`envio-prog luz-borde-${f.luz}`}>
                    <div className="envio-prog-camiones">
                      <span className="chips-etapa">
                        <span className={`chip-etapa etapa-${etapa}`}>{nombreEtapa(etapa)}</span>
                        {riesgo && <span className={`chip-semaforo ${riesgo === 'alto' ? 'luz-rojo' : 'luz-amarillo'}`}>{NOMBRE_RIESGO[riesgo]}</span>}
                      </span>
                      {luz2 && <span className={`chip-semaforo luz-${luz2}`}>{nombreSemaforoTramo2(luz2, f)}</span>}
                      {f.estado === 'pendiente' && !f.fecha_carga && <span className="chip-semaforo luz-amarillo">Sin fecha de carga</span>}
                      <div className="barra-camiones-prog">
                        <span className="pista" role="img" aria-label={`${cubiertos} de ${f.camiones_necesarios} camiones confirmados, ${f.camiones_asignados} con placa`}>
                          <span className="tramo-confirmados" style={{ width: pct(cubiertos) }} />
                          <span className="tramo-placa" style={{ width: pct(f.camiones_asignados) }} />
                        </span>
                        <strong>{cubiertos} de {f.camiones_necesarios}</strong>
                      </div>
                      <span className="leyenda-camiones" aria-hidden="true"><i className="con-placa" />con placa <i className="sin-placa" />confirmado sin placa</span>
                      {detalle && <span className="sub-dato">{detalle}</span>}
                    </div>
                    <div className="envio-prog-cliente">
                      <p><strong>{f.cliente}</strong> <ChipPrioridad prioridad={prioridadDe.get(f.pedido_id)?.prioridad} titulo={prioridadDe.get(f.pedido_id)?.prioridad_motivo} /> <Link href={`/pedidos/${f.pedido_id}`}>{f.pedido_codigo} · envío {f.numero}</Link></p>
                      <p className="sub-dato">{f.producto}{f.orden_compra ? ` · OC ${f.orden_compra}` : ' · sin orden de compra'}</p>
                      <p className="sub-dato destino-prog">
                        <span className="incoterm">{f.incoterm}</span>
                        {f.destino} · entrega {fechaCorta(f.entrega_vigente)}{f.embarque_fecha ? ` · embarque ${fechaCorta(f.embarque_fecha)}` : ''}
                      </p>
                    </div>
                    <div className="envio-prog-dato numero">
                      <strong>{formatoToneladas(Number(f.toneladas))}</strong>
                      <span className={`sub-dato ${f.estado === 'cancelado' ? '' : desp.saldo > 0 ? (desp.enviadas > 0 ? 'saldo-parcial' : '') : 'saldo-cero'}`}>
                        {f.estado === 'cancelado' ? 'Cancelado' : <>Saldo {formatoToneladas(desp.saldo)}{desp.enviadas > 0 && desp.estimados > 0 ? ' (estim.)' : ''}</>}
                      </span>
                    </div>
                    <div className="envio-prog-dato">
                      <strong>{f.presentacion ? horaBolivia(f.presentacion) : '—'}</strong>
                      <span className="sub-dato">Presentación</span>
                    </div>
                    <div className="envio-prog-dato">
                      {f.mision_id
                        ? <Link className="mision-prog" href={`/misiones/${f.mision_id}`}>{f.mision_codigo}</Link>
                        : <span className="sin-dato">Sin misión</span>}
                      <span className="sub-dato">{f.costo && Object.keys(f.costo).length ? `Flete ${formatoCosto(f.costo)}` : 'Flete sin tarifa'}</span>
                      {f.estado !== 'pendiente' && f.estado !== 'cancelado' && <span className={`etiqueta envio-${f.estado}`}>{ESTADO_ENVIO[f.estado] ?? f.estado}</span>}
                    </div>
                    <div className="envio-prog-accion">
                      {esLogistica && f.luz !== 'listo' && f.luz !== 'en_curso'
                        ? <Link className="boton" href={`/programa/${f.envio_id}`}><Icono d="M1 3h15v13H1zM16 8h4l3 3v5h-7zM5.5 21a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5zM18.5 21a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z" />Gestionar camiones</Link>
                        : <Link className="boton secundario" href={`/programa/${f.envio_id}`}>Ver detalle</Link>}
                    </div>
                  </li>
                );
              })}
            </ul>
          </section>
        );
      })}

      {permisos.esAdmin && (
        <section className="tarjeta">
          <details>
            <summary>Ajuste: días de anticipación para pedir camiones ({diasAnticipacion})</summary>
            <FormularioAccion accion={fijarDiasAnticipacion} boton="Guardar">
              <label>Avisar en amarillo cuando falten estos días para la carga
                <input name="dias" type="number" min={1} max={30} defaultValue={diasAnticipacion} required inputMode="numeric" style={{ maxWidth: 120 }} />
              </label>
            </FormularioAccion>
          </details>
        </section>
      )}
    </div>
    </>
  );
}

function Icono({ d }: { d: string }) {
  return (
    <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}
