import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { hoyLaPaz } from '@/lib/erp';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { Chip } from '../../../(panel)/erp/Controles';
import { Encabezado } from '../../../(panel)/erp/Pestanas';
import { conciliarExistencia, registrarExistencia } from '../../acciones';
import Dialogo from '../../Dialogo';
import { quienSoy } from '../../datos';
import Movimientos from './Movimientos';

export const dynamic = 'force-dynamic';
interface Existencia { id: string; codigo: string; unidad_id: string; gestion: number; declarada_tm: number | null; declarada_fecha: string | null; declarada_respaldo: string | null; fisica_tm: number | null; fisica_fecha: string | null; contado_por: string | null; fisica_respaldo: string | null; movimientos: { fecha: string; concepto: string; tm: number; respaldo: string }[]; conciliada_tm: number | null; explicacion: string | null; estado: 'declarada' | 'verificada' | 'diferencia' | 'conciliada' }
const ESTADO = { declarada: ['Existencia declarada', 'espera'], verificada: ['Existencia física verificada', 'espera'], diferencia: ['Diferencia pendiente', 'error'], conciliada: ['Saldo conciliado', 'ok'] } as const; const NOMBRES: [string, string][] = [['GRANO', 'Soya en grano'], ['CAIPJ-HIS', 'Harina integral de soya'], ['CAIPJ-ACS', 'Aceite de soya'], ['CAIPJ-EXP', 'Expeller de soya']];
const tm = (n: number | null) => (n === null ? '—' : `${Number(n).toLocaleString('es-BO', { maximumFractionDigits: 3 })} TM`);

/** CAIPJ-03. Con qué saldo abre cada gestión. Un saldo declarado no pasa solo: lo abre el conteo, conciliado al 31 de diciembre. */
export default async function PaginaExistencias({ searchParams }: { searchParams: Promise<{ gestion?: string }> }) {
  const [q, yo] = await Promise.all([searchParams, quienSoy()]); if (!yo.ve_todo) redirect('/expedientes'); const hoy = hoyLaPaz(); const actual = Number(hoy.slice(0, 4)); const pedida = Number(q.gestion); const gestion = pedida >= 2021 && pedida <= actual + 1 ? pedida : Number(hoy.slice(5, 7)) >= 11 ? actual + 1 : actual;
  const s = await crearClienteServidor(); const { data, error } = await s.from('caipj_existencias').select('*').eq('gestion', gestion).order('codigo'); const xs = (data ?? []) as Existencia[]; const cierre = `${gestion - 1}-12-31`;
  const campos = (que: 'declarado' | 'conteo') => <div className="erp-rejilla"><input type="hidden" name="que" value={que} /><input type="hidden" name="gestion" value={gestion} />
    <label className="erp-campo doble">Producto<select name="codigo">{NOMBRES.map(([c, n]) => <option key={c} value={c}>{n}</option>)}</select></label><label className="erp-campo doble">Planta<select name="unidad_id">{yo.plantas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
    <label className="erp-campo">Toneladas<input name="tm" required inputMode="decimal" maxLength={15} /></label><label className="erp-campo">{que === 'conteo' ? 'Fecha del conteo' : 'Fecha del saldo'}<input type="date" name="fecha" required max={hoy < cierre ? hoy : cierre} /></label>
    {que === 'conteo' ? <label className="erp-campo doble">Quién contó<input name="contado_por" required minLength={3} maxLength={200} /></label> : null}<label className="erp-campo ancho">{que === 'conteo' ? 'Planilla o acta del conteo' : 'De qué informe sale'}<input name="respaldo" required minLength={5} maxLength={300} /></label></div>;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo={`Existencias para abrir ${gestion}`} ayuda="La gestión abre con el conteo físico, conciliado al 31 de diciembre. Un saldo histórico no pasa solo." />
      <p><Link href="/expedientes/caipj">Volver a la clasificación</Link> · {gestion > actual ? <Link href={`/expedientes/caipj/existencias?gestion=${actual}`}>Ver {actual}</Link> : <Link href={`/expedientes/caipj/existencias?gestion=${actual + 1}`}>Ver {actual + 1}</Link>}</p>
      {error ? <p className="erp-aviso error" role="alert">{mensajeError(error)}</p> : null}
      <span className="gd-fila-acciones"><Dialogo boton="Registrar un conteo físico" titulo="Conteo físico" clase="boton"><FormularioAccion accion={registrarExistencia} boton="Guardar el conteo">{campos('conteo')}</FormularioAccion></Dialogo><Dialogo boton="Anotar un saldo declarado" titulo="Saldo declarado" clase="boton secundario"><FormularioAccion accion={registrarExistencia} boton="Guardar"><p>Queda como antecedente, para compararlo con el conteo.</p>{campos('declarado')}</FormularioAccion></Dialogo></span>
      <section className="erp-tarjeta erp-tarjeta-tabla">{xs.length === 0 ? <p className="erp-vacio">Todavía no hay ningún saldo. {gestion} no tiene existencias iniciales.</p> : <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla"><thead><tr><th>Producto</th><th className="num">Declarado</th><th className="num">Contado</th><th className="num">Movimientos</th><th className="num">Abre {gestion}</th><th /></tr></thead>
        <tbody>{xs.map((x) => { const [texto, tono] = ESTADO[x.estado]; const nombre = NOMBRES.find(([c]) => c === x.codigo)![1]; const mov = x.movimientos.reduce((t, m) => t + Number(m.tm), 0); return <tr key={x.id}><td><strong>{nombre}</strong><span className="erp-secundario">{yo.plantas.find((p) => p.id === x.unidad_id)?.nombre}</span></td>
          <td className="num" data-t="Declarado">{tm(x.declarada_tm)}<span className="erp-secundario">{x.declarada_fecha ? `${fechaBo(x.declarada_fecha)}. ${x.declarada_respaldo}` : ''}</span></td><td className="num" data-t="Contado">{tm(x.fisica_tm)}<span className="erp-secundario">{x.fisica_fecha ? `${fechaBo(x.fisica_fecha)}, ${x.contado_por}. ${x.fisica_respaldo}` : 'Falta contar'}</span></td>
          <td className="num" data-t="Movimientos">{x.estado === 'conciliada' ? tm(mov) : '—'}{x.movimientos.map((m, i) => <span key={i} className="erp-secundario">{fechaBo(m.fecha)}: {m.concepto}, {tm(m.tm)}. {m.respaldo}</span>)}</td><td className="num" data-t={`Abre ${gestion}`}>{x.conciliada_tm === null ? 'Sin saldo' : <strong>{tm(x.conciliada_tm)}</strong>}{x.explicacion ? <span className="erp-secundario">{x.explicacion}</span> : null}</td>
          <td><Chip tono={tono}>{texto}</Chip>{x.estado === 'diferencia' ? <span className="erp-secundario">{tm(x.fisica_tm! - x.declarada_tm!)} contra lo declarado</span> : null}{yo.aprueba && x.fisica_fecha && x.estado !== 'conciliada' ? hoy < cierre ? <span className="erp-secundario">Se concilia desde el {fechaBo(cierre)}</span> : <Dialogo boton="Conciliar" titulo={`Conciliar ${nombre.toLowerCase()}`}><FormularioAccion accion={conciliarExistencia} boton="Conciliar el saldo"><input type="hidden" name="id" value={x.id} /><Movimientos desde={x.fisica_fecha} hasta={cierre} /><label className="erp-campo ancho">{x.estado === 'diferencia' ? 'Por qué difiere de lo declarado' : 'Observación, si hace falta'}<input name="explicacion" required={x.estado === 'diferencia'} minLength={5} maxLength={600} /></label></FormularioAccion></Dialogo> : null}</td></tr>; })}</tbody></table></div>}
        <p className="gd-pie">Esto no mueve el inventario del ERP. Un saldo conciliado no se reescribe.</p></section>
    </>);
}
