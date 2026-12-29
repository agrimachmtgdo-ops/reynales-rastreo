import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import { crearClienteServidor } from '@/lib/supabase/server';
import { consultarPermisos } from '@/lib/permisosServidor';
import { fechaHoraBo } from '@/lib/fechas';
import { kgN } from '@/lib/lineaContinua';
import { detalleError } from '@/lib/errores';
import { NIVEL_CONTROL, estadoFisico, textoCobertura, type Confiabilidad } from '@/lib/confiabilidad';
import ConciliacionesConteo from '@/componentes/ConciliacionesConteo';
import { leerConciliaciones } from '@/lib/conciliacionesConteo';
import '../mezcla/mezcla.css';
import './confiabilidad.css';

export const dynamic = 'force-dynamic';
const k = (n: number | null | undefined) => (n == null ? '—' : Math.round(Number(n)).toLocaleString('es-BO'));
const s = (n: number | null | undefined) => (n == null ? '—' : Math.round(Number(n)) === 0 ? '0' : `${Number(n) > 0 ? '+' : '−'}${k(Math.abs(Number(n)))}`);

/** Panel gerencial: qué parte de lo que dice el ERP está comprobada en planta y qué falta revisar. Solo lectura. */
export default async function PaginaConfiabilidad() {
  const supabase = await crearClienteServidor();
  const { data: permisos } = await consultarPermisos(supabase);
  if (!permisos.veBalance) redirect('/produccion');
  const [{ data, error }, tardios] = await Promise.all([supabase.rpc('confiabilidad_planta'), leerConciliaciones(supabase)]);
  const provisionales = new Set(tardios.lista.filter((c) => c.estado === 'pendiente').map((c) => c.silo_id));
  const v = data as Confiabilidad | null;
  const cabecera = (
    <div className="rp-cabecera"><p className="rp-migas"><Link href="/produccion/tablero">Producción</Link> › <span>Confiabilidad</span></p><h1>Confiabilidad de producción e inventarios</h1>
      <p className="rp-bajada">Compara lo que dicen los libros con lo contado en planta. Un saldo que cuadra con sus movimientos no está comprobado hasta que alguien lo cuenta.</p></div>
  );
  if (error || !v) return <><AvisoLectura /><section className="rp-pagina mz cf">{cabecera}<div className="mensaje-error">{error?.code === 'PGRST202' ? 'Esta función todavía no está habilitada. Avise al administrador del sistema.' : detalleError(error)}</div></section></>;
  const dif = v.produccion.comprobada_kg == null ? null : Number(v.produccion.comprobada_kg) - Number(v.produccion.periodo_calculada_kg);
  const conCasos = v.controles.filter((c) => c.casos > 0), sinCasos = v.controles.filter((c) => c.casos === 0);
  return (<><AvisoLectura />
    <section className="rp-pagina mz cf">{cabecera}
      <dl className="cf-cifras">
        <div className="cf-principal"><dt>Existencias comprobadas</dt><dd>{textoCobertura(v.cobertura)}<small>{kgN(v.cobertura.verificado_kg, 0)} contados en 7 días, de {kgN(v.cobertura.teorico_kg, 0)} en libros</small></dd></div>
        <div><dt>Producción de harina estimada</dt><dd>{k(v.produccion.sin_comprobar_kg)} kg<small>calculada con horas, de {kgN(v.produccion.calculada_kg, 0)} en total</small></dd></div>
        <div><dt>Producción de harina comprobada</dt><dd>{v.produccion.comprobada_kg == null ? 'Ninguna' : `${k(v.produccion.comprobada_kg)} kg`}<small>{dif == null ? 'Exige contar el silo antes y después, y pesar los sacos' : `${s(dif)} kg frente a lo calculado en el mismo período`}</small></dd></div>
        <div><dt>Casos por revisar</dt><dd>{v.cobertura.pendientes.toLocaleString('es-BO')}<small>en {conCasos.length} de {v.controles.length} controles</small></dd></div>
      </dl>

      <section className="mz-tarjeta"><div className="mz-cabeza"><h2>Existencias: libros y conteo</h2><Link className="boton" href="/produccion/confiabilidad/conteo">Conteo físico</Link></div>
        <div className="mz-tabla"><table>
          <thead><tr><th>Ubicación</th><th className="num">En libros hoy</th><th style={{ minWidth: 170 }}>Último control físico</th><th className="num">Contado</th><th className="num">En libros al contar</th><th className="num">Diferencia</th></tr></thead>
          <tbody>
            {v.silos.map((x) => { const e = estadoFisico(x); return (
              <tr key={x.silo_id}><td><strong>{x.silo}</strong><small>{x.producto ?? 'Sin producto'}</small></td>
                <td className="num"><strong>{k(x.teorico_kg)}</strong>{provisionales.has(x.silo_id) ? <small><span className="mz-sello oro">Provisional</span></small> : null}{x.exceso_kg ? <small><span className="mz-sello rojo">{s(x.exceso_kg)} sobre su capacidad</span></small> : x.capacidad_kg ? <small>Caben {k(x.capacidad_kg)}</small> : null}</td>
                <td><span className={`mz-sello ${e.clase}`}>{e.texto}</span>{x.contado_en ? <small>{fechaHoraBo(x.contado_en)}</small> : null}</td>
                <td className="num">{k(x.fisico_kg)}</td><td className="num">{k(x.libros_kg)}</td><td className="num">{s(x.diferencia_kg)}{x.diferencia_pct != null ? <small>{Number(x.diferencia_pct).toLocaleString('es-BO')} %</small> : null}</td></tr>); })}
            <tr><td><strong>Sacos y big bags</strong><small>{v.sacos.lotes} lotes con saldo</small></td><td className="num"><strong>{k(v.sacos.teorico_kg)}</strong><small>{k(v.sacos.unidades)} unidades</small></td>
              <td><span className={`mz-sello ${v.sacos.lotes_contados === 0 ? 'rojo' : v.sacos.lotes_contados < v.sacos.lotes ? 'oro' : 'verde'}`}>{v.sacos.lotes_contados === 0 ? 'Nunca se contó' : `${v.sacos.lotes_contados} de ${v.sacos.lotes} lotes contados`}</span>{v.sacos.contado_en ? <small>{fechaHoraBo(v.sacos.contado_en)}</small> : null}</td>
              <td className="num">{k(v.sacos.fisico_kg)}</td><td className="num">—</td><td className="num">{s(v.sacos.diferencia_kg)}</td></tr>
          </tbody>
        </table></div>
        <p className="mz-gris">Cifras en kilogramos. La diferencia queda por investigar: no es merma ni cambia el saldo.</p>
      </section>

      <ConciliacionesConteo {...tardios} />

      <section className="mz-tarjeta"><h2>Controles</h2>
        <p className="mz-gris">Toque un control para ver sus casos. El nivel es el propuesto; ninguno se enciende desde aquí.</p>
        <div>{conCasos.map((c) => (
          <details key={c.clave} className="cf-control" id={c.clave}>
            <summary><h3>{c.nombre}</h3><span className={`mz-sello ${NIVEL_CONTROL[c.nivel].clase}`}>{NIVEL_CONTROL[c.nivel].texto}</span><span className="cf-casos">{c.casos} {c.casos === 1 ? 'caso' : 'casos'}</span>
              <small>Hoy {c.hoy}.{c.kg ? ` ${kgN(c.kg, 0)} en sus casos.` : ''}</small></summary>
            <p className="mz-gris"><strong>Si se activa:</strong> {c.efecto}</p>
            <div className="mz-tabla"><table><thead><tr><th>Registro</th><th>Qué pasa</th><th className="num">Kilogramos</th><th>Desde</th></tr></thead>
              <tbody>{c.detalle.map((d, i) => <tr key={`${d.referencia}-${i}`}><td><Link href={d.enlace}>{d.referencia}</Link></td><td>{d.detalle}</td><td className="num">{k(d.kg)}</td><td>{d.desde ? fechaHoraBo(d.desde) : '—'}</td></tr>)}</tbody></table></div>
          </details>))}</div>
        {sinCasos.length > 0 && <p className="mz-gris"><strong>Sin casos ahora:</strong> {sinCasos.map((c) => c.nombre).join(', ')}.</p>}
      </section>
      <p className="mz-gris">Calculado el {fechaHoraBo(v.corte)}. Los horómetros en prueba no intervienen.</p>
    </section></>);
}
