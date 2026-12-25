import FormularioAccion from '@/componentes/FormularioAccion';
import { tipoDocumento } from '@/lib/gd/textos';
import { completarVigencia } from './acciones';
import CamposVigencia from './CamposVigencia';
import Dialogo from './Dialogo';

/** Completa, una sola vez, la vigencia de un certificado que se cargó sin fechas. */
export default function CompletarVigencia({ d, confirma, expediente, clase }: { d: { id: string; tipo: string; numero: string | null; vigente_desde: string | null; vigente_hasta: string | null }; confirma: boolean; expediente?: string; clase?: string }) {
  return (
    <Dialogo boton="Completar vigencia" titulo={`Vigencia: ${tipoDocumento(d.tipo)} ${d.numero ?? ''}`.trim()} clase={clase}>
      <p className="ayuda">Mientras no se sepa, el certificado no cubre ningún requisito.{confirma ? '' : ' Si el certificado no vence, lo confirma Contabilidad o Gerencia.'}</p>
      <FormularioAccion accion={completarVigencia} boton="Guardar vigencia">
        <input type="hidden" name="id" value={d.id} />{expediente ? <input type="hidden" name="expediente" value={expediente} /> : null}
        <div className="erp-rejilla tres"><CamposVigencia confirma={confirma} desde={d.vigente_desde} hasta={d.vigente_hasta} /></div>
      </FormularioAccion>
    </Dialogo>);
}
