import Link from 'next/link';
import FormularioAccion from '@/componentes/FormularioAccion';
import { fechaBo, fechaHoraBo } from '@/lib/fechas';
import { crearClienteServidor } from '@/lib/supabase/server';
import { nombrePais } from '@/lib/paises';
import { AREA, enCampo, estadoRequisito, kilos, porQue, tipoDocumento, textoVigencia, TIPOS_CARGA, TIPOS_CON_VIGENCIA, TIPOS_REGLA, VARIANTE, vigenciaDe, type Requisito } from '@/lib/gd/textos';
import { hoyLaPaz } from '@/lib/erp';
import { Chip } from '../../(panel)/erp/Controles';
import CampoFecha from '../../(panel)/erp/CampoFecha';
import { agregarRequisito, ajustarRequisito, anotarKilos, anularDocumento, desvincular, enlazar } from '../acciones';
import CompletarVigencia from '../CompletarVigencia';
import CargarArchivo from '../CargarArchivo';
import Dialogo from '../Dialogo';
import VerArchivo from '../VerArchivo';
import { versiones, type Contexto, type Documento, type Nombre } from './tipos';

/** Lista de lo que pide la operación, lo cargado y los certificados de la empresa que se usan aquí. */
export default async function Documentos({ c, nombre }: { c: Contexto; nombre: Nombre }) {
  const { yo, expediente: e, editable } = c;
  const hoy = hoyLaPaz();
  const certificados = c.enlaces.filter((v) => v.activo && v.tipo === 'documento_corporativo');
  const supabase = await crearClienteServidor();
  const [{ data: corporativos }, { data: usadas }] = await Promise.all([
    editable ? supabase.from('gd_documentos').select('id, tipo, numero, vigencia, vigente_desde, vigente_hasta, creado_por, gd_versiones(id)').eq('corporativo', true).eq('estado', 'activo').order('tipo') : Promise.resolve({ data: [] }),
    certificados.length ? supabase.from('gd_versiones').select('id, numero, mime, documento_id').in('id', certificados.map((x) => x.version_id!)) : Promise.resolve({ data: [] }),
  ]);
  const libres = (corporativos ?? []).filter((d) => d.gd_versiones.length && !certificados.some((x) => x.destino_id === d.id));
  const juzgado = c.requisitos.find((r) => TIPOS_CON_VIGENCIA.includes(r.tipo));
  /** El certificado sin vigencia que traba el requisito, si esta persona puede completarla. */
  const incompleto = (r: Requisito) => c.documentos.find((x) => x.id === r.documento_id) ?? (corporativos ?? []).find((x) => x.id === r.documento_id && (yo.ve_todo || x.creado_por === yo.id));
  const accion = (r: Requisito) => {
    if (r.tipo === 'factura_sin') return <Link className="boton secundario boton-chico erp-boton-link" href={`/expedientes/${e.id}?ver=facturas`}>Ir a facturas</Link>;
    if (r.tipo === 'reporte_sin') return yo.ve_todo ? (editable && r.estado !== 'cubierto' ? <Cargar c={c} tipos={['reporte_sin']} boton="Cargar consulta" /> : null) : r.estado === 'cubierto' ? null : <small>La registra Contabilidad</small>;
    const propio = c.documentos.find((d) => d.id === r.documento_id); const v = versiones(propio)[0];
    const cert = certificados.find((x) => x.destino_id === r.documento_id); const u = usadas?.find((x) => x.id === cert?.version_id);
    return (<>
      {propio && v ? <VerArchivo version={v.id} mime={v.mime} titulo={`${tipoDocumento(r.tipo)} ${propio.numero ?? ''}`} /> : u ? <VerArchivo version={u.id} mime={u.mime} titulo={`${tipoDocumento(r.tipo)} ${cert?.detalle ?? ''}`} /> : null}
      {editable && !v && !u && r.estado !== 'no_aplica' ? (propio ? <Dialogo boton="Cargar" titulo={tipoDocumento(r.tipo)} clase="boton boton-chico"><CargarArchivo expediente={e.id} documento={propio.id} recibe={yo.recibe_archivos} /></Dialogo> : <Cargar c={c} tipos={[r.tipo]} boton="Cargar" />) : null}
      {editable && r.estado === 'sin_vigencia' && incompleto(r) ? <CompletarVigencia d={incompleto(r)!} confirma={yo.valida} expediente={e.id} clase="boton boton-chico" /> : null}
      {editable && (r.estado === 'vencido' || r.estado === 'futuro') ? <Cargar c={c} tipos={[r.tipo]} boton="Cargar el que regía" /> : null}
    </>);
  };
  return (
    <>
      {!yo.recibe_archivos ? <p className="erp-aviso espera">El depósito todavía no recibe originales: falta el ensayo de restauración del respaldo.</p> : null}
      <section className="erp-tarjeta erp-tarjeta-tabla">
        <div className="erp-tarjeta-cabeza"><h2>Lo que pide esta operación</h2>{editable && c.requisitos.length ? <Pedir c={c} /> : null}</div>
        {c.requisitos.length === 0 ? <p className="erp-vacio">Defina si es una venta nacional o una exportación para saber qué documentos se piden.</p> : (
          <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
            <thead><tr><th>Documento</th><th>Estado</th><th>Le toca a</th><th>Vence</th><th /></tr></thead>
            <tbody>{c.requisitos.map((r) => {
              const s = estadoRequisito(r.estado); const pendiente = r.estado !== 'cubierto' && r.estado !== 'no_aplica';
              return (
                <tr key={r.id}>
                  <td><strong>{tipoDocumento(r.tipo)}</strong>{r.obligatorio || r.momento ? null : <span className="erp-secundario">Si corresponde</span>}{porQue(r, nombrePais).map((x) => <span key={x} className="erp-secundario">{x}</span>)}</td>
                  <td><Chip tono={!r.obligatorio && r.estado === 'falta' ? 'neutral' : s.tono}>{!r.obligatorio && r.estado === 'falta' ? 'Sin cargar' : s.texto}</Chip><span className="erp-secundario">{r.no_aplica ?? r.detalle}</span>{r.alerta ? <span className="erp-secundario gd-alerta">{r.alerta}</span> : null}</td>
                  <td>{r.responsable_id ? nombre(r.responsable_id) : AREA[r.area] ?? r.area}</td>
                  <td className={r.vence ? undefined : 'gd-solo-pc'}>{r.vence ? <span className={pendiente && r.vence < hoy ? 'erp-vencido' : undefined}>{fechaBo(r.vence)}</span> : '—'}</td>
                  <td><span className="gd-fila-acciones">{accion(r)}{editable ? <Ajustar r={r} c={c} /> : null}</span></td>
                </tr>);
            })}</tbody>
          </table></div>)}
        {juzgado ? <p className="gd-pie">{textoVigencia(juzgado.evaluado_por, fechaBo(juzgado.evaluado_desde), fechaBo(juzgado.evaluado), juzgado.fechas)}</p> : null}
      </section>
      <div className="gd-dos">
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Archivos del expediente</h2>{editable ? <Cargar c={c} tipos={TIPOS_CARGA} boton="Cargar otro documento" clase="boton secundario boton-chico" /> : null}</div>
          {c.documentos.length === 0 ? <p className="erp-vacio">Todavía no hay documentos cargados.</p> : <ul className="gd-lista">{c.documentos.map((d) => <FilaDocumento key={d.id} d={d} c={c} />)}</ul>}
        </section>
        <section className="erp-tarjeta erp-tarjeta-tabla">
          <div className="erp-tarjeta-cabeza"><h2>Certificados de la empresa</h2><Link href="/expedientes/corporativos">Ver todos</Link></div>
          {certificados.length ? <ul className="gd-lista">{certificados.map((x) => {
            const u = usadas?.find((y) => y.id === x.version_id);
            return (
              <li key={x.id}><span className="gd-texto"><strong>{tipoDocumento(x.texto)}</strong> {x.detalle}<br /><small>Usa la versión {u?.numero ?? '—'}, aunque después se renueve.</small></span>
                <span className="gd-fila-acciones">{u ? <VerArchivo version={u.id} mime={u.mime} titulo={`${tipoDocumento(x.texto)} ${x.detalle ?? ''}`} /> : null}
                  {editable ? <Dialogo boton="Quitar" titulo="Quitar el certificado de este expediente"><FormularioAccion accion={desvincular} boton="Quitar"><input type="hidden" name="id" value={x.id} /><input type="hidden" name="expediente" value={e.id} /><label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo> : null}</span></li>);
          })}</ul> : <p className="erp-vacio">Este expediente no usa certificados de la empresa.</p>}
          {editable && libres.length ? (
            <details className="gd-plegable"><summary>Usar un certificado de la empresa</summary>
              <FormularioAccion accion={enlazar} boton="Usar aquí"><input type="hidden" name="expediente" value={e.id} /><input type="hidden" name="tipo" value="documento_corporativo" />
                <label className="erp-campo">Certificado<select name="destino" required defaultValue=""><option value="" disabled>Elija</option>{libres.map((d) => <option key={d.id} value={d.id}>{tipoDocumento(d.tipo)} {d.numero ?? ''}{d.vigente_hasta ? ` · vence ${fechaBo(d.vigente_hasta)}` : d.vigencia === 'desconocida' ? ' · vigencia desconocida' : ''}</option>)}</select></label>
              </FormularioAccion></details>) : null}
        </section>
      </div>
    </>
  );
}

const Cargar = ({ c, tipos, boton, clase = 'boton boton-chico' }: { c: Contexto; tipos: string[]; boton: string; clase?: string }) => (
  <Dialogo boton={boton} titulo={tipos.length === 1 ? tipoDocumento(tipos[0]) : 'Cargar un documento'} clase={clase}><CargarArchivo expediente={c.expediente.id} tipos={tipos} confirma={c.yo.valida} recibe={c.yo.recibe_archivos} /></Dialogo>);

/** Pide un documento solo en este expediente, sin tocar las reglas. */
const Pedir = ({ c }: { c: Contexto }) => (
  <Dialogo boton="Pedir otro documento" titulo="Pedir otro documento en este expediente"><FormularioAccion accion={agregarRequisito} boton="Pedir"><input type="hidden" name="expediente" value={c.expediente.id} />
    <div className="erp-rejilla tres"><label className="erp-campo doble">Documento<select name="tipo" required defaultValue=""><option value="" disabled>Elija</option>{TIPOS_REGLA.filter((t) => !c.requisitos.some((r) => r.tipo === t && r.obligatorio)).map((t) => <option key={t} value={t}>{tipoDocumento(t)}</option>)}</select></label>
      <label className="erp-campo">Se pide<select name="pide" defaultValue="obligatorio"><option value="obligatorio">Obligatorio</option><option value="opcional">Si corresponde</option></select></label>
      <label className="erp-campo ancho">Por qué<input name="motivo" required minLength={5} maxLength={300} placeholder="Lo pidió la aduana para esta carga" /></label></div></FormularioAccion></Dialogo>);

function Ajustar({ r, c }: { r: Requisito; c: Contexto }) {
  const exceptua = r.obligatorio ? (['factura_sin', 'reporte_sin'].includes(r.tipo) ? c.yo.aprueba : c.yo.valida) : true;
  return (
    <Dialogo boton="Asignar" titulo={tipoDocumento(r.tipo)}>
      <FormularioAccion accion={ajustarRequisito} boton="Guardar">
        <input type="hidden" name="id" value={r.id} /><input type="hidden" name="expediente" value={c.expediente.id} />
        <input type="hidden" name="responsable_id_antes" value={r.responsable_id ?? ''} /><input type="hidden" name="vence_antes" value={r.vence ?? ''} /><input type="hidden" name="no_aplica_antes" value={r.no_aplica ?? ''} />
        <div className="erp-rejilla tres">
          <label className="erp-campo doble">A cargo de<select name="responsable_id" defaultValue={r.responsable_id ?? ''}><option value="">{AREA[r.area]}</option>{c.personas.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}</select></label>
          <CampoFecha nombre="vence" etiqueta="Vence" valor={r.vence} obligatorio={false} />
          {exceptua ? <label className="erp-campo ancho">No corresponde a esta operación porque<input name="no_aplica" maxLength={300} defaultValue={r.no_aplica ?? ''} placeholder="Déjelo vacío si se pide" /></label>
            : <p className="erp-campo ancho">Quitar este documento obligatorio le corresponde a {['factura_sin', 'reporte_sin'].includes(r.tipo) ? 'Gerencia' : 'Contabilidad o Gerencia'}.</p>}
        </div>
      </FormularioAccion>
    </Dialogo>);
}

function FilaDocumento({ d, c }: { d: Documento; c: Contexto }) {
  const vs = versiones(d); const v = vs[0]; const hoy = hoyLaPaz(); const vig = d.vigencia ? vigenciaDe(d, hoy, hoy) : null; const nombre = `${tipoDocumento(d.tipo)} ${d.numero ?? ''}`.trim();
  return (
    <li>
      <span className="gd-texto"><strong>{tipoDocumento(d.tipo)}</strong> {d.numero}{d.estado === 'anulado' ? <Chip tono="error">Anulado</Chip> : null}{d.reservado ? <Chip>Reservado</Chip> : null}
        <br /><small>{v ? `Versión ${v.numero} · ${VARIANTE[v.variante] ?? v.variante} · ${fechaHoraBo(v.subido_en)}` : 'Sin archivo'}{d.vigencia === 'con_vencimiento' ? ` · rige del ${fechaBo(d.vigente_desde!)} al ${fechaBo(d.vigente_hasta!)}` : vig ? ` · ${vig.texto.toLowerCase()}` : ''}</small></span>
      <span className="gd-fila-acciones">
        {v ? <VerArchivo version={v.id} mime={v.mime} titulo={nombre} /> : null}
        {vs.length > 1 ? <Dialogo boton={`Versiones (${vs.length})`} titulo={nombre}><ul className="gd-lista">{vs.map((x) => (
          <li key={x.id}><span className="gd-texto"><strong>Versión {x.numero}</strong> · {VARIANTE[x.variante] ?? x.variante}<br /><small>{fechaHoraBo(x.subido_en)}{x.motivo ? ` · ${x.motivo}` : ''}</small></span><a className="boton secundario boton-chico erp-boton-link" href={`/expedientes/archivo/${x.id}?descargar=1`}>Descargar</a></li>))}</ul></Dialogo> : null}
        {c.editable && d.estado === 'activo' && d.vigencia === 'desconocida' ? <CompletarVigencia d={d} confirma={c.yo.valida} expediente={c.expediente.id} /> : null}
        {c.editable && d.estado === 'activo' && d.tipo === 'lista_empaque' ? <Dialogo boton={d.kg_neto === null ? 'Anotar peso neto' : `Peso neto ${kilos(d.kg_neto)}`} titulo="Peso neto de la lista de empaque"><FormularioAccion accion={anotarKilos} boton="Guardar"><input type="hidden" name="id" value={d.id} /><input type="hidden" name="expediente" value={c.expediente.id} /><label className="erp-campo">Kilos netos<input name="kg" inputMode="decimal" maxLength={20} defaultValue={enCampo(d.kg_neto)} /><small>Se compara con lo facturado. No cambia nada más.</small></label></FormularioAccion></Dialogo> : null}
        {c.editable && d.estado === 'activo' ? <Dialogo boton={v ? 'Versión nueva' : 'Cargar'} titulo={nombre} clase={v ? undefined : 'boton boton-chico'}><CargarArchivo expediente={c.expediente.id} documento={d.id} hayVersion={!!v} recibe={c.yo.recibe_archivos} /></Dialogo> : null}
        {c.editable && d.estado === 'activo' && (c.yo.ve_todo || d.creado_por === c.yo.id) && d.tipo !== 'factura_sin' ? <Dialogo boton="Anular" titulo={`Anular ${nombre}`}><FormularioAccion accion={anularDocumento} boton="Anular"><input type="hidden" name="id" value={d.id} /><input type="hidden" name="expediente" value={c.expediente.id} /><label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo> : null}
      </span>
    </li>);
}
