import FormularioAccion from './FormularioAccion';
import { resolverConciliacionConteo } from './accionesConciliacionConteo';
import { fechaHoraBo } from '@/lib/fechas';
import { ESTADO_CONCILIACION, TIPO_CONTEO_AJUSTADO, avisoTardio, horaEfectiva, porQueNoResuelve, type ConciliacionConteo, type TardioPosible } from '@/lib/conciliacionesConteo';
import '@/app/(panel)/produccion/mezcla/mezcla.css';

const k = (n: number) => Math.round(Math.abs(Number(n))).toLocaleString('es-BO');
const s = (n: number) => (Math.round(Number(n)) === 0 ? '0' : `${Number(n) > 0 ? '+' : '−'}${k(n)}`);
const nombre = (c: ConciliacionConteo) => `${c.ubicacion ?? 'Sin ubicación'} · ${c.detalle}`;

function Tabla({ lista }: { lista: ConciliacionConteo[] }) {
  return (
    <div className="mz-tabla"><table>
      <thead><tr><th>Ubicación</th><th style={{ minWidth: 100 }}>Hora efectiva</th><th style={{ minWidth: 100 }}>Hora de registro</th><th style={{ minWidth: 100 }}>Hora de corte</th><th className="num">Registrado</th><th className="num">Antes del corte</th><th className="num">Ajuste original</th><th className="num">Tardío acumulado</th><th>Estado</th></tr></thead>
      <tbody>{lista.map((c) => { const e = ESTADO_CONCILIACION[c.estado]; return (
        <tr key={c.id}>
          <td style={{ minWidth: 110 }}><strong>{c.ubicacion ?? '—'}</strong><small>{c.detalle}</small></td>
          <td>{horaEfectiva(c)}</td>
          <td>{fechaHoraBo(c.registrado_en)}{c.registrado_por ? <small>{c.registrado_por}</small> : null}</td>
          <td>{fechaHoraBo(c.corte)}<small>{TIPO_CONTEO_AJUSTADO[c.tipo_conteo] ?? c.tipo_conteo}</small></td>
          <td className="num">{s(c.movido_kg)}</td><td className="num">{s(c.al_corte_kg)}</td>
          <td className="num">{s(c.ajuste_original_kg ?? c.ajuste_kg)}<small>Contado {k(c.contado_kg)}</small></td>
          <td className="num">{c.acumulado_kg == null ? '—' : s(c.acumulado_kg)}{c.acumulado_kg != null && c.supera_ajuste ? <small>Supera el ajuste</small> : null}{c.sentido_contrario ? <small>Sentido contrario</small> : null}</td>
          <td style={{ minWidth: 130 }}><span className={`mz-sello ${e?.clase ?? ''}`}>{e?.texto ?? c.estado}</span>
            {c.resuelto_en ? <small>{fechaHoraBo(c.resuelto_en)}{c.resuelto_por ? ` · ${c.resuelto_por}` : ''}</small> : null}{c.motivo ? <small>{c.motivo}</small> : null}</td>
        </tr>); })}</tbody>
    </table></div>
  );
}

/** Registros tardíos frente a un conteo ya ajustado: el saldo es provisional hasta que una persona autorizada los resuelve. */
export default function ConciliacionesConteo({ lista, posibles }: { lista: ConciliacionConteo[]; posibles: TardioPosible[] }) {
  const pendientes = lista.filter((c) => c.estado === 'pendiente'), resueltas = lista.filter((c) => c.estado !== 'pendiente').slice(0, 20);
  if (!pendientes.length && !resueltas.length && !posibles.length) return null;
  return (
    <div className="mz"><section className="mz-tarjeta" id="registros-tardios" aria-labelledby="registros-tardios-t">
      <div className="mz-cabeza"><h2 id="registros-tardios-t">Registros tardíos y conteos ajustados</h2>{pendientes.length > 0 && <span className="mz-sello oro">{pendientes.length} por resolver</span>}</div>
      {pendientes.length > 0 ? <>
        <p className="mz-gris">Ocurrieron antes de la hora de corte y se guardaron después de confirmar el conteo. Para no descontarlos dos veces, el saldo se mantiene como lo dejó el conteo y es provisional. El conteo, su ajuste (si lo hubo) y el registro no se modifican. Cifras en kilogramos.</p>
        <Tabla lista={pendientes} />
        <div>{pendientes.map((c) => { const no = porQueNoResuelve(c), aviso = avisoTardio(c), exige = aviso !== null && c.acumulado_kg != null; return (
          <details key={c.id}>
            <summary>{no ? 'Ver' : 'Resolver'} {nombre(c)}</summary>
            {aviso && <p className="mensaje-aviso">{aviso}</p>}
            {Math.abs(Number(c.sin_aplicar_kg)) >= 0.05 && <p className="mensaje-aviso">Faltan aplicar {k(c.sin_aplicar_kg)} kg porque los lotes ya no tienen saldo. Pida recontar.</p>}
            <div className="mz-tabla"><table><thead><tr><th>Lote</th><th className="num">Registro tardío</th><th className="num">Corrección provisional</th></tr></thead>
              <tbody>{c.lotes.map((l) => <tr key={l.lote}><td>{l.lote}</td><td className="num">{s(l.tardio_kg)}</td><td className="num">{s(l.provisional_kg)}</td></tr>)}</tbody></table></div>
            {no ? <p className="mz-gris">{no}</p> : <>
              <FormularioAccion accion={resolverConciliacionConteo.bind(null, c.id, 'compensar', exige)} boton="El conteo ya lo incluía" claseBoton="boton" clase="mz-form"
                confirmar={{ titulo: '¿El conteo ya lo incluía?', texto: `${c.ubicacion ?? 'La ubicación'} conserva su saldo actual, que deja de ser provisional.`, accion: 'Sí, ya lo incluía' }}>
                {exige ? <label className="ancho">Por qué se compensa *<input name="motivo" required minLength={10} maxLength={300} /></label>
                  : <label className="ancho">Nota (opcional)<input name="motivo" maxLength={300} /></label>}
              </FormularioAccion>
              <FormularioAccion accion={resolverConciliacionConteo.bind(null, c.id, 'no_incluido', true)} boton="El conteo no lo incluía" claseBoton="boton secundario" clase="mz-form"
                confirmar={{ titulo: '¿El conteo no lo incluía?', texto: `Se retira la corrección provisional de ${s(c.provisional_kg)} kg y el saldo de ${c.ubicacion ?? 'la ubicación'} cambia.`, accion: 'Sí, no lo incluía' }}>
                <label className="ancho">Cómo se comprobó *<input name="motivo" required minLength={10} maxLength={300} /></label>
              </FormularioAccion>
            </>}
          </details>); })}</div>
      </> : <p className="mz-gris">No hay registros tardíos por resolver.</p>}
      {resueltas.length > 0 && <details><summary>Resueltos ({resueltas.length})</summary><Tabla lista={resueltas} /></details>}
      {posibles.length > 0 && <details><summary>Ajustes anteriores por revisar ({posibles.length})</summary>
        <p className="mz-gris">Ajustes aprobados antes de este control con registros guardados después. Es solo una lista calculada de los últimos 90 días: no cambia ningún saldo. Si la diferencia persiste, cuente de nuevo.</p>
        <div className="mz-tabla"><table><thead><tr><th>Ubicación</th><th style={{ minWidth: 130 }}>Hora de corte</th><th style={{ minWidth: 130 }}>Ajuste aplicado</th><th style={{ minWidth: 130 }}>Último registro</th><th className="num">Ajuste</th><th className="num">Tardío antes del corte</th></tr></thead>
          <tbody>{posibles.map((p) => <tr key={`${p.ubicacion}-${p.tipo_conteo}-${p.corte}-${p.aplicado_en}`}><td><strong>{p.ubicacion}</strong><small>{TIPO_CONTEO_AJUSTADO[p.tipo_conteo] ?? p.tipo_conteo}</small></td><td>{fechaHoraBo(p.corte)}</td><td>{fechaHoraBo(p.aplicado_en)}</td><td>{fechaHoraBo(p.ultimo_en)}</td><td className="num">{s(p.ajuste_kg)}</td><td className="num">{s(p.tardio_kg)}<small>{p.registros} {Number(p.registros) === 1 ? 'registro' : 'registros'}</small></td></tr>)}</tbody></table></div>
      </details>}
    </section></div>
  );
}
