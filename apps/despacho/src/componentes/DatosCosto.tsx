import { GRUPO_MERMA, type DatosCosto } from '@/lib/datosCosto';
import { kgTexto, kwh, presentacionTexto } from '@/lib/turnos';

const n1 = (n: number | null | undefined) => (n == null ? '—' : Number(n).toLocaleString('es-BO', { maximumFractionDigits: 2 }));

/**
 * Etapa 2: bloque de solo lectura «Datos para el costo» (turno o lote). Solo se muestra a administración y gerencia
 * (puede_ver_costo_planta en la base). Son datos de planta, sin precios.
 */
export default function DatosCostoBloque({ d, hrefCsv, nota }: { d: DatosCosto; hrefCsv: string; nota?: string }) {
  return (
    <div className="tarjeta no-imprimir" id="datos-costo">
      <div className="rp-cabecera-fila">
        <h2>Datos para el costo</h2>
        <a href={hrefCsv} className="boton secundario" download>Descargar CSV</a>
      </div>
      {nota && <p className="ayuda">{nota}</p>}
      <dl className="ficha-datos">
        <div><dt>Soya ingresada (consumo)</dt><dd>{kgTexto(d.consumo_kg)}</dd></div>
        <div><dt>Harina liberada</dt><dd>{kgTexto(d.lote ? d.lote.liberado_kg : d.liberado_kg)}{d.lote ? ` · lote ${d.lote.codigo}` : ''}</dd></div>
        <div><dt>Energía</dt><dd>{d.kwh == null ? 'Sin lecturas de apertura y cierre' : kwh(d.kwh)}</dd></div>
        <div><dt>Bolsas</dt><dd>{n1(d.lote ? d.lote.bolsas : d.bolsas)}</dd></div>
        <div><dt>Horas</dt><dd>{n1(d.horas_programadas)} h programadas · {n1(d.minutos_parada)} min de parada · {n1(d.horas_efectivas)} h efectivas</dd></div>
        <div><dt>Kg por hora efectiva</dt><dd>{d.kg_h_efectivo == null ? '—' : `${n1(d.kg_h_efectivo)} kg/h`}</dd></div>
        <div><dt>Rendimiento</dt><dd>{d.rendimiento_pct == null ? 'Sin consumo registrado' : `${n1(d.rendimiento_pct)} % (envasado ÷ consumo)`}</dd></div>
      </dl>
      <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas">
        <thead><tr><th>Detalle</th><th>Concepto</th><th>Cantidad</th></tr></thead>
        <tbody>
          {d.consumo.map((c, i) => (
            <tr key={`c${i}`}><td>Consumo</td><td data-etiqueta="Concepto">{c.silo ?? 'Sin silo'} · {c.material}</td><td data-etiqueta="Cantidad">{kgTexto(c.kg)}</td></tr>
          ))}
          {d.mermas.map((m, i) => (
            <tr key={`m${i}`}><td>Merma</td><td data-etiqueta="Concepto">{m.motivo ?? 'Sin motivo'} · {GRUPO_MERMA[m.grupo ?? ''] ?? m.grupo}</td><td data-etiqueta="Cantidad">{kgTexto(m.kg)}</td></tr>
          ))}
          {d.envasado.map((e, i) => (
            <tr key={`e${i}`}><td>Envasado</td><td data-etiqueta="Concepto">{e.producto} · {presentacionTexto(e.presentacion)}</td>
              <td data-etiqueta="Cantidad">{kgTexto(e.kg)}{e.bolsas ? ` · ${n1(e.bolsas)} bolsas` : ''}</td></tr>
          ))}
          {d.energia.map((e, i) => (
            <tr key={`k${i}`}><td>Energía</td><td data-etiqueta="Concepto">{e.equipo}</td>
              <td data-etiqueta="Cantidad">{e.incompletas ? 'Lecturas incompletas' : kwh(e.kwh)}</td></tr>
          ))}
          {d.mermas.length === 0 && <tr><td>Merma</td><td data-etiqueta="Concepto">Sin mermas registradas</td><td data-etiqueta="Cantidad">—</td></tr>}
        </tbody>
      </table></div>
    </div>
  );
}
