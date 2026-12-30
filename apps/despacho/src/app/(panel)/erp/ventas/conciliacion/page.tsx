import Link from 'next/link';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { cuadra, dinero, enEspera, kilos, sentido, UNIDAD, VIA, type AjustePeso, type FilaConciliacion } from '@/lib/contadoImpago';
import { ComoFunciona, Encabezado, FaltaMigracion, Resultado, SinAcceso } from '../../Pestanas';
import { Chip, type Tono } from '../../Controles';
import Confirmar from '../../Confirmar';
import CampoFecha from '../../CampoFecha';
import BotonEnviar from '../../Envio';
import { decidirAjustePeso, proponerAjustePeso } from '../acciones';

export const dynamic = 'force-dynamic';
const RUTA = '/erp/ventas/conciliacion';
const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const TONO_AJUSTE: Record<AjustePeso['estado'], Tono> = { propuesto: 'espera', confirmado: 'ok', rechazado: 'error', anulado: 'neutral' };
const ESTADO_AJUSTE: Record<AjustePeso['estado'], string> = { propuesto: 'Espera al Gerente General', confirmado: 'Confirmado', rechazado: 'Rechazado', anulado: 'Anulado con su factura' };
const cuantos = (n: number | null) => (n == null ? '—' : Number(n).toLocaleString('es-BO'));

/** Comercial y Ventas › Conciliación de peso: sacos, kilos, inventario, factura, estibaje y comprobante de cada venta, lado a lado. */
export default async function PaginaConciliacionPeso({ searchParams }: { searchParams: Promise<{ desde?: string; hasta?: string; ver?: string; ok?: string; error?: string }> }) {
  const q = await searchParams;
  const hoy = hoyLaPaz();
  const desde = FECHA.test(q.desde ?? '') ? q.desde! : `${hoy.slice(0, 8)}01`;
  const hasta = FECHA.test(q.hasta ?? '') ? q.hasta! : hoy;
  const titulo = 'Conciliación de peso';
  const supabase = await crearClienteServidor();
  const { data: yoCrudo, error: eYo } = await supabase.rpc('conciliacion_yo');
  if (eYo) return <><AvisoLectura /><FaltaMigracion error={eYo} titulo={titulo} /></>;
  const yo = yoCrudo as { ve: boolean; propone: boolean; confirma: boolean };
  if (!yo.ve) return <><AvisoLectura /><SinAcceso titulo={titulo} /></>;
  const { data, error } = await supabase.rpc('conciliacion_ventas', { p_desde: desde, p_hasta: hasta });
  const filas = (data ?? []) as FilaConciliacion[];
  const todas = q.ver === 'todas';
  const revisar = filas.filter((f) => !cuadra(f) || enEspera(f));
  const lista = todas ? filas : revisar;
  const enlace = (ver: string) => `${RUTA}?desde=${desde}&hasta=${hasta}${ver ? `&ver=${ver}` : ''}`;
  const volver = enlace(todas ? 'todas' : '');
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={titulo} ayuda={`Del ${fechaBo(desde)} al ${fechaBo(hasta)}. Ventas locales por la fecha de la nota; camiones, por su salida o el cierre de su carga.`} />
      <ComoFunciona>
        <p>Por saco o big bag: el importe no cambia por el peso; el comprobante muestra los bultos y también los kilos reales.</p>
        <p>Por kilo o por tonelada: el importe corresponde al peso real entregado. Si la factura salió por otro peso, la diferencia aparece como ajuste pendiente.</p>
        <p>A favor del cliente se hace con una nota de crédito; lo que falta cobrar, con una factura complementaria. Lo propone administración y lo confirma el Gerente General. La factura emitida, los cobros y el inventario no se tocan.</p>
        <p>El estibaje va por su propia tarifa y el inventario, siempre por el peso real.</p>
      </ComoFunciona>
      <Resultado ok={q.ok} error={q.error} />
      {error && <p className="erp-aviso error" role="alert">{mensajeError(error)}</p>}
      <form className="erp-filtros-cartera" action={RUTA} key={`${desde}${hasta}`}>
        <CampoFecha nombre="desde" etiqueta="Desde" valor={desde} /><CampoFecha nombre="hasta" etiqueta="Hasta" valor={hasta} />
        {todas && <input type="hidden" name="ver" value="todas" />}
        <button className="boton secundario boton-chico">Ver</button>
      </form>
      {!error && (
        <div className="erp-filtros"><div className="segmento-estado">
          <Link href={enlace('')} aria-current={todas ? undefined : 'page'}>Por revisar · {revisar.length}</Link>
          <Link href={enlace('todas')} aria-current={todas ? 'page' : undefined}>Todas · {filas.length}</Link>
        </div></div>
      )}
      {!error && lista.length === 0 && <section className="erp-tarjeta"><p className="erp-vacio">{filas.length ? 'Todas las ventas del período cuadran.' : 'No hay ventas cargadas en el período.'}</p></section>}
      {lista.map((f) => <Venta key={`${f.clase}${f.id}`} f={f} yo={yo} volver={volver} />)}
    </>
  );
}

function Venta({ f, yo, volver }: { f: FilaConciliacion; yo: { propone: boolean; confirma: boolean }; volver: string }) {
  const s = sentido(f);
  const espera = enEspera(f);
  const href = f.clase === 'local' ? `/erp/ventas-locales?id=${f.id}` : f.factura_id ? `/erp/documento?tipo=factura&id=${f.factura_id}` : null;
  // Una venta local no admite otra factura del mismo documento.
  const proponible = s && f.factura_id && !espera && yo.propone && (s.aFavor || f.clase === 'camion');
  return (
    <section className="erp-tarjeta" aria-label={`${f.documento}, ${f.cliente}`}>
      <div className="erp-tarjeta-cabeza">
        <h2>{href ? <Link href={href}>{f.documento}</Link> : f.documento} · {f.cliente}</h2>
        <Chip tono={cuadra(f) ? 'ok' : 'espera'}>{cuadra(f) ? 'Cuadra' : 'Por revisar'}</Chip>
      </div>
      <p className="ayuda">{fechaBo(f.fecha)} · {UNIDAD[f.unidad]}{f.camiones ? ` · ${f.camiones}` : ''}{f.factura ? ` · factura ${f.factura}` : ''}{f.devuelto_kg ? ` · devolvió ${kilos(f.devuelto_kg)}` : ''}</p>
      <div className="erp-cifras seis">
        <div className="erp-cifra"><span>Cargado</span><strong>{f.sacos == null ? 'Granel' : `${cuantos(f.sacos)} sacos`}</strong><small>nominal {kilos(f.kg_nominal)}</small></div>
        <div className="erp-cifra"><span>Peso real</span><strong>{kilos(f.kg_real)}</strong><small>{f.saco_dif_kg ? `último saco ${f.saco_dif_kg > 0 ? '+' : ''}${kilos(f.saco_dif_kg)}` : ' '}</small></div>
        <div className="erp-cifra"><span>Inventario</span><strong>{kilos(f.kg_inventario)}</strong><small>salió de los lotes</small></div>
        <div className="erp-cifra"><span>Facturado</span><strong>{f.facturado == null ? '—' : dinero(f.facturado, f.moneda ?? 'BOB')}</strong><small>{f.kg_facturado == null ? (f.facturado == null ? 'sin factura' : 'por saco') : kilos(f.kg_facturado)}</small></div>
        <div className="erp-cifra"><span>Estibaje</span><strong>{f.estiba_sacos == null ? '—' : `${cuantos(f.estiba_sacos)} sacos`}</strong><small>{f.estiba_importe == null ? ' ' : dinero(f.estiba_importe, 'BOB')}</small></div>
        <div className="erp-cifra"><span>{f.clase === 'local' ? 'Comprobante' : 'Factura y balanza'}</span><strong>{f.comprobante_sacos == null ? '—' : `${cuantos(f.comprobante_sacos)} sacos`}</strong><small>{kilos(f.comprobante_kg)}</small></div>
      </div>
      {f.diferencias.length > 0 && <ul className="erp-lista-simple">{f.diferencias.map((d) => <li key={d}><span>{d}</span></li>)}</ul>}
      {f.aviso && <p className="ayuda">{f.aviso}</p>}
      {s && <p className="erp-aviso" role="status"><strong>{s.texto}: {s.monto}.</strong> {espera ? 'El ajuste espera al Gerente General.' : proponible ? 'Administración propone el ajuste.' : f.clase === 'local' && !s.aFavor ? 'Se cobra con otra nota por la diferencia.' : 'Ajuste pendiente de administración.'}</p>}
      {proponible && (
        <details className="erp-desplegable">
          <summary>Proponer {s.aFavor ? 'nota de crédito' : 'factura complementaria'} por {s.monto}</summary>
          <form action={proponerAjustePeso} className="erp-rejilla">
            <input type="hidden" name="factura" value={f.factura_id!} /><input type="hidden" name="monto" value={f.ajuste_pendiente} /><input type="hidden" name="volver" value={volver} />
            {!s.aFavor && <label className="erp-campo ancho">N.º de la factura complementaria<input name="documento" required maxLength={40} /></label>}
            <label className="erp-campo ancho">Motivo<input name="motivo" required minLength={5} maxLength={300} placeholder="Ej. último saco con otro peso, ticket 1234" /></label>
            <BotonEnviar texto="Proponer ajuste" className="boton boton-chico" />
          </form>
        </details>
      )}
      {f.ajustes.length > 0 && (
        <ul className="erp-lista-simple" aria-label="Ajustes por peso">{f.ajustes.map((a) => (
          <li key={a.id}>
            <span>Ajuste {a.numero} · {VIA[a.via]}{a.nota_credito ? ` NC-${a.nota_credito}` : a.documento ? ` ${a.documento}` : ''} · {dinero(Math.abs(a.monto), f.moneda ?? 'BOB')} {a.monto < 0 ? 'a favor del cliente' : 'por cobrar'} · «{a.motivo}» · propuso {a.propuso ?? '—'}, {fechaBo(a.registrado_en)}
              {a.decidio ? ` · decidió ${a.decidio}` : ''}{a.motivo_decision ? `: «${a.motivo_decision}»` : ''}</span>
            {a.estado === 'propuesto' && yo.confirma ? (
              <div className="erp-decidir">
                <form action={decidirAjustePeso}>
                  <input type="hidden" name="id" value={a.id} /><input type="hidden" name="volver" value={volver} />
                  <BotonEnviar texto="Confirmar" className="boton boton-chico" name="decision" value="confirmar" />
                </form>
                <form action={decidirAjustePeso}>
                  <input type="hidden" name="id" value={a.id} /><input type="hidden" name="volver" value={volver} /><input type="hidden" name="decision" value="rechazar" />
                  <Confirmar texto="Rechazar" titulo={`Rechazar el ajuste ${a.numero}`} detalle="La diferencia sigue pendiente." confirmar="Rechazar" peligro motivo />
                </form>
              </div>
            ) : <Chip tono={TONO_AJUSTE[a.estado]}>{ESTADO_AJUSTE[a.estado]}</Chip>}
          </li>
        ))}</ul>
      )}
    </section>
  );
}
