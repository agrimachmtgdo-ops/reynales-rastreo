import Link from 'next/link';
import { fechaHoraBo } from '@/lib/fechas';
import { fechaCorta, monto } from '@/lib/tesoreria';
import { CLASES_FACTURA, compararVersiones, type CambioReporte, type FilaFactura, type PeriodoReportado, type VersionReporte } from '@/lib/facturacion';
import { Chip } from '../../Controles';
import { reportarFacturacion } from '../../acciones';

const QUE: Record<CambioReporte['que'], string> = { entra: 'Entra al período', sale: 'Sale del período', cambia: 'Cambia' };

/** Lo que se informó de este período, versión por versión, frente a lo que hoy dice el sistema. Guardar una versión no bloquea nada. */
export default function Reportado({ filas, versiones, periodos, version, puede, termino, enlace, ruta, excel }: {
  filas: FilaFactura[]; versiones: VersionReporte[]; periodos: PeriodoReportado[]; version: number | null; puede: boolean; termino: boolean; enlace: string; ruta: string; excel: string;
}) {
  const ultima = versiones.at(-1);
  const base = versiones.find((v) => v.version === version) ?? ultima;
  const siguiente = base && base !== ultima ? versiones[versiones.indexOf(base) + 1] : undefined;
  const r = base ? compararVersiones(base.filas, siguiente?.filas ?? filas, monto, fechaCorta) : null;
  const vigente = ultima ? compararVersiones(ultima.filas, filas, monto, fechaCorta).cambios.length > 0 : true;
  return (
    <section className="erp-tarjeta erp-tarjeta-tabla">
      <div className="erp-tarjeta-cabeza"><h2>Período reportado</h2>
        {ultima ? <Chip tono={vigente ? 'espera' : 'ok'}>{vigente ? 'Cambió después de informarse' : 'Coincide con lo informado'}</Chip> : null}</div>
      <div className="erp-reportado">
        {versiones.length === 0 ? <p className="ayuda">Este período todavía no se guardó como reportado.</p> : (
          <ul className="erp-lista-simple">{versiones.map((v) => (
            <li key={v.version}><span><Link href={`${enlace}&version=${v.version}`} aria-current={v === base ? 'true' : undefined}><strong>Versión {v.version}</strong></Link>
              <span className="erp-secundario">{fechaHoraBo(v.en)} · {v.quien ?? 'Usuario'}{v.motivo ? ` · ${v.motivo}` : ''}</span></span>
              <a href={`${excel}&version=${v.version}`}>Excel</a></li>))}</ul>)}
        {puede && termino && vigente && filas.length > 0 && (
          <form action={reportarFacturacion} className="erp-fila-form">
            <input type="hidden" name="periodo" value={excel.split('?')[1]} /><input type="hidden" name="volver" value={enlace} />
            {ultima ? <label className="erp-campo">Motivo de la corrección<input name="motivo" required minLength={5} maxLength={300} /></label> : null}
            <button className="boton secundario boton-chico">{ultima ? 'Guardar versión corregida' : 'Guardar como reportado'}</button>
          </form>
        )}
        {!termino && versiones.length === 0 ? <p className="ayuda">Se puede guardar cuando el período termine.</p> : null}
      </div>
      {base && r && r.cambios.length > 0 && (
        <>
          <h3 className="erp-subtitulo">De la versión {base.version} {siguiente ? `a la versión ${siguiente.version}` : 'a lo que hoy dice el sistema'}</h3>
          {r.totales.length > 0 && <div className="erp-tabla-envoltura"><table className="erp-tabla">
            <thead><tr><th>Clase</th><th className="num">Informado</th><th className="num">Actualizado</th><th className="num">Diferencia</th></tr></thead>
            <tbody>{r.totales.map((t) => <tr key={t.clase + t.moneda}><td>{CLASES_FACTURA[t.clase]}</td><td className="num">{monto(t.antes, t.moneda)}</td><td className="num">{monto(t.ahora, t.moneda)}</td><td className="num"><strong>{monto(t.diferencia, t.moneda)}</strong></td></tr>)}</tbody>
          </table></div>}
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-comparar">
            <thead><tr><th>Documento</th><th>Cambio</th><th>Informado</th><th>Actualizado</th></tr></thead>
            <tbody>{r.cambios.map((c) => (
              <tr key={c.que + c.fila.id}><td><strong>{c.fila.documento}</strong><span className="erp-secundario">{c.fila.cliente}</span></td><td>{QUE[c.que]}</td>
                <td>{c.que === 'entra' ? '—' : c.que === 'sale' ? monto(Number(c.fila.total), c.fila.moneda) : c.detalle.map((d) => <span className="erp-secundario" key={d.campo}>{d.campo}: {d.antes}</span>)}</td>
                <td>{c.que === 'sale' ? '—' : c.que === 'entra' ? monto(Number(c.fila.total), c.fila.moneda) : c.detalle.map((d) => <span className="erp-secundario" key={d.campo}>{d.campo}: {d.ahora}</span>)}</td></tr>
            ))}</tbody>
          </table></div>
        </>
      )}
      {periodos.length > 0 && (
        <details className="erp-desplegable erp-reportado"><summary>Períodos reportados ({periodos.length})</summary>
          <ul className="erp-lista-simple">{periodos.map((p) => (
            <li key={p.desde + p.hasta}><Link href={`${ruta}?desde=${p.desde}&hasta=${p.hasta}`}>Del {fechaCorta(p.desde)} al {fechaCorta(p.hasta)}</Link>
              <span>Versión {p.version} {p.cambio ? <Chip tono="espera">Cambió</Chip> : <Chip tono="ok">Sin cambios</Chip>}</span></li>))}</ul>
        </details>)}
    </section>
  );
}
