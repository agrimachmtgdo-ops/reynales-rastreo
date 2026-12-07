import Link from 'next/link';
import { crearClienteServidor } from '@/lib/supabase/server';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import FormularioAccion from '@/componentes/FormularioAccion';
import ChipPrioridad from '@/componentes/ChipPrioridad';
import { COLUMNAS_DESPACHO, ESTADO_ENVIO, formatoFecha, formatoToneladas, plural, porPrioridad, resumenDespacho, sumarDias, type CamionDespacho } from '@/lib/pedidos';
import { camionesCubiertos, fechaCarga, formatoCosto, horaBolivia, nombreSemaforoTramo2, NOMBRE_SEMAFORO, semaforo, semaforoTramo2, type FilaPrograma, type Semaforo } from '@/lib/programa';
import { fijarDiasAnticipacion } from './acciones';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

const esFecha = (v: string | undefined): v is string => !!v && /^\d{4}-\d{2}-\d{2}$/.test(v);
const DIAS = ['domingo', 'lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado'];
const diaSemana = (f: string) => DIAS[new Date(`${f}T12:00:00Z`).getUTCDay()];
const diasEntre = (a: string, b: string) => Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86400000);
const textoDias = (d: number) => d === 0 ? 'hoy' : d === 1 ? 'mañana' : d === -1 ? 'ayer' : d > 0 ? `en ${d} días` : `hace ${-d} días`;
const MESES = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
const MESES_LARGOS = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const DIAS_CORTOS = ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb'];
const mayuscula = (t: string) => t.charAt(0).toUpperCase() + t.slice(1);
/** «vie 4 dic» */
const fechaCorta = (f: string) => `${DIAS_CORTOS[new Date(`${f.slice(0, 10)}T12:00:00Z`).getUTCDay()]} ${Number(f.slice(8, 10))} ${MESES[Number(f.slice(5, 7)) - 1]}`;

/** Programa de despachos: envíos confirmados por fecha de carga, con el semáforo de camiones. */
export default async function PaginaPrograma({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string; cliente?: string }> }) {
  const sp = await searchParams;
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/La_Paz' });
  const desde = esFecha(sp.desde) ? sp.desde : sumarDias(hoy, -2);
  const hasta = esFecha(sp.hasta) ? sp.hasta : sumarDias(hoy, 21);
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: dias }, { data: permisos }, { data: pasados }] = await Promise.all([
    supabase.rpc('resumen_programa', { p_desde: desde, p_hasta: hasta }),
    supabase.rpc('dias_anticipacion_camiones'),
    consultarPermisos(supabase),
    // Atrasados: confirmados cuya carga ya pasó y que no salieron, sin importar el período elegido.
    supabase.rpc('resumen_programa', { p_desde: '2020-01-01', p_hasta: sumarDias(hoy, -1) }),
  ]);
  if (error) {
    return (
      <section className="tarjeta"><h1>Programa de despachos</h1>
        <div className="mensaje-error">
          No se pudo cargar el programa: {error.message.includes('Could not find the function') ? 'falta aplicar la migración del requerimiento de camiones en Supabase.' : error.message}
        </div>
      </section>
    );
  }
  const diasAnticipacion = Number(dias ?? 4);
  const todas = ((data ?? []) as FilaPrograma[]).map((f) => ({ ...f, luz: semaforo(f, hoy, diasAnticipacion) }));
  // Filtro por empresa (cliente): las opciones salen de los envíos del período, sin filtrar.
  const empresas = [...new Set(todas.map((f) => f.cliente).filter(Boolean))].sort((a, b) => a.localeCompare(b, 'es'));
  const cliente = sp.cliente?.trim() || '';
  const filas = cliente ? todas.filter((f) => f.cliente === cliente) : todas;
  const atrasados = ((pasados ?? []) as FilaPrograma[])
    .filter((f) => f.estado === 'pendiente' && (!cliente || f.cliente === cliente))
    .sort((a, b) => fechaCarga(a).localeCompare(fechaCarga(b)));
  // Toneladas que ya salieron de fábrica y entregadas por envío (camiones de todos los tramos de cada misión).
  const misiones = filas.map((f) => f.mision_id).filter((m): m is string => !!m);
  const { data: camData } = misiones.length
    ? await supabase.from('asignaciones').select(`mision_id, ${COLUMNAS_DESPACHO}`).in('mision_id', misiones)
    : { data: [] };
  const camionesPorMision = new Map<string, CamionDespacho[]>();
  for (const c of (camData ?? []) as (CamionDespacho & { mision_id: string })[]) {
    camionesPorMision.set(c.mision_id, [...(camionesPorMision.get(c.mision_id) ?? []), c]);
  }
  const despachoDe = (f: FilaPrograma) =>
    resumenDespacho(Number(f.toneladas), f.camiones_necesarios, f.mision_id ? camionesPorMision.get(f.mision_id) ?? [] : [], f.transbordo ? 2 : 1);
  // Prioridad de despacho de cada pedido (urgente y alta van primero dentro de cada día de carga).
  const idsPedido = [...new Set(filas.map((f) => f.pedido_id))];
  const { data: prioData } = idsPedido.length
    ? await supabase.from('pedidos').select('id, prioridad, prioridad_motivo').in('id', idsPedido)
    : { data: [] };
  const prioridadDe = new Map(((prioData ?? []) as { id: string; prioridad: string | null; prioridad_motivo: string | null }[]).map((x) => [x.id, x]));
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
  const tnTotal = activos.reduce((t, f) => t + Number(f.toneladas), 0);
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
    <div className="pagina-programa">
      <div className="cabecera-pagina">
        <div>
          <h1>Programa de despachos</h1>
          <p className="ayuda">Envíos confirmados por fecha de carga en fábrica.</p>
        </div>
        <div className="controles-programa">
          <nav className="segmento-estado" aria-label="Período">
            {atajos.map((a) => (
              <Link key={a.texto} href={a.href} className={a.activo ? 'activo' : undefined} aria-current={a.activo ? 'page' : undefined}>{a.texto}</Link>
            ))}
          </nav>
          <FiltrosAutomaticos className="filtros-programa">
            <label className="rango-programa filtro-empresa">
              <Icono d="M3 21h18M5 21V7l7-4 7 4v14M9 21v-6h6v6M9 10h.01M15 10h.01" />
              <span className="solo-lector">Empresa</span>
              <select name="cliente" data-auto defaultValue={cliente}>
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
          </FiltrosAutomaticos>
        </div>
      </div>

      <div className="cifras-programa">
        <div className="cifra-pedido">
          <span className="cifra-titulo">Envíos en el período</span>
          <strong>{activos.length}</strong>
          <span className="cifra-detalle">{formatoToneladas(tnTotal)} por cargar</span>
        </div>
        <div className={`cifra-pedido ${faltanCamiones > 0 ? 'cifra-dorada' : 'cifra-bien'}`}>
          <span className="cifra-titulo">Camiones por confirmar</span>
          <strong>{faltanCamiones}</strong>
          <span className="cifra-detalle">
            {faltanCamiones > 0 ? `${plural(enviosIncompletos, 'envío', 'envíos')} todavía sin todos sus camiones` : 'Todos los envíos tienen sus camiones'}
          </span>
        </div>
        <div className="cifra-pedido semaforo-programa">
          <span className="cifra-titulo">Semáforo de camiones</span>
          <ul>
            <li className="luz-chip chip-rojo"><strong>{urgentes}</strong> Urgentes</li>
            <li className="luz-chip chip-amarillo"><strong>{cuenta('amarillo')}</strong> Pedir ya</li>
            <li className="luz-chip chip-verde"><strong>{cuenta('a_tiempo') + cuenta('listo')}</strong> A tiempo</li>
          </ul>
          <span className="cifra-detalle">Rojo: carga en 2 días o menos y faltan camiones. Dorado: en {diasAnticipacion} días o menos.</span>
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
                  Carga del {diaSemana(fecha)} {Number(fecha.slice(8, 10))} de {MESES_LARGOS[Number(fecha.slice(5, 7)) - 1]}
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
                      <span className={`chip-semaforo luz-${f.luz}`}>{NOMBRE_SEMAFORO[f.luz]}</span>
                      {luz2 && <span className={`chip-semaforo luz-${luz2}`}>{nombreSemaforoTramo2(luz2, f)}</span>}
                      {f.estado === 'pendiente' && !f.fecha_carga && <span className="chip-semaforo luz-amarillo">Sin fecha de carga</span>}
                      <div className="barra-camiones-prog">
                        <span className="pista" role="img" aria-label={`${cubiertos} de ${f.camiones_necesarios} camiones confirmados, ${f.camiones_asignados} con placa`}>
                          <span className="tramo-confirmados" style={{ width: pct(cubiertos) }} />
                          <span className="tramo-placa" style={{ width: pct(f.camiones_asignados) }} />
                        </span>
                        <strong>{cubiertos} de {f.camiones_necesarios}</strong>
                      </div>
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
  );
}

function Icono({ d }: { d: string }) {
  return (
    <svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      <path d={d} />
    </svg>
  );
}
