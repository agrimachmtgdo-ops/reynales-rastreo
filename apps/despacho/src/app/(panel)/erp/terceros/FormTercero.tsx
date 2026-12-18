import { ROLES_TERCERO } from '@/lib/erp';
import { guardarTercero } from '../acciones';
import { BotonesResumen, Fila, PaginaFormulario, Seccion } from '../Formulario';

export interface DatosTercero {
  id?: string; nombre?: string | null; tipo_persona?: string | null; pais?: string | null; tipo_documento?: string | null;
  documento?: string | null; telefono?: string | null; correo?: string | null; direccion?: string | null; ciudad?: string | null;
  condicion_tributaria?: string | null; pago_medio?: string | null; pago_moneda?: string | null; roles?: string[];
}

/**
 * Ficha del tercero: un solo registro para cliente, proveedor, transportista, cuadrilla o chofer.
 * Rediseño dic-2026: página de formulario con secciones numeradas y resumen a la derecha.
 */
export default function FormTercero({ t, volver, origen = 'Terceros', volverA = '/erp/terceros', titulo, ayuda, soloCliente = false }: {
  t: DatosTercero; volver: string; origen?: string; volverA?: string; titulo?: string; ayuda?: React.ReactNode;
  /** Comercial sin cargo de finanzas: solo marca o quita el papel «Cliente»; los demás papeles se conservan como están. */
  soloCliente?: boolean;
}) {
  const nuevo = !t.id;
  // Un cliente nuevo registrado por comercial nace con el papel «Cliente» marcado.
  const marcado = (k: string) => (t.roles?.includes(k) ?? false) || (nuevo && soloCliente && k === 'cliente');
  const bloqueado = (k: string) => soloCliente && k !== 'cliente';
  return (
    <PaginaFormulario volver={volverA} origen={origen} titulo={titulo ?? (nuevo ? 'Nuevo tercero' : t.nombre ?? 'Tercero')} action={guardarTercero}
      ayuda={ayuda}
      resumen={<>
        <h2>{nuevo ? 'Antes de registrar' : 'Ficha'}</h2>
        {nuevo
          ? <p className="erp-aviso espera">Busque primero en la lista de terceros: si ya existe, agréguele el papel que le falta en vez de registrarlo otra vez.</p>
          : <>
            <Fila k="NIT o CI" v={t.documento ?? 'Falta'} />
            <Fila k="Papeles" v={(t.roles ?? []).map((r) => ROLES_TERCERO[r] ?? r).join(', ') || '—'} />
          </>}
        <label className="erp-casilla"><input type="checkbox" name="confirmar" value="si" /> Es otra persona o empresa aunque el nombre se repita</label>
        <BotonesResumen texto={nuevo ? 'Registrar tercero' : 'Guardar cambios'} volver={volverA} />
      </>}>
      {t.id && <input type="hidden" name="id" value={t.id} />}
      <input type="hidden" name="volver" value={volver} />
      <Seccion n={1} titulo="Datos">
        <div className="erp-rejilla">
          <label className="erp-campo ancho">Nombre o razón social<input name="nombre" required defaultValue={t.nombre ?? ''} maxLength={200} /></label>
          <label className="erp-campo">Persona
            <select name="tipo_persona" defaultValue={t.tipo_persona ?? ''}>
              <option value="">—</option><option value="natural">Natural</option><option value="juridica">Jurídica</option>
            </select>
          </label>
          <label className="erp-campo">País (código)<input name="pais" defaultValue={t.pais ?? 'BO'} maxLength={2} /></label>
          <label className="erp-campo">Documento
            <select name="tipo_documento" defaultValue={t.tipo_documento ?? 'ci'}>
              <option value="ci">CI</option><option value="nit">NIT</option><option value="ruc">RUC</option><option value="otro">Otro (exterior)</option>
            </select>
          </label>
          <label className="erp-campo">Número de NIT o CI<input name="documento" required defaultValue={t.documento ?? ''} maxLength={40} /></label>
        </div>
        <div className="erp-campo">
          <span>Papeles <span className="erp-obligatorio">puede tener varios</span></span>
          <div className="erp-filtros">
            {Object.entries(ROLES_TERCERO).map(([k, v]) => (
              <label key={k} className="erp-casilla">
                <input type="checkbox" name={bloqueado(k) ? undefined : 'roles'} value={k} defaultChecked={marcado(k)} disabled={bloqueado(k)} /> {v}
                {/* Una casilla apagada no se envía: el papel que ya tiene se manda aparte para no borrarlo. */}
                {bloqueado(k) && marcado(k) && <input type="hidden" name="roles" value={k} />}
              </label>
            ))}
          </div>
          <small>{soloCliente
            ? 'Usted registra clientes. Los otros papeles (proveedor, transportista…) los asigna finanzas.'
            : 'Los papeles que ya vienen de despacho (cliente, transportista, cuadrilla) se muestran siempre.'}</small>
        </div>
      </Seccion>
      <Seccion n={2} titulo="Contacto">
        <div className="erp-rejilla">
          <label className="erp-campo">Teléfono o WhatsApp<input name="telefono" defaultValue={t.telefono ?? ''} maxLength={40} /></label>
          <label className="erp-campo">Correo<input name="correo" type="email" defaultValue={t.correo ?? ''} maxLength={120} /></label>
          <label className="erp-campo">Dirección<input name="direccion" defaultValue={t.direccion ?? ''} maxLength={200} /></label>
          <label className="erp-campo">Ciudad<input name="ciudad" defaultValue={t.ciudad ?? ''} maxLength={80} /></label>
        </div>
      </Seccion>
      <Seccion n={3} titulo="Pago y factura">
        <div className="erp-rejilla tres">
          <label className="erp-campo">Factura
            <select name="condicion_tributaria" defaultValue={t.condicion_tributaria ?? ''}>
              <option value="">—</option><option value="con_factura">Con factura</option><option value="sin_factura">Sin factura</option>
              <option value="rau">Productor con RAU</option><option value="exterior">Del exterior</option>
            </select>
          </label>
          <label className="erp-campo">Medio habitual
            <select name="pago_medio" defaultValue={t.pago_medio ?? ''}>
              <option value="">—</option><option value="transferencia">Transferencia</option><option value="cheque">Cheque</option>
              <option value="efectivo">Efectivo</option><option value="qr">QR</option><option value="deposito">Depósito</option>
            </select>
          </label>
          <label className="erp-campo">Moneda habitual
            <select name="pago_moneda" defaultValue={t.pago_moneda ?? ''}>
              <option value="">—</option><option value="BOB">Bolivianos</option><option value="USD">Dólares</option>
            </select>
          </label>
        </div>
      </Seccion>
    </PaginaFormulario>
  );
}
