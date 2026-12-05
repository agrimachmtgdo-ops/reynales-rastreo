import FormularioAccion from '@/componentes/FormularioAccion';
import { cotizarProspecto } from './acciones';

/** «Cotizar»: crea el cliente con los datos del prospecto y abre la cotización nueva. */
export default function BotonCotizar({ id, chico = false, yaCliente = false }: { id: string; chico?: boolean; yaCliente?: boolean }) {
  return (
    <FormularioAccion
      accion={cotizarProspecto}
      boton={yaCliente ? 'Nueva cotización' : 'Cotizar'}
      claseBoton={chico ? 'boton boton-chico' : 'boton'}
      clase="pros-form-cotizar"
      confirmar={yaCliente ? undefined : 'Se creará el cliente con los datos y contactos de este prospecto (o se usará el que ya tiene ese NIT) y se abrirá una cotización nueva. ¿Continuar?'}
    >
      <input type="hidden" name="id" value={id} />
    </FormularioAccion>
  );
}
