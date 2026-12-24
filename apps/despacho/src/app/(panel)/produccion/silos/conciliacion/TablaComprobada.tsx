import { fechaHoraBo } from '@/lib/fechas';
import type { SiloComprobado } from '@/lib/origenProduccion';

const k = (n: number) => Math.round(Number(n)).toLocaleString('es-BO');
const s = (n: number) => (Math.round(Number(n)) === 0 ? '0' : `${Number(n) > 0 ? '+' : '−'}${k(Math.abs(Number(n)))}`);

/** Harina: lo calculado con horas de extrusora frente a lo comprobado con sacos y cierre o conteo del silo. */
export default function TablaComprobada({ filas }: { filas: SiloComprobado[] }) {
  if (!filas.length) return null;
  return (
    <section className="mz-tarjeta">
      <h2>Harina: producción calculada y comprobada</h2>
      <p className="mz-gris">Calculada: horas × capacidad × factor. Contada: sacos más lo que quedó en el silo, entre dos controles físicos. Solo pasa a comprobada si el silo se contó al inicio y al final y los sacos se pesaron. La diferencia queda por investigar; no es merma.</p>
      <div className="mz-tabla"><table>
        <thead><tr><th>Silo</th><th className="num">En libros</th><th className="num">Estimada</th><th className="num">Envasada sin comprobar</th><th style={{ minWidth: 170 }}>Último período contado</th><th className="num">Calculada</th><th className="num">Contada</th><th className="num">Diferencia</th></tr></thead>
        <tbody>{filas.map((f) => { const p = f.conciliado ?? f.comprobado; return (
          <tr key={f.silo_id}>
            <td><strong>{f.silo}</strong><small>{f.capacidad_kg ? `Capacidad ${k(f.capacidad_kg)} kg` : 'Sin capacidad anotada'}</small></td>
            <td className="num">{k(f.saldo_kg)}{f.exceso_kg ? <small><span className="mz-sello rojo">{s(f.exceso_kg)} de exceso</span></small> : null}</td>
            <td className="num">{k(f.sin_comprobar.calculada_kg)}</td>
            <td className="num">{k(f.sin_comprobar.envasada_kg)}<small>{f.ultimo_envasado ? `último ${fechaHoraBo(f.ultimo_envasado)}` : 'sin envasados'}</small></td>
            {p ? (<>
              <td><span className={`mz-sello ${f.comprobado ? 'verde' : 'oro'}`}>{f.comprobado ? 'Comprobada' : 'Sigue estimada'}</span>{!f.comprobado && p.falta ? <small>{p.falta}</small> : null}<small>{p.control === 'cierre' ? 'Cierre en cero' : 'Conteo'} del {fechaHoraBo(p.hasta)}, {p.desde ? `desde el ${fechaHoraBo(p.desde)}` : 'desde el primer llenado'}</small></td>
              <td className="num">{k(p.calculada_kg)}</td><td className="num"><strong>{k(p.comprobada_kg)}</strong></td><td className="num">{s(p.diferencia_kg)}</td>
            </>) : <td colSpan={4} className="mz-gris">Ningún cierre ni conteo: toda su producción es estimada.</td>}
          </tr>
        ); })}</tbody>
      </table></div>
      <p className="mz-gris">Cifras en kilogramos. Un envasado registrado tarde cuenta en la fecha en que se registró: anote los envasados antes del cierre o del conteo.</p>
    </section>
  );
}
