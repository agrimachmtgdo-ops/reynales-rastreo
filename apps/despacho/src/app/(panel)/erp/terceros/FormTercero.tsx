import { ROLES_TERCERO } from '@/lib/erp';
import { guardarTercero } from '../acciones';

export interface DatosTercero {
  id?: string; nombre?: string | null; tipo_persona?: string | null; pais?: string | null; tipo_documento?: string | null;
  documento?: string | null; telefono?: string | null; correo?: string | null; direccion?: string | null; ciudad?: string | null;
  condicion_tributaria?: string | null; pago_medio?: string | null; pago_moneda?: string | null; roles?: string[];
}

/** Ficha del tercero: un solo registro para cliente, proveedor, transportista, cuadrilla o chofer. */
export default function FormTercero({ t, volver }: { t: DatosTercero; volver: string }) {
  return (
    <form action={guardarTercero} className="formulario-pedido">
      {t.id && <input type="hidden" name="id" value={t.id} />}
      <input type="hidden" name="volver" value={volver} />
      <fieldset>
        <legend>Datos</legend>
        <div className="rejilla">
          <label>Nombre o razón social<input name="nombre" required defaultValue={t.nombre ?? ''} maxLength={200} /></label>
          <label>Persona
            <select name="tipo_persona" defaultValue={t.tipo_persona ?? ''}>
              <option value="">—</option><option value="natural">Natural</option><option value="juridica">Jurídica</option>
            </select>
          </label>
          <label>Documento
            <select name="tipo_documento" defaultValue={t.tipo_documento ?? 'ci'}>
              <option value="ci">CI</option><option value="nit">NIT</option><option value="ruc">RUC</option><option value="otro">Otro (exterior)</option>
            </select>
          </label>
          <label>Número de NIT o CI (obligatorio)<input name="documento" required defaultValue={t.documento ?? ''} maxLength={40} /></label>
          <label>País (código)<input name="pais" defaultValue={t.pais ?? 'BO'} maxLength={2} /></label>
          <label>Teléfono o WhatsApp<input name="telefono" defaultValue={t.telefono ?? ''} maxLength={40} /></label>
          <label>Correo<input name="correo" type="email" defaultValue={t.correo ?? ''} maxLength={120} /></label>
          <label>Dirección<input name="direccion" defaultValue={t.direccion ?? ''} maxLength={200} /></label>
          <label>Ciudad<input name="ciudad" defaultValue={t.ciudad ?? ''} maxLength={80} /></label>
        </div>
      </fieldset>
      <fieldset>
        <legend>Papeles (puede tener varios)</legend>
        <div className="erp-checks">
          {Object.entries(ROLES_TERCERO).map(([k, v]) => (
            <label key={k}><input type="checkbox" name="roles" value={k} defaultChecked={t.roles?.includes(k)} /> {v}</label>
          ))}
        </div>
        <p className="ayuda">Los papeles que ya vienen de despacho (cliente, transportista, cuadrilla) se muestran siempre.</p>
      </fieldset>
      <fieldset>
        <legend>Pago y factura</legend>
        <div className="rejilla">
          <label>Factura
            <select name="condicion_tributaria" defaultValue={t.condicion_tributaria ?? ''}>
              <option value="">—</option><option value="con_factura">Con factura</option><option value="sin_factura">Sin factura</option>
              <option value="rau">Productor con RAU</option><option value="exterior">Del exterior</option>
            </select>
          </label>
          <label>Medio habitual
            <select name="pago_medio" defaultValue={t.pago_medio ?? ''}>
              <option value="">—</option><option value="transferencia">Transferencia</option><option value="cheque">Cheque</option>
              <option value="efectivo">Efectivo</option><option value="qr">QR</option><option value="deposito">Depósito</option>
            </select>
          </label>
          <label>Moneda habitual
            <select name="pago_moneda" defaultValue={t.pago_moneda ?? ''}>
              <option value="">—</option><option value="BOB">Bolivianos</option><option value="USD">Dólares</option>
            </select>
          </label>
        </div>
      </fieldset>
      <label className="erp-check-suelto"><input type="checkbox" name="confirmar" value="si" /> Es otra persona o empresa aunque el nombre se repita</label>
      <div><button className="boton">{t.id ? 'Guardar cambios' : 'Registrar tercero'}</button></div>
    </form>
  );
}
