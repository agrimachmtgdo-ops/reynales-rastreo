import Link from 'next/link';
import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { nombrePais, PAISES_FRECUENTES } from '@/lib/paises';
import { AREA, condicionFiscal, estadoVinculacion, tipoDocumento, TIPO_DOCUMENTO } from '@/lib/gd/textos';
import { Encabezado } from '../../(panel)/erp/Pestanas';
import { Chip } from '../../(panel)/erp/Controles';
import { asignarComercioExterior, guardarRegla, registrarEnsayo } from '../acciones';
import CampoFecha from '../../(panel)/erp/CampoFecha';
import { hoyLaPaz } from '@/lib/erp';
import Dialogo from '../Dialogo';
import { quienSoy } from '../datos';

export const dynamic = 'force-dynamic';
type Panel = {
  abiertos: number; nacionales: number; exportaciones: number; sin_clasificar: number; cerrados_mes: number; completos: number; con_faltantes: number; bloqueados: number; atrasados: number;
  faltan_por_documento: { tipo: string; area: string; n: number }[]; por_responsable: { nombre: string; n: number; vencidas: number }[]; condicion_fiscal: Record<string, number>; vinculacion: Record<string, number>;
  antiguos: { id: string; codigo: string; titulo: string; dias: number }[]; certificados: { id: string; tipo: string; numero: string | null; vigente_hasta: string; vencido: boolean }[]; respaldo: { listo: boolean; ensayado_en: string | null };
};
type Persona = { id: string; nombre: string; asignado: boolean };
type Regla = { id: string; mercado: string; pais: string | null; tipo: string; area: string; obligatorio: boolean; orden: number };

/** Panel de control de Gerencia y Contabilidad: cuánto hay en trabajo, qué lo detiene y en manos de quién está. */
export default async function PaginaPanel() {
  const yo = await quienSoy();
  if (!yo.ve_todo) redirect('/expedientes');
  const supabase = await crearClienteServidor();
  const [{ data, error }, { data: reglas }, { data: gente }] = await Promise.all([
    supabase.rpc('gd_panel'), supabase.from('gd_requisitos').select('id, mercado, pais, tipo, area, obligatorio, orden').is('expediente_id', null).eq('activo', true)
      .order('mercado', { ascending: false }).order('orden'), yo.aprueba ? supabase.rpc('gd_comercio_exterior') : Promise.resolve({ data: [] }),
  ]);
  if (error || !data) return <><AvisoLectura /><Encabezado titulo="Panel de control" /><p className="erp-aviso error" role="alert">{mensajeError(error, 'No se pudo leer el panel.')}</p></>;
  const p = data as Panel;
  const lista = (titulo: string, vacio: string, filas: React.ReactNode[]) => (
    <section className="erp-tarjeta erp-tarjeta-tabla"><div className="erp-tarjeta-cabeza"><h2>{titulo}</h2></div>{filas.length ? <ul className="gd-lista">{filas}</ul> : <p className="erp-vacio">{vacio}</p>}</section>);
  const cifra = (texto: string, n: number, nota: string, href: string, alerta = false) => <Link href={href} className={`erp-cifra${alerta && n ? ' alerta' : ''}`} style={{ textDecoration: 'none', color: 'inherit' }}><span>{texto}</span><strong>{n}</strong><small>{nota}</small></Link>;
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Panel de control" ayuda="Expedientes en trabajo, qué los detiene y a cargo de quién están." />
      {!p.respaldo.listo ? <p className="erp-aviso espera">No se guardan originales: falta un ensayo satisfactorio de restauración del respaldo.</p> : null}
      <section className="erp-cifras" aria-label="Resumen">
        {cifra('En trabajo', p.abiertos, `${p.nacionales} nacionales · ${p.exportaciones} exportaciones`, '/expedientes')}
        {cifra('Con documentos faltantes', p.con_faltantes, 'obligatorios sin cubrir', '/expedientes?alerta=faltan')}
        {cifra('Bloqueados', p.bloqueados, 'por una observación', '/expedientes?alerta=observados', true)}
        {cifra('Plazos vencidos', p.atrasados, 'documentos y observaciones', '/expedientes?alerta=atrasados', true)}
        {cifra('Por clasificar', p.sin_clasificar, 'sin operación definida', '/expedientes?mercado=pendiente')}
        {cifra('Cerrados este mes', p.cerrados_mes, `${p.completos} completos por cerrar`, '/expedientes?estado=cerrado')}
      </section>
      <div className="gd-dos">
        {lista('Documentos que más faltan', 'No falta ningún documento obligatorio.', p.faltan_por_documento.map((x) => <li key={x.tipo}><span className="gd-texto">{tipoDocumento(x.tipo)}<br /><small>{AREA[x.area]}</small></span><strong>{x.n}</strong></li>))}
        {lista('Observaciones por responsable', 'No hay observaciones abiertas.', p.por_responsable.map((x) => <li key={x.nombre}><span className="gd-texto">{x.nombre}</span>{x.vencidas ? <Chip tono="error">{x.vencidas} {x.vencidas === 1 ? 'vencida' : 'vencidas'}</Chip> : null}<strong>{x.n}</strong></li>))}
        {lista('Facturas ante el SIN y con Finanzas', 'No hay facturas en los expedientes en trabajo.', [
          ...Object.entries(p.condicion_fiscal).map(([k, n]) => <li key={k}><span className="gd-texto"><Chip tono={condicionFiscal(k).tono}>{condicionFiscal(k).texto}</Chip></span><strong>{n}</strong></li>),
          ...Object.entries(p.vinculacion).map(([k, n]) => <li key={`v${k}`}><span className="gd-texto"><Chip tono={estadoVinculacion(k).tono}>{estadoVinculacion(k).texto}</Chip></span><strong>{n}</strong></li>)])}
        {lista('Los más antiguos en trabajo', 'No hay expedientes en trabajo.', p.antiguos.map((x) => <li key={x.id}><span className="gd-texto"><Link href={`/expedientes/${x.id}`}>{x.codigo}</Link> {x.titulo}</span><small>{x.dias === 1 ? '1 día' : `${x.dias} días`}</small></li>))}
        {lista('Certificados por vencer', 'Ningún certificado de la empresa vence en 60 días.', p.certificados.map((x) => <li key={x.id}><span className="gd-texto">{tipoDocumento(x.tipo)} {x.numero}</span><Chip tono={x.vencido ? 'error' : 'espera'}>{x.vencido ? 'Venció' : 'Vence'} el {fechaBo(x.vigente_hasta)}</Chip></li>))}
      </div>
      <details className="gd-plegable"><summary>Documentos que pide cada operación</summary>
        <div>
          <p className="ayuda">Un cambio vale para los expedientes nuevos; los abiertos conservan lo que se les pidió.{yo.aprueba ? '' : ' Lo decide la Gerencia.'}</p>
          <div className="erp-tabla-envoltura"><table className="erp-tabla gd-tabla"><thead><tr><th>Operación</th><th>Documento</th><th>Le toca a</th><th>Se pide</th><th /></tr></thead>
            <tbody>{((reglas ?? []) as Regla[]).map((r) => (
              <tr key={r.id}><td>{r.mercado === 'nacional' ? 'Nacional' : r.pais ? `Exportación a ${nombrePais(r.pais)}` : 'Exportación'}</td><td>{tipoDocumento(r.tipo)}</td><td>{AREA[r.area]}</td><td>{r.obligatorio ? 'Obligatorio' : 'Si corresponde'}</td>
                <td>{yo.aprueba ? <Dialogo boton="Cambiar" titulo={tipoDocumento(r.tipo)}><FormularioAccion accion={guardarRegla} boton="Guardar"><CamposRegla r={r} /></FormularioAccion></Dialogo> : null}</td></tr>))}</tbody></table></div>
          {yo.aprueba ? <Dialogo boton="Pedir otro documento" titulo="Pedir otro documento"><FormularioAccion accion={guardarRegla} boton="Guardar"><CamposRegla /></FormularioAccion></Dialogo> : null}
        </div></details>
      {yo.aprueba ? (
        <details className="gd-plegable"><summary>Comercio Exterior y respaldo</summary><div className="gd-dos">
          <FormularioAccion accion={asignarComercioExterior} boton="Guardar">
            <p className="ayuda">Llevan Comercio Exterior: {(gente as Persona[] | null)?.filter((x) => x.asignado).map((x) => x.nombre).join(', ') || 'nadie todavía'}. Ven solo las exportaciones que abren o se les asignan.</p>
            <div className="erp-rejilla tres"><label className="erp-campo doble">Persona<select name="usuario" required defaultValue=""><option value="" disabled>Elija</option>{((gente ?? []) as Persona[]).map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}</select></label>
              <label className="erp-campo">Comercio Exterior<select name="asignado" defaultValue="si"><option value="si">Sí</option><option value="no">No</option></select></label></div>
          </FormularioAccion>
          <FormularioAccion accion={registrarEnsayo} boton="Registrar ensayo" confirmar={{ titulo: '¿El respaldo se restauró y se comparó archivo por archivo?', texto: 'Al registrarlo, el depósito empieza a recibir originales fiscales.', accion: 'Sí, registrar' }}>
            <p className="ayuda">{p.respaldo.ensayado_en ? `Último ensayo de restauración: ${fechaBo(p.respaldo.ensayado_en)}.` : 'Todavía no hay un ensayo de restauración.'}</p>
            <div className="erp-rejilla tres"><CampoFecha nombre="fecha" etiqueta="Fecha del ensayo" max={hoyLaPaz()} /><label className="erp-campo">Archivos restaurados<input name="archivos" inputMode="numeric" required maxLength={6} /></label><label className="erp-campo">Responsable<input name="responsable" required minLength={3} maxLength={120} /></label>
              <label className="erp-campo ancho">Evidencia<input name="evidencia" required minLength={10} maxLength={300} placeholder="Dónde quedó el informe y cómo se comparó" /></label></div>
          </FormularioAccion></div></details>) : null}
    </>
  );
}

function CamposRegla({ r }: { r?: Regla }) {
  const tipos = Object.keys(TIPO_DOCUMENTO).filter((t) => !['caipj', 'referencia_ministerial', 'plantilla', 'otro'].includes(t));
  return (
    <div className="erp-rejilla tres">
      {r ? <><input type="hidden" name="mercado" value={r.mercado} /><input type="hidden" name="pais" value={r.pais ?? ''} /><input type="hidden" name="tipo" value={r.tipo} /></> : <>
        <label className="erp-campo">Operación<select name="mercado" defaultValue="exportacion"><option value="exportacion">Exportación</option><option value="nacional">Nacional</option></select></label>
        <label className="erp-campo">Destino<select name="pais" defaultValue=""><option value="">Todos</option>{PAISES_FRECUENTES.filter((c) => c !== 'BO').map((c) => <option key={c} value={c}>{nombrePais(c)}</option>)}</select></label>
        <label className="erp-campo">Documento<select name="tipo" required defaultValue=""><option value="" disabled>Elija</option>{tipos.map((t) => <option key={t} value={t}>{tipoDocumento(t)}</option>)}</select></label></>}
      <label className="erp-campo">Le toca a<select name="area" defaultValue={r?.area ?? 'comercio_exterior'}>{Object.entries(AREA).map(([k, x]) => <option key={k} value={k}>{x}</option>)}</select></label>
      <label className="erp-campo">Se pide<select name="pide" defaultValue={r && !r.obligatorio ? 'opcional' : 'obligatorio'}><option value="obligatorio">Obligatorio</option><option value="opcional">Si corresponde</option><option value="no">Ya no se pide</option></select></label>
    </div>);
}
