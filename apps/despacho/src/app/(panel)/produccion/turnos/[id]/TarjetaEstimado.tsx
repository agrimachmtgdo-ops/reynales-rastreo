import { kgTexto } from '@/lib/turnos';
import { aditivosFuera, horasCortas, minutosTexto, type EstimadoTurno } from '@/lib/estimado';

const pct = (n: number) => `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 1 })} %`;
const factorTexto = (n: number) => Number(n).toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 });

/**
 * Turnos · E3a (diseño D3): producción estimada por horas de cada extrusora y materia prima por receta.
 * Solo informa: el stock todavía no se mueve con este cálculo (E3b).
 */
export default function TarjetaEstimado({ e }: { e: EstimadoTurno }) {
  const ext = e.extrusoras ?? [];
  const fuera = aditivosFuera(e);
  return (
    <div className="tarjeta he-tarjeta">
      <div className="bl-tabla-cabeza"><h2>Producción estimada por extrusoras</h2>
        <small>Producción continua: se estima con las horas de marcha de cada extrusora y se confirma al vaciar cada silo de producto. Solo informa; todavía no mueve el stock.</small></div>
      {ext.length === 0 ? (
        <p className="ayuda oro">La línea no tiene extrusoras con capacidad cargadas. Cárguelas en Catálogos → Planta → Equipos (capacidad en kg/h).</p>
      ) : (
        <div className="tabla-desplazable"><table className="tabla-catalogo tabla-tarjetas he-tabla">
          <thead><tr><th>Extrusora</th><th className="num">Turno</th><th className="num">Paradas</th><th className="num">En marcha</th>
            <th className="num">Estimado ({kgTexto(Number(ext[0]!.capacidad_kg_h))}/h × {factorTexto(Number(e.factor ?? 1))})</th></tr></thead>
          <tbody>
            {ext.map((x) => (
              <tr key={x.id}>
                <td><strong>{x.nombre}</strong>{ext.some((y) => Number(y.capacidad_kg_h) !== Number(ext[0]!.capacidad_kg_h)) ? <small>{kgTexto(Number(x.capacidad_kg_h))}/h</small> : null}</td>
                <td data-etiqueta="Turno" className="num">{horasCortas(x.turno_h)}</td>
                <td data-etiqueta="Paradas" className={`num ${Number(x.paradas_min) >= 60 ? 'rojo' : ''}`}>{Number(x.paradas_min) ? minutosTexto(x.paradas_min) : '—'}</td>
                <td data-etiqueta="En marcha" className="num"><strong>{horasCortas(x.marcha_h)}</strong></td>
                <td data-etiqueta="Estimado" className="num">{kgTexto(Number(x.kg))}</td>
              </tr>
            ))}
          </tbody>
        </table></div>
      )}
      <div className="he-total"><span>Producción estimada del turno</span><strong>{kgTexto(Number(e.total_kg ?? 0))}</strong></div>
      <p className="ayuda">Las horas salen del horario del turno menos las paradas de cada extrusora y las de toda la línea. {factorTexto(Number(e.factor ?? 1))} = factor de ajuste vigente (Catálogos → Planta → Líneas).</p>

      <h3 className="he-sub">Entradas del turno</h3>
      <div className="he-filas">
        <div><span>Mezcla de aditivos (pesada)</span><strong>{kgTexto(Number(e.aditivos_kg ?? 0))}</strong>
          <small className={fuera ? 'rojo' : undefined}>{e.aditivos_pct != null ? pct(e.aditivos_pct) : '—'}{e.aditivos_receta_pct != null ? ` · receta ${pct(e.aditivos_receta_pct)}${fuera ? ': revise el pesaje' : ' ✓'}` : ' · sin receta anotada'}</small></div>
        {e.materia_prima_kg != null ? (<>
          <div><span>HIS-EXT (primero)</span><strong>{kgTexto(Number(e.his_ext_kg ?? 0))}</strong>
            <small className="he-estimada">Estimada{Number(e.his_ext_kg) >= Number(e.his_ext_saldo_kg) && Number(e.materia_prima_kg) > 0 ? ' · agota el saldo de HIS-EXT' : ''}</small></div>
          <div><span>Soya (el resto)</span><strong>{kgTexto(Number(e.soya_kg ?? 0))}</strong><small className="he-estimada">Estimada</small></div>
        </>) : <p className="ayuda oro">Falta el rendimiento teórico del producto de la línea (Catálogos → Planta → Líneas): sin él no se calcula la materia prima.</p>}
      </div>
      {e.materia_prima_kg != null && (
        <p className="ayuda">Materia prima = ({kgTexto(Number(e.total_kg ?? 0))} − {kgTexto(Number(e.aditivos_kg ?? 0))}) ÷ {(Number(e.rendimiento_teorico_kg_t) / 1000).toLocaleString('es-BO', { maximumFractionDigits: 3 })} de rendimiento teórico = {kgTexto(Number(e.materia_prima_kg))}: primero HIS-EXT hasta su saldo de hoy ({kgTexto(Number(e.his_ext_saldo_kg ?? 0))}), luego soya.
          {Number(e.consumo_registrado_kg) > 0 ? ` En el turno se registraron además ${kgTexto(Number(e.consumo_registrado_kg))} de consumo a mano.` : ''}
          {Number(e.envasado_kg) > 0 ? ` Envasado del turno: ${kgTexto(Number(e.envasado_kg))}.` : ''}</p>
      )}
    </div>
  );
}
