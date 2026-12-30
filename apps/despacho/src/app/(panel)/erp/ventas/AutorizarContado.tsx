import type { ContadoRechazado } from '@/lib/contadoImpago';
import BotonEnviar from '../Envio';
import { autorizarContado } from './acciones';

/** Gerencia autoriza cargar y sacar una venta al contado con el cobro rechazado: con motivo y respaldo, y solo por ese rechazo. */
export default function AutorizarContado({ venta, volver }: { venta: ContadoRechazado; volver: string }) {
  if (!venta.puede_autorizar) return null;
  return (
    <details className="erp-desplegable">
      <summary>Autorizar la carga y la salida</summary>
      <form action={autorizarContado} className="erp-rejilla">
        <input type="hidden" name="clase" value={venta.clase} /><input type="hidden" name="id" value={venta.id} /><input type="hidden" name="volver" value={volver} />
        <label className="erp-campo ancho">Motivo<textarea name="motivo" required minLength={10} maxLength={300} rows={2} placeholder="Por qué sale sin estar pagada" /></label>
        <label className="erp-campo ancho">Referencia o documento<input name="referencia" required minLength={3} maxLength={150} placeholder="Contrato, carta o correo que la respalda" /></label>
        <p className="ayuda ancho">Queda a su nombre. Vale para este rechazo: si se rechaza otro cobro, hace falta otra. No da por pagada la venta.</p>
        <BotonEnviar texto="Autorizar" className="boton boton-chico" />
      </form>
    </details>
  );
}
