import { avisoSinAcceso } from '@/componentes/AccesoPantalla';
import AvisoLectura from '@/componentes/AvisoLectura';
import Link from 'next/link';
import { CODIGOS_PAIS } from '@reynales/shared';
import { crearClienteServidor } from '@/lib/supabase/server';
import { cargarDocumentosReporte } from '@/lib/documentosReporteServidor';
import {
  analizarMision, documentosPor, nombreDoc, nombrePais, porDocumento, resumirDocumentos, type GrupoDocumentos,
} from '@/lib/documentosReporte';
import { NOMBRE_MOMENTO, type ItemExpediente } from '@/lib/documentos';
import { formatoPct, leerFiltros } from '@/lib/reportes';
import { fechaHoraBolivia } from '@/lib/programa';
import { formatoFecha } from '@/lib/pedidos';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';
import FiltrosAutomaticos from '@/componentes/FiltrosAutomaticos';
import Definicion from '@/componentes/Definicion';
import { consultarPermisos } from '@/lib/permisosServidor';

export const dynamic = 'force-dynamic';

function Cifra({ titulo, valor, detalle, alerta, definicion }: { titulo: string; valor: string; detalle?: string; alerta?: boolean; definicion?: string }) {
  return (
    <div className={alerta ? 'cifra cifra-alerta' : 'cifra'}>
      <span className="cifra-titulo">{titulo}{definicion && <> <Definicion texto={definicion} /></>}</span>
      <span className="cifra-valor">{valor}</span>
      {detalle && <span className="cifra-detalle">{detalle}</span>}
    </div>
  );
}

const de = (n: number, total: number) => `${n} de ${total}`;
/** «Factura», «Ticket de balanza (2540EPY)». */
const textoItem = (i: ItemExpediente) => `${nombreDoc(i.documento)}${i.placa ? ` (${i.placa})` : ''}`;
const lista = (items: ItemExpediente[]) => items.map(textoItem).join(', ');

function TablaGrupo({ titulo, columna, grupos }: { titulo: string; columna: string; grupos: GrupoDocumentos[] }) {
  return (
    <div>
      <h2>{titulo}</h2>
      <div className="tabla-desplazable"><table className="tabla-tarjetas">
        <thead><tr>
          <th>{columna}</th><th className="numero">Misiones</th><th className="numero">Completas al salir</th>
          <th className="numero">Con pendientes hoy</th><th>Documento que más falta</th>
        </tr></thead>
        <tbody>{grupos.map((g) => (
          <tr key={g.clave}>
            <td>{g.nombre}</td>
            <td data-etiqueta="Misiones" className="numero">{g.misiones}</td>
            <td data-etiqueta="Completas al salir" className={`numero${g.completasAlSalir < g.exigenAlSalir ? ' docs-faltan' : ''}`}>
              {g.exigenAlSalir ? `${g.completasAlSalir} de ${g.exigenAlSalir}` : '—'}
            </td>
            <td data-etiqueta="Con pendientes hoy" className={`numero${g.pendientesHoy ? ' docs-faltan' : ''}`}>{g.pendientesHoy || '—'}</td>
            <td data-etiqueta="Documento que más falta">{g.masFalta ? nombreDoc(g.masFalta) : '—'}</td>
          </tr>
        ))}</tbody>
      </table></div>
    </div>
  );
}

/** Documentos y expediente: completos al salir de fábrica y hoy, qué falta y a quién. */
export default async function PaginaDocumentos({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sinAcceso = await avisoSinAcceso('/reportes/documentos');
  if (sinAcceso) return sinAcceso;
  const sp = await searchParams;
  const filtros = leerFiltros(sp);
  const supabase = await crearClienteServidor();
  const [datos, { data: permisos }, { data: clientes }] = await Promise.all([
    cargarDocumentosReporte(filtros.desde, filtros.hasta, { cliente: filtros.cliente, pais: filtros.pais }),
    consultarPermisos(supabase),
    supabase.from('clientes').select('id, razon_social').order('razon_social'),
  ]);
  const esComercial = permisos.soloClientesPropios;
  const misiones = datos.misiones.map(analizarMision);
  const r = resumirDocumentos(misiones);
  const documentos = porDocumento(misiones);
  const entregadasPendientes = misiones.filter((a) => a.entregada && !a.completoHoy);
  const enCursoPendientes = misiones.filter((a) => !a.entregada && !a.completoHoy);
  const salieronIncompletas = misiones.filter((a) => a.exigeAlSalir && !a.completoAlSalir);
  const hayFiltros = !!(filtros.cliente || filtros.pais);
  const q = new URLSearchParams({ desde: filtros.desde, hasta: filtros.hasta });
  if (filtros.cliente) q.set('cliente', filtros.cliente);
  if (filtros.pais) q.set('pais', filtros.pais);

  return (
    <>
      <AvisoLectura />
      <NavReportes activa="documentos" esComercial={esComercial} veCostos={permisos.veCostos}
        titulo="Documentos y expediente"
        descripcion={<>
          Misiones cuyo primer camión salió de fábrica entre el {formatoFecha(filtros.desde)} y el {formatoFecha(filtros.hasta)}.
          Lo exigido sigue los requisitos de documentos de cada cliente y destino (Catálogos).
          {esComercial && ' Ve solo los clientes a su cargo.'}
        </>}
        acciones={<>
          <a className="boton secundario" href={`/reportes/documentos/exportar?${q.toString()}`}>Excel</a>
          <BotonImprimir principal texto="Imprimir" />
        </>} />
      <section className="tarjeta">
        <FiltrosAutomaticos className="filtros-reporte no-imprimir">
          <label>Desde<input type="date" name="desde" defaultValue={filtros.desde} /></label>
          <label>Hasta<input type="date" name="hasta" defaultValue={filtros.hasta} /></label>
          <label>Cliente
            <select name="cliente" defaultValue={filtros.cliente ?? ''}>
              <option value="">Todos</option>
              {(clientes ?? []).map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
            </select>
          </label>
          <label>País de destino
            <select name="pais" defaultValue={filtros.pais ?? ''}>
              <option value="">Todos</option>
              {CODIGOS_PAIS.map((p) => <option key={p} value={p}>{nombrePais(p)}</option>)}
            </select>
          </label>
          <div className="acciones-filtro">
            <button className="boton">Aplicar</button>
            {hayFiltros && <Link href={`/reportes/documentos?desde=${filtros.desde}&hasta=${filtros.hasta}`} className="enlace-cancelar">Quitar filtros</Link>}
          </div>
        </FiltrosAutomaticos>

        {datos.error ? <p className="mensaje-error">No se pudo armar el reporte: {datos.error}</p> : (
          <>
            <div className="cifras">
              <Cifra titulo="Misiones" valor={String(r.misiones)} detalle="salieron de fábrica en el período" />
              <Cifra titulo="Completas al salir de fábrica" valor={formatoPct(r.pctAlSalir)} detalle={de(r.completasAlSalir, r.exigenAlSalir)}
                alerta={r.completasAlSalir < r.exigenAlSalir}
                definicion="Misiones que tenían subidos todos los documentos de salida de fábrica (por ejemplo, factura y DEX) cuando salió el camión. Un documento subido después de la salida no cuenta." />
              <Cifra titulo="Entregadas con expediente completo" valor={formatoPct(r.pctEntregadas)} detalle={de(r.entregadasCompletas, r.entregadas)}
                alerta={r.entregadasPendientes > 0}
                definicion="Misiones entregadas que hoy tienen todos los documentos exigidos (salida de fábrica, transbordo y entrega). El embarque (booking, BL) no se cuenta." />
              <Cifra titulo="Entregadas con pendientes" valor={String(r.entregadasPendientes)} detalle="para cerrar el expediente" alerta={r.entregadasPendientes > 0} />
              <Cifra titulo="En curso con pendientes" valor={String(r.enCursoPendientes)} detalle="todavía en camino" />
              <Cifra titulo="Documento que más falta" valor={r.masFalta ? nombreDoc(r.masFalta) : '—'} detalle={r.documentosFaltantesHoy ? `${r.documentosFaltantesHoy} documentos faltan hoy` : 'nada falta hoy'} />
            </div>
            {r.misiones > 0 && r.misiones < MINIMO_REPRESENTATIVO && (
              <p className="clave-aviso">Pocos datos todavía ({r.misiones} misiones): los porcentajes pueden cambiar mucho con cada envío.</p>
            )}
          </>
        )}
      </section>

      {!datos.error && r.misiones === 0 && (
        <section className="tarjeta"><p>Ninguna misión salió de fábrica en este período{hayFiltros ? ' con estos filtros' : ''}.</p></section>
      )}

      {(entregadasPendientes.length > 0 || enCursoPendientes.length > 0) && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Documentos por cerrar</h2>
          {entregadasPendientes.length > 0 && (
            <>
              <h3>Entregadas con documentos pendientes ({entregadasPendientes.length})</h3>
              <div className="tabla-desplazable"><table className="tabla-tarjetas">
                <thead><tr><th>Misión</th><th>Cliente</th><th>Destino</th><th>Salida</th><th>Falta</th></tr></thead>
                <tbody>{entregadasPendientes.map((a) => (
                  <tr key={a.mision.id}>
                    <td><Link href={`/misiones/${a.mision.id}`}>{a.mision.codigo}</Link></td>
                    <td data-etiqueta="Cliente">{a.mision.cliente}</td>
                    <td data-etiqueta="Destino">{a.mision.destino} ({nombrePais(a.mision.pais)})</td>
                    <td data-etiqueta="Salida">{fechaHoraBolivia(a.mision.salida)}</td>
                    <td data-etiqueta="Falta" className="docs-faltan">{lista(a.faltanHoy)}</td>
                  </tr>
                ))}</tbody>
              </table></div>
            </>
          )}
          {enCursoPendientes.length > 0 && (
            <>
              <h3>En curso con documentos pendientes ({enCursoPendientes.length})</h3>
              <ul className="lista-simple">
                {enCursoPendientes.map((a) => (
                  <li key={a.mision.id}>
                    <Link href={`/misiones/${a.mision.id}`}>{a.mision.codigo}</Link> · {a.mision.cliente} · {nombrePais(a.mision.pais)} · falta {lista(a.faltanHoy)}
                  </li>
                ))}
              </ul>
            </>
          )}
        </section>
      )}

      {salieronIncompletas.length > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Salieron de fábrica sin documentos ({salieronIncompletas.length})</h2>
          <p className="ayuda">Documentos de salida de fábrica que no estaban subidos cuando salió el camión, aunque se hayan subido después.</p>
          <ul className="lista-simple">
            {salieronIncompletas.map((a) => (
              <li key={a.mision.id}>
                <Link href={`/misiones/${a.mision.id}`}>{a.mision.codigo}</Link> · {a.mision.cliente} · salió {fechaHoraBolivia(a.mision.salida)} ·
                {' '}faltaba {lista(a.faltabanAlSalir)}
                {a.faltabanAlSalir.every((i) => !a.faltanHoy.some((x) => x.documento === i.documento && x.asignacion_id === i.asignacion_id)) && ' · ya se subió'}
              </li>
            ))}
          </ul>
        </section>
      )}

      {documentos.length > 0 && (
        <section className="tarjeta">
          <h2 style={{ marginTop: 0 }}>Por documento</h2>
          <div className="tabla-desplazable"><table className="tabla-tarjetas">
            <thead><tr><th>Documento</th><th>Se pide en</th><th className="numero">Misiones que lo exigen</th><th className="numero">Faltó al salir</th><th className="numero">Falta hoy</th></tr></thead>
            <tbody>{documentos.map((f) => (
              <tr key={`${f.documento}|${f.momento}`}>
                <td>{nombreDoc(f.documento)}</td>
                <td data-etiqueta="Se pide en">{NOMBRE_MOMENTO[f.momento] ?? f.momento}</td>
                <td data-etiqueta="Misiones que lo exigen" className="numero">{f.exigen}</td>
                <td data-etiqueta="Faltó al salir" className={`numero${f.faltoAlSalir ? ' docs-faltan' : ''}`}>{f.momento === 'salida_fabrica' ? (f.faltoAlSalir || '—') : 'no aplica'}</td>
                <td data-etiqueta="Falta hoy" className={`numero${f.faltaHoy ? ' docs-faltan' : ''}`}>{f.momento === 'embarque' ? 'no se cuenta' : (f.faltaHoy || '—')}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </section>
      )}

      {misiones.length > 0 && (
        <section className="tarjeta grupos-cartera">
          <TablaGrupo titulo="Por cliente" columna="Cliente" grupos={documentosPor(misiones, 'cliente')} />
          <TablaGrupo titulo="Por país de destino" columna="País" grupos={documentosPor(misiones, 'pais')} />
        </section>
      )}

      {misiones.length > 0 && (
        <section className="tarjeta">
          <p className="ayuda" style={{ margin: 0 }}>
            Qué documentos abre el cliente desde su enlace todavía no se mide: el enlace aún no registra cada apertura. Se agregará en una próxima entrega.
          </p>
        </section>
      )}
    </>
  );
}
