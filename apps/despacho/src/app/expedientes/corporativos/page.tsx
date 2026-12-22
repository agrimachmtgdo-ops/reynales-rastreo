import { redirect } from 'next/navigation';
import AvisoLectura from '@/componentes/AvisoLectura';
import FormularioAccion from '@/componentes/FormularioAccion';
import { crearClienteServidor } from '@/lib/supabase/server';
import { mensajeError } from '@/lib/errores';
import { fechaBo } from '@/lib/fechas';
import { hoyLaPaz } from '@/lib/erp';
import { tipoDocumento, TIPOS_CORPORATIVOS, vigenciaDe } from '@/lib/gd/textos';
import { Encabezado } from '../../(panel)/erp/Pestanas';
import { Chip } from '../../(panel)/erp/Controles';
import { anularDocumento } from '../acciones';
import CargarArchivo from '../CargarArchivo';
import CompletarVigencia from '../CompletarVigencia';
import Dialogo from '../Dialogo';
import VerArchivo from '../VerArchivo';
import { quienSoy } from '../datos';

export const dynamic = 'force-dynamic';

/** Certificados y contratos de la empresa que se reutilizan en varios expedientes, con su vigencia. */
export default async function PaginaCorporativos() {
  const yo = await quienSoy();
  if (!yo.ve) redirect('/expedientes');
  const { data, error } = await (await crearClienteServidor()).from('gd_documentos').select('id, tipo, numero, emisor, vigencia, vigente_desde, vigente_hasta, creado_por, gd_versiones(id, numero, mime)')
    .eq('corporativo', true).eq('estado', 'activo').order('tipo').order('vigente_hasta', { ascending: false, nullsFirst: false });
  const hoy = hoyLaPaz(); const pronto = new Date(Date.parse(hoy) + 60 * 864e5).toISOString().slice(0, 10);
  return (
    <>
      <AvisoLectura />
      <Encabezado titulo="Certificados de la empresa" ayuda="Se cargan una vez y se usan en todos los expedientes que hagan falta.">
        <Dialogo boton="Cargar certificado" titulo="Certificado de la empresa" clase="boton"><CargarArchivo expediente={null} tipos={TIPOS_CORPORATIVOS} conVigencia confirma={yo.valida} recibe={yo.recibe_archivos} /></Dialogo>
      </Encabezado>
      {error ? <p className="erp-aviso error" role="alert">{mensajeError(error, 'No se pudieron leer los certificados.')}</p> : (
        <section className="erp-tarjeta erp-tarjeta-tabla">
          {!data?.length ? <p className="erp-vacio">Todavía no hay certificados de la empresa.</p> : (
            <div className="erp-tabla-envoltura"><table className="erp-tabla erp-tabla-ajusta gd-tabla">
              <thead><tr><th>Certificado</th><th>Vigencia</th><th>Versión</th><th /></tr></thead>
              <tbody>{data.map((d) => {
                const v = [...d.gd_versiones].sort((a, b) => b.numero - a.numero)[0]; const g = vigenciaDe(d, hoy, pronto); const titulo = `${tipoDocumento(d.tipo)} ${d.numero ?? ''}`.trim();
                return (
                  <tr key={d.id}>
                    <td><strong>{tipoDocumento(d.tipo)}</strong><span className="erp-secundario">{d.numero}</span></td>
                    <td><Chip tono={g.tono}>{g.texto}</Chip>{g.fecha ? ` ${g.fecha} el ${fechaBo((g.fecha === 'desde' ? d.vigente_desde : d.vigente_hasta)!)}` : ''}</td>
                    <td>{v ? v.numero : 'Sin archivo'}</td>
                    <td><span className="gd-fila-acciones">{v ? <VerArchivo version={v.id} mime={v.mime} titulo={titulo} /> : null}
                      {d.vigencia === 'desconocida' && (yo.ve_todo || d.creado_por === yo.id) ? <CompletarVigencia d={d} confirma={yo.valida} clase="boton boton-chico" /> : null}
                      <Dialogo boton={v ? 'Renovar archivo' : 'Cargar archivo'} titulo={titulo}><p className="ayuda">Los expedientes que ya lo usan conservan la versión anterior. Si cambia la vigencia, cargue un certificado nuevo.</p><CargarArchivo expediente={null} documento={d.id} hayVersion={!!v} recibe={yo.recibe_archivos} /></Dialogo>
                      {yo.ve_todo || d.creado_por === yo.id ? <Dialogo boton="Anular" titulo={`Anular ${titulo}`}><FormularioAccion accion={anularDocumento} boton="Anular"><input type="hidden" name="id" value={d.id} /><label className="erp-campo">Motivo<input name="motivo" required minLength={5} maxLength={300} /></label></FormularioAccion></Dialogo> : null}</span></td>
                  </tr>);
              })}</tbody>
            </table></div>)}
        </section>)}
    </>
  );
}
