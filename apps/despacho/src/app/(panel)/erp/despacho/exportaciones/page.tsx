import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaHoraBo } from '@/lib/fechas';
import { fechaCorta } from '@/lib/tesoreria';
import { ACCIONES_PESO, hoyLaPaz, leerYoVentas } from '@/lib/erp';
import { consultarPermisos } from '@/lib/permisosServidor';
import { ALCANCE, advertencias, ANTICIPO, CONTRATO, filtrarExportaciones, FILTROS_EXPORTACION, sinVinculo, TIPO_EXCEPCION, type CamionExportacion, type Excepcion } from '@/lib/exportaciones';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import { ComoFunciona, Encabezado, FaltaMigracion, SinAcceso } from '../../Pestanas';
import { Chip } from '../../Controles';
import CampoFecha from '../../CampoFecha';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/despacho/exportaciones';
const TITULO = 'Control de exportaciones';
const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const etapa = (e: string) => ETIQUETA_ETAPA[e as Etapa] ?? e;

/** Logística › Control de exportaciones: pedido, proforma, contrato, anticipo y autorización de cada camión, y el historial de excepciones. */
export default async function PaginaExportaciones({ searchParams }: { searchParams: Promise<{ q?: string; estado?: string; dias?: string; ver?: string; desde?: string; hasta?: string }> }) {
  const q = await searchParams;
  const supabase = await crearClienteServidor();
  const [{ data: yoCrudo }, { data: permisos }] = await Promise.all([supabase.rpc('erp_yo_ventas'), consultarPermisos(supabase)]);
  const yo = leerYoVentas(yoCrudo);
  if (!yo.ve && !yo.autoriza_peso && !permisos.perfiles.some((x) => ['logistica', 'almacen', 'comercial'].includes(x))) return <><AvisoLectura /><SinAcceso titulo={TITULO} /></>;
  const historial = q.ver === 'excepciones';
  const hoy = hoyLaPaz();
  const desde = FECHA.test(q.desde ?? '') ? q.desde! : `${hoy.slice(0, 7)}-01`;
  const hasta = FECHA.test(q.hasta ?? '') ? q.hasta! : hoy;
  const dias = [7, 30, 90, 366].includes(Number(q.dias)) ? Number(q.dias) : 30;
  const { data, error } = historial
    ? await supabase.rpc('erp_excepciones_historial', { p_desde: desde, p_hasta: hasta })
    : await supabase.rpc('erp_exportaciones_control', { p_dias: dias });
  if (error) return error.code === 'PGRST202' ? <><AvisoLectura /><FaltaMigracion error={error} titulo={TITULO} /></>
    : <><AvisoLectura /><Encabezado titulo={TITULO} /><p className="erp-aviso error" role="alert">{mensajeError(error)}</p></>;
  const veMision = permisos.esAdmin || permisos.perfiles.some((x) => ['gerencia', 'logistica', 'comercial', 'almacen'].includes(x));
  const mision = (id: string, texto: string | null) => (veMision && texto ? <Link href={`/misiones/${id}`}>{texto}</Link> : texto ?? '—');
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={TITULO} ayuda="Pedido, proforma, contrato, anticipo y autorización de cada camión de exportación.">
        <Link className="boton secundario erp-boton-link" href="/erp/despacho">Autorización de salida</Link>
      </Encabezado>
      <ComoFunciona>
        <p>Un camión sin pedido no pasa por el control de contrato y anticipo. Vincúlelo creando la misión desde el Programa de envíos.</p>
        <p>«Comprobante presentado» lo subió Comercial. «Confirmado por Tesorería» es el cobro registrado y confirmado para la venta de ese pedido.</p>
        <p>Esta pantalla advierte; no cambia lo que hoy se exige antes de cargar.</p>
      </ComoFunciona>
      <nav className="segmento-estado" aria-label="Vista">
        <Link href={RUTA} aria-current={historial ? undefined : 'page'}>Camiones</Link>
        <Link href={`${RUTA}?ver=excepciones`} aria-current={historial ? 'page' : undefined}>Historial de excepciones</Link>
      </nav>
      {historial ? <Historial filas={(data ?? []) as Excepcion[]} desde={desde} hasta={hasta} hoy={hoy} mision={mision} />
        : <Camiones todos={(data ?? []) as CamionExportacion[]} q={q} dias={dias} mision={mision} />}
    </>
  );
}

type VerMision = (id: string, texto: string | null) => React.ReactNode;

function Camiones({ todos, q, dias, mision }: { todos: CamionExportacion[]; q: { q?: string; estado?: string }; dias: number; mision: VerMision }) {
  const filas = filtrarExportaciones(todos, q);
  const n = (f: (c: CamionExportacion) => boolean) => todos.filter(f).length;
  return (
    <>
      <section className="erp-cifras" aria-label="Resumen de los camiones de exportación">
        <div className="erp-cifra"><span>Por cargar</span><strong>{n((c) => c.etapa === 'programado')}</strong></div>
        <div className="erp-cifra"><span>Sin pedido</span><strong>{n((c) => sinVinculo(c.alcance))}</strong></div>
        <div className="erp-cifra"><span>Sin contrato</span><strong>{n((c) => c.contrato === 'falta')}</strong></div>
        <div className="erp-cifra"><span>Anticipo por confirmar</span><strong>{filtrarExportaciones(todos, { estado: 'anticipo' }).length}</strong></div>
        <div className="erp-cifra"><span>Con autorización</span><strong>{n((c) => !!c.autorizado_en)}</strong></div>
      </section>
      <form action={RUTA} className="erp-filtros-cartera" role="search" key={JSON.stringify([q, dias])}>
        <input type="search" name="q" defaultValue={q.q ?? ''} placeholder="Placa, misión, cliente, pedido o proforma" aria-label="Buscar" />
        <label>Situación<select name="estado" defaultValue={q.estado ?? ''}>{FILTROS_EXPORTACION.map(([v, t]) => <option key={v} value={v}>{t}</option>)}</select></label>
        <label>Período<select name="dias" defaultValue={dias}><option value="7">7 días</option><option value="30">30 días</option><option value="90">90 días</option><option value="366">Un año</option></select></label>
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">No hay camiones de exportación con ese filtro.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
            <thead><tr><th>Camión</th><th>Pedido y proforma</th><th>Contrato</th><th>Anticipo</th><th>Por resolver</th><th>Autorización</th></tr></thead>
            <tbody>{filas.map((c) => {
              const av = advertencias(c);
              return (
                <tr key={c.asignacion_id}>
                  <td><strong>{c.placa ?? '—'}</strong><span className="erp-secundario">{mision(c.mision_id, c.mision)}</span><span className="erp-secundario">{c.cliente ?? '—'}</span>
                    <span className="erp-secundario">{etapa(c.etapa)} · {fechaCorta(c.fecha.slice(0, 10))}</span></td>
                  <td>{c.pedido_id ? <><Link href={`/pedidos/${c.pedido_id}`}>{c.pedido}</Link>{c.envio ? ` · envío ${c.envio}` : ''}
                    <span className="erp-secundario">{c.proforma ? `Proforma ${c.proforma}` : 'Sin proforma'}</span></>
                    : <><span className="erp-falta">Sin pedido</span>{c.fuera_programa && <span className="erp-secundario">Motivo: {c.fuera_programa}</span>}</>}</td>
                  <td>{CONTRATO[c.contrato].texto === '—' ? '—' : <Chip tono={CONTRATO[c.contrato].tono}>{CONTRATO[c.contrato].texto}</Chip>}</td>
                  <td>{c.anticipo === 'sin_dato' ? '—' : <Chip tono={ANTICIPO[c.anticipo].tono}>{ANTICIPO[c.anticipo].texto}</Chip>}</td>
                  <td>{av.length === 0 ? '—' : <Chip tono={av[0]!.tono}>{av[0]!.texto}</Chip>}{av.slice(1).map((x) => <span key={x.texto} className="erp-secundario">{x.texto}</span>)}
                    <span className="erp-secundario">{ALCANCE[c.alcance]}</span></td>
                  <td>{c.autorizado_en ? <>{c.autorizado_motivo}<span className="erp-secundario">{c.autorizado_por} · {fechaHoraBo(c.autorizado_en)}</span></> : '—'}</td>
                </tr>
              );
            })}</tbody>
            <tfoot><tr><td colSpan={6}>{filas.length} de {todos.length} camiones</td></tr></tfoot>
          </table></div>
        )}
      </section>
    </>
  );
}

function Historial({ filas, desde, hasta, hoy, mision }: { filas: Excepcion[]; desde: string; hasta: string; hoy: string; mision: VerMision }) {
  return (
    <>
      <form action={RUTA} className="erp-filtros-cartera" key={desde + hasta}>
        <input type="hidden" name="ver" value="excepciones" />
        <CampoFecha nombre="desde" etiqueta="Desde" valor={desde} max={hoy} />
        <CampoFecha nombre="hasta" etiqueta="Hasta" valor={hasta} max={hoy} />
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      <section className="erp-tarjeta erp-tarjeta-tabla">
        {filas.length === 0 ? <p className="erp-vacio">Sin autorizaciones excepcionales del {fechaCorta(desde)} al {fechaCorta(hasta)}.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta">
            <thead><tr><th>Fecha y hora</th><th>Autorizó</th><th>Camión</th><th>Tipo</th><th>Motivo</th></tr></thead>
            <tbody>{filas.map((e) => (
              <tr key={e.id}>
                <td>{fechaHoraBo(e.autorizado_en)}</td><td>{e.autorizado_por}</td>
                <td><strong>{e.placa ?? '—'}</strong> · {mision(e.mision_id, e.mision)}<span className="erp-secundario">{e.cliente ?? '—'}{e.pedido ? ` · ${e.pedido}` : ' · sin pedido'}</span></td>
                <td>{TIPO_EXCEPCION[e.tipo] ?? e.tipo}{e.accion ? <span className="erp-secundario">{ACCIONES_PESO[e.accion as keyof typeof ACCIONES_PESO] ?? e.accion}</span> : null}</td>
                <td>{e.motivo}</td>
              </tr>
            ))}</tbody>
            <tfoot><tr><td colSpan={5}>{filas.length} autorizaciones</td></tr></tfoot>
          </table></div>
        )}
      </section>
    </>
  );
}
