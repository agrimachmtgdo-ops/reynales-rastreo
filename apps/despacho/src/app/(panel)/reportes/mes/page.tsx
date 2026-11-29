import Link from 'next/link';
import { cargarDatosMes, indicadoresDelMes, leerMes, notasDelMes } from '@/lib/reporteMesServidor';
import { fichasTransportistas, formatoHoras, formatoPct, formatoTn, hoyBolivia, servicioPor } from '@/lib/reportes';
import { causasDeFalla, cumplimientoPorCliente, motivoFalla, textoCausa } from '@/lib/cumplimiento';
import { formatoFecha } from '@/lib/pedidos';
import { mesVecino, nombreMes } from '@/lib/tendencia';
import { MINIMO_REPRESENTATIVO } from '@/lib/metas';
import NavReportes from '@/componentes/NavReportes';
import BotonImprimir from '@/componentes/BotonImprimir';

export const dynamic = 'force-dynamic';

/** Reportes R5: el mes en una página, lista para imprimir o guardar en PDF. */
export default async function PaginaReporteMes({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const p = await searchParams;
  const hoy = hoyBolivia();
  const mes = leerMes(p.mes, hoy);
  const d = await cargarDatosMes(mes);
  const indicadores = indicadoresDelMes(d);
  const notas = notasDelMes(d);
  const porCliente = cumplimientoPorCliente(d.envios);
  const causas = causasDeFalla(d.envios);
  const fallas = d.envios.filter((e) => e.otif === false);
  const toneladasCliente = servicioPor(d.filas, 'cliente');
  const transportistas = d.esComercial ? [] : fichasTransportistas(d.filas, d.metas.senal_pct / 100);
  const mesHoy = hoy.slice(0, 7);

  return (
    <>
      <NavReportes activa="mes" esComercial={d.esComercial} veCostos={d.veCostos} />
      <section className="tarjeta reporte-mes">
        <div className="titulo-reporte">
          <div className="reporte-mes-cabeza">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src="/logo.png" alt="Industrias Reynales" className="reporte-mes-logo" />
            <div>
              <h1 style={{ margin: 0 }}>Reporte de {d.actual.nombre}</h1>
              <p className="ayuda" style={{ margin: '4px 0 0' }}>
                Del {formatoFecha(d.actual.desde)} al {formatoFecha(d.actual.hasta)}{d.actual.enCurso ? ' (mes en curso, hasta hoy)' : ''}, comparado con {d.previo.nombre}.
                Generado el {formatoFecha(hoy)}.{d.esComercial ? ' Incluye solo sus clientes.' : ''}
              </p>
            </div>
          </div>
          <div className="acciones-reporte no-imprimir">
            <Link className="boton secundario" href={`/reportes/mes?mes=${mesVecino(mes, -1)}`}>← {nombreMes(mesVecino(mes, -1))}</Link>
            {mes < mesHoy && <Link className="boton secundario" href={`/reportes/mes?mes=${mesVecino(mes, 1)}`}>{nombreMes(mesVecino(mes, 1))} →</Link>}
            <a className="boton" href={`/reportes/mes/exportar?mes=${mes}`}>Descargar Excel</a>
            <BotonImprimir />
          </div>
        </div>
        {d.error && <p className="mensaje-error">Algunas cifras no se pudieron calcular: {d.error}</p>}

        <h2 className="titulo-grupo">Cifras del mes</h2>
        <div className="tabla-desplazable"><table className="tabla-indicadores">
          <thead><tr><th>Indicador</th><th className="numero">{nombreMes(mes, true)}</th><th className="numero">{nombreMes(mesVecino(mes, -1), true)}</th><th className="numero">Cambio</th><th className="numero">Meta</th><th>Sobre</th></tr></thead>
          <tbody>{indicadores.map((i) => (
            <tr key={i.nombre}>
              <td>{i.nombre}</td>
              <td className="numero"><strong className={i.estado === 'bajo' ? 'texto-bajo' : i.estado === 'cumple' ? 'texto-cumple' : undefined}>{i.actual}</strong>
                {i.estado && <span className="sr-only">{i.estado === 'cumple' ? ' (cumple la meta)' : ' (bajo la meta)'}</span>}</td>
              <td className="numero">{i.anterior}</td>
              <td className="numero">{i.cambio ?? '—'}</td>
              <td className="numero">{i.meta ? `${i.meta} ${i.estado === 'cumple' ? '✓' : i.estado === 'bajo' ? '✗' : ''}` : '—'}</td>
              <td className="ayuda-celda">{i.base}</td>
            </tr>
          ))}</tbody>
        </table></div>
        {d.filas.length > 0 && d.filas.length < MINIMO_REPRESENTATIVO && (
          <p className="clave-aviso">Pocos datos todavía ({d.filas.length} entregas): los porcentajes pueden cambiar mucho con cada envío.</p>
        )}

        {notas.length > 0 && (
          <div className="hallazgos">
            <h2 className="titulo-grupo">Lo más importante del mes</h2>
            <ul>{notas.map((n) => <li key={n.texto} className={`hallazgo ${n.tono}`}>{n.texto}</li>)}</ul>
          </div>
        )}
      </section>

      <section className="tarjeta reporte-mes">
        <h2 style={{ marginTop: 0 }}>Cumplimiento por cliente</h2>
        {porCliente.length === 0 ? <p className="ayuda">No hay envíos del programa con fecha comprometida en el mes.</p> : (
          <div className="tabla-desplazable"><table>
            <thead><tr><th>Cliente</th><th className="numero">Envíos</th><th className="numero">OTIF</th><th className="numero">A tiempo</th><th className="numero">Completo</th><th className="numero">TN faltantes</th></tr></thead>
            <tbody>{porCliente.map((c) => (
              <tr key={c.cliente_id}>
                <td>{c.cliente}</td><td className="numero">{c.medidos}</td><td className="numero">{formatoPct(c.pctOtif)}</td>
                <td className="numero">{formatoPct(c.pctATiempo)}</td><td className="numero">{formatoPct(c.pctCompleto)}</td><td className="numero">{formatoTn(c.toneladasFaltantes)}</td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
        {fallas.length > 0 && (
          <div className="rejilla-dos">
            <div>
              <h3>Causas de las fallas</h3>
              <ul className="lista-simple">{causas.map((c) => <li key={c.causa}>{c.nombre}: <strong>{c.fallas}</strong> ({formatoPct(c.pct)})</li>)}</ul>
            </div>
            <div>
              <h3>Envíos fuera de OTIF</h3>
              <ul className="lista-simple">{fallas.slice(0, 10).map((e) => (
                <li key={e.envio_id}>{e.pedido_codigo} · envío {e.numero} · {e.cliente}: {motivoFalla(e)}{e.causa ? ` (${textoCausa(e.causa)})` : ''}</li>
              ))}{fallas.length > 10 && <li>… y {fallas.length - 10} más (ver Cumplimiento o el Excel).</li>}</ul>
            </div>
          </div>
        )}
      </section>

      <section className="tarjeta reporte-mes">
        <h2 style={{ marginTop: 0 }}>Entregas por cliente</h2>
        {toneladasCliente.length === 0 ? <p className="ayuda">No hay misiones entregadas en el mes.</p> : (
          <div className="tabla-desplazable"><table>
            <thead><tr><th>Cliente</th><th className="numero">Entregas</th><th className="numero">Toneladas</th><th className="numero">Puntualidad</th><th className="numero">Viaje (mediana)</th></tr></thead>
            <tbody>{toneladasCliente.map((g) => (
              <tr key={g.clave}>
                <td>{g.nombre}</td><td className="numero">{g.entregas}</td><td className="numero">{formatoTn(g.toneladas)}</td>
                <td className="numero">{g.conCompromiso ? formatoPct(g.aTiempo / g.conCompromiso) : '—'}</td><td className="numero">{formatoHoras(g.duracionMediana)}</td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
      </section>

      {transportistas.length > 0 && (
        <section className="tarjeta reporte-mes">
          <h2 style={{ marginTop: 0 }}>Transportistas</h2>
          <div className="tabla-desplazable"><table>
            <thead><tr><th>Transportista</th><th className="numero">Viajes</th><th className="numero">Toneladas</th><th className="numero">Viaje (mediana)</th><th className="numero">Señal GPS</th><th className="numero">Con incidencias</th></tr></thead>
            <tbody>{transportistas.map((t) => (
              <tr key={t.id}>
                <td>{t.nombre}</td><td className="numero">{t.viajes}</td><td className="numero">{formatoTn(t.toneladas)}</td>
                <td className="numero">{formatoHoras(t.duracionMediana)}</td><td className="numero">{formatoPct(t.pctSenal)}</td><td className="numero">{t.conIncidencias}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </section>
      )}
      <p className="ayuda no-imprimir">
        La evolución de los últimos 12 meses está en <Link href={`/reportes/tendencia?hasta=${mes}`}>Tendencia</Link>. Las definiciones de cada cifra, en <Link href="/reportes/indicadores">Indicadores y metas</Link>.
      </p>
    </>
  );
}
