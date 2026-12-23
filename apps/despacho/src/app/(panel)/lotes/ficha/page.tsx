import { avisoSinAcceso, EnlacePantalla } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import { fechaBo } from '@/lib/fechas';
import Link from 'next/link';
import { ETIQUETA_ETAPA, type Etapa } from '@reynales/shared';
import { cargarFichaLote, type CamionFicha, type MisionFicha } from '@/lib/fichaLoteServidor';
import { cantidadLote, formatoKg } from '@/lib/lotes';
import { formatoHora } from '@/lib/tipos';
import { NOVEDAD, textoCantidad, type Novedad } from '@/lib/entrega';
import { NOMBRE_MOMENTO } from '@/lib/documentos';
import { nombreDoc, nombrePais } from '@/lib/documentosReporte';
import { textoMotivo } from '@/lib/reportes';
import { diferenciaPct } from '@/lib/transbordo';
import BotonImprimir from '@/componentes/BotonImprimir';

export const dynamic = 'force-dynamic';

const etapa = (e: string) => ETIQUETA_ETAPA[e as Etapa] ?? e;
const fecha = (f: string) => fechaBo(f);

function textoNovedad(tipo: string, d: Record<string, unknown>): string {
  if (tipo === 'emergencia') return `Emergencia: ${String(d.motivo ?? 'sin motivo')}`;
  const motivo = typeof d.motivo === 'string' ? textoMotivo(d.motivo) : 'Incidencia';
  if (d.diferencia_kg != null) return `${motivo} (${Number(d.diferencia_kg) > 0 ? '+' : ''}${formatoKg(Number(d.diferencia_kg))})`;
  if (d.faltante_kg != null) return `${motivo} (faltan ${formatoKg(Number(d.faltante_kg))})`;
  return motivo;
}

function Inspeccion({ c }: { c: CamionFicha }) {
  if (c.inspeccion?.resultado === 'aprobado') {
    return <>Aprobada {formatoHora(c.inspeccion.realizada_en)}{c.inspeccion.inspector ? ` · ${c.inspeccion.inspector}` : ''}{c.inspeccion.rechazos > 0 ? ` · ${c.inspeccion.rechazos} rechazo(s) antes` : ''}</>;
  }
  if (c.liberado_en) return <>Liberado por el administrador</>;
  if (c.inspeccion) return <span className="texto-alerta">Rechazada {formatoHora(c.inspeccion.realizada_en)}</span>;
  return <span className="texto-alerta">Sin inspección</span>;
}

function SeccionMision({ m, ficha }: { m: MisionFicha; ficha: NonNullable<Awaited<ReturnType<typeof cargarFichaLote>>['ficha']> }) {
  const fabrica = m.camiones.filter((c) => c.tramo === 1);
  const transbordo = m.camiones.filter((c) => c.tramo > 1);
  const placa = (id: string | null) => (id ? m.camiones.find((c) => c.id === id)?.placa ?? null : null);
  return (
    <section className="tarjeta ficha-mision">
      <div className="carga-titulo">
        <h2 style={{ margin: 0 }}><EnlacePantalla href={`/misiones/${m.id}`}>{m.codigo}</EnlacePantalla> · {m.cliente}</h2>
        <span className={`etiqueta ${m.etapa}`}>{etapa(m.etapa)}</span>
      </div>
      <p className="ayuda">Destino: {m.destino} ({nombrePais(m.pais)}){m.factura ? ` · Factura ${m.factura}` : ''}{m.ultimoTramo > 1 ? ` · ${m.ultimoTramo} tramos (transbordo)` : ''}</p>

      <h3>1. Salida de fábrica</h3>
      <div className="tabla-desplazable">
        <table className="tabla-tarjetas">
          <thead><tr><th>Camión</th><th>Del lote</th><th>Inspección</th><th>Balanza</th><th>Precinto</th><th>Salida</th></tr></thead>
          <tbody>
            {fabrica.map((c) => (
              <tr key={c.id}>
                <td data-etiqueta="Camión"><strong>{c.placa}</strong><div className="detalle">{c.transportista} · {c.chofer}</div></td>
                <td data-etiqueta="Del lote">{c.lote ? cantidadLote(c.lote) : '—'}</td>
                <td data-etiqueta="Inspección"><Inspeccion c={c} /></td>
                <td data-etiqueta="Balanza">{c.neto_kg != null ? formatoKg(c.neto_kg) : <span className="texto-alerta">Sin peso</span>}{c.ticket_balanza ? <div className="detalle">Ticket {c.ticket_balanza}</div> : null}</td>
                <td data-etiqueta="Precinto">{c.precinto ?? <span className="texto-alerta">Sin precinto</span>}</td>
                <td data-etiqueta="Salida">{c.salida ? formatoHora(c.salida) : 'aún no sale'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {m.ultimoTramo > 1 && (
        <>
          <h3>2. Transbordo</h3>
          {fabrica.map((c) => {
            const r = ficha.transbordo?.recepciones.get(c.id);
            if (!r) return <p key={c.id} className="nota-estimado">{c.placa}: {c.etapa === 'entregado' ? 'recibido sin conteo del operador.' : 'todavía no llega al transbordo.'}</p>;
            const dif = diferenciaPct(r.kg_recibidos, r.kg_esperados);
            return (
              <p key={c.id} className={dif != null && Math.abs(dif) > 0.5 ? 'alerta' : undefined}>
                Recibido de {c.placa}: <strong>{textoCantidad(r.presentacion, r.unidades, Number(r.kg_recibidos))}</strong>
                {r.kg_esperados != null && <> de {formatoKg(Number(r.kg_esperados))}</>}
                {r.novedad !== 'sin_novedad' && <> · {NOVEDAD[r.novedad as Novedad] ?? r.novedad}</>}
                {' '}· {r.operador ?? 'operador'}, {formatoHora(r.registrada_en)}
              </p>
            );
          })}
          {transbordo.length === 0 ? <p className="nota-estimado">Todavía no hay camiones del tramo 2.</p> : (
            <div className="tabla-desplazable">
              <table className="tabla-tarjetas">
                <thead><tr><th>Camión</th><th>Del lote</th><th>Conteo</th><th>Precinto</th><th>Salida</th></tr></thead>
                <tbody>
                  {transbordo.map((c) => {
                    const k = ficha.transbordo?.conteos.get(c.id);
                    return (
                      <tr key={c.id}>
                        <td data-etiqueta="Camión"><strong>{c.placa}</strong><div className="detalle">Tramo {c.tramo} · {c.transportista} · {c.chofer}</div></td>
                        <td data-etiqueta="Del lote">{c.lote ? cantidadLote(c.lote) : <span className="detalle">Sin lotes registrados</span>}</td>
                        <td data-etiqueta="Conteo">{k ? textoCantidad(k.presentacion, k.unidades, Number(k.kg)) : <span className="detalle">Sin conteo</span>}</td>
                        <td data-etiqueta="Precinto">{c.precinto ?? '—'}</td>
                        <td data-etiqueta="Salida">{c.salida ? formatoHora(c.salida) : 'aún no sale'}</td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}

      <h3>{m.ultimoTramo > 1 ? '3' : '2'}. Entrega al cliente</h3>
      {m.pruebas.length === 0 ? (
        <p className="nota-estimado">{m.etapa === 'entregado' ? 'Entregado sin prueba de entrega registrada.' : 'Todavía no se entrega.'}</p>
      ) : (
        <ul className="datos-camion">
          {m.pruebas.map((p) => {
            const dif = p.kg_despachados != null ? Number(p.kg_recibidos) - Number(p.kg_despachados) : null;
            return (
              <li key={p.id}>
                {placa(p.asignacion_id) ?? 'Camión'}: recibió <strong>{p.recibido_por}</strong>, {formatoHora(p.registrada_en)} ·{' '}
                {textoCantidad(p.presentacion, p.unidades_recibidas, Number(p.kg_recibidos))}
                {p.kg_despachados != null && <> de {formatoKg(Number(p.kg_despachados))}</>}
                {dif != null && dif !== 0 && <strong className={dif < 0 ? 'texto-alerta' : undefined}> ({dif > 0 ? '+' : ''}{formatoKg(dif)})</strong>}
                {p.novedad !== 'sin_novedad' && <> · Novedad: {NOVEDAD[p.novedad as Novedad] ?? p.novedad}{p.nota ? ` (${p.nota})` : ''}</>}
              </li>
            );
          })}
        </ul>
      )}

      <h3>Documentos</h3>
      {m.documentos.length === 0 ? <p className="nota-estimado">No hay documentos subidos.</p> : (
        <ul className="datos-camion">
          {m.documentos.map((d, i) => (
            <li key={i}>{nombreDoc(d.clave)}{d.numero ? ` N.º ${d.numero}` : ''}{placa(d.asignacion_id) ? ` · ${placa(d.asignacion_id)}` : ''} · subido {formatoHora(d.creado_en)}</li>
          ))}
        </ul>
      )}
      {m.faltan.length > 0 && (
        <p className="alerta">Faltan: {m.faltan.map((f) => `${nombreDoc(f.documento)}${f.placa ? ` (${f.placa})` : ''} · ${NOMBRE_MOMENTO[f.momento] ?? f.momento}`).join('; ')}.</p>
      )}

      <h3>Novedades</h3>
      {m.novedades.length === 0 ? <p className="nota-estimado">Sin novedades registradas.</p> : (
        <ul className="datos-camion">
          {m.novedades.map((n, i) => (
            <li key={i}>{formatoHora(n.ocurrido_en)} · {placa(n.asignacion_id) ?? 'camión'}: {textoNovedad(n.tipo, n.detalle)}</li>
          ))}
        </ul>
      )}
    </section>
  );
}

/** Ficha de un lote: toda su historia desde la fábrica hasta el cliente, para un reclamo o una auditoría. */
export default async function PaginaFichaLote({ searchParams }: { searchParams: Promise<{ lote?: string; producto?: string }> }) {
  const sinAcceso = await avisoSinAcceso('/lotes/ficha');
  if (sinAcceso) return sinAcceso;
  const { lote = '', producto = '' } = await searchParams;
  const { ficha, opciones, error } = lote ? await cargarFichaLote(lote, producto || undefined) : { ficha: null, opciones: undefined, error: undefined };
  if (opciones) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <h1>Lote {lote.toUpperCase()}</h1>
        <p>Este número de lote existe en más de un producto. Elija cuál:</p>
        <ul>{opciones.map((o) => <li key={o.id}><Link href={`/lotes/ficha?lote=${encodeURIComponent(lote)}&producto=${o.id}`}>{o.nombre}</Link></li>)}</ul>
      </section>
      </>
    );
  }
  if (!ficha) {
    return (
      <>
      <AvisoLectura />
      <section className="tarjeta">
        <p className={error ? 'mensaje-error' : undefined}>{error ? `No se pudo abrir la ficha: ${error}` : 'No se encontró ese lote, o no tiene acceso a sus misiones.'}</p>
        <Link href="/lotes">← Volver a Lotes</Link>
      </section>
      </>
    );
  }
  const fabrica = ficha.misiones.flatMap((m) => m.camiones.filter((c) => c.tramo === 1 && c.lote));
  const totalKg = fabrica.reduce((t, c) => t + Number(c.lote!.kg), 0);
  const totalUnid = fabrica.every((c) => c.lote!.unidades != null) ? fabrica.reduce((t, c) => t + (c.lote!.unidades ?? 0), 0) : null;
  const clientes = new Set(ficha.misiones.map((m) => m.cliente));
  const entregadas = ficha.misiones.filter((m) => m.etapa === 'entregado').length;
  const conNovedad = ficha.misiones.filter((m) => m.novedades.length > 0
    || m.pruebas.some((p) => p.novedad !== 'sin_novedad')).length;

  return (
    <>
      <AvisoLectura />
      <p className="no-imprimir"><Link href={`/lotes?q=${encodeURIComponent(ficha.lote)}`}>← Lotes</Link> · <Link href={`/produccion/trazabilidad?codigo=${encodeURIComponent(ficha.lote)}`}>Trazabilidad completa</Link></p>
      <section className="tarjeta">
        <div className="carga-titulo">
          <h1 style={{ margin: 0 }}>Ficha del lote {ficha.lote}</h1>
          <BotonImprimir />
        </div>
        <dl className="seg-datos" style={{ marginTop: 12 }}>
          <dt>Producto</dt><dd>{ficha.producto}</dd>
          <dt>Producción</dt><dd>{ficha.fecha_produccion ? fecha(ficha.fecha_produccion) : 'sin fecha registrada'}</dd>
          <dt>Salió de fábrica</dt><dd><strong>{totalUnid != null && fabrica[0] ? cantidadLote({ presentacion: fabrica[0].lote!.presentacion, unidades: totalUnid, kg: totalKg }) : formatoKg(totalKg)}</strong> en {fabrica.length === 1 ? '1 camión' : `${fabrica.length} camiones`}</dd>
          <dt>Clientes</dt><dd>{[...clientes].join(', ')}</dd>
          <dt>Misiones</dt><dd>{ficha.misiones.length} · {entregadas} entregada(s){conNovedad > 0 ? ` · ${conNovedad} con novedades` : ''}</dd>
        </dl>
        <p className="ayuda">Generada el {formatoHora(new Date().toISOString())} (hora de Bolivia). Use «Imprimir / guardar PDF» para enviarla en un reclamo o una auditoría.</p>
      </section>
      {ficha.misiones.map((m) => <SeccionMision key={m.id} m={m} ficha={ficha} />)}
    </>
  );
}
