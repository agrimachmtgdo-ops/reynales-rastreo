/** Lo que distingue a dos facturas con el mismo número. Todo es opcional: se llena si la factura lo trae. */
export default function CamposIdentidad({ sucursal, punto, autorizacion }: { sucursal?: number | null; punto?: number | null; autorizacion?: string | null }) {
  return (
    <>
      <label className="erp-campo">Sucursal (opcional)<input name="sucursal" inputMode="numeric" pattern="[0-9]{1,4}" title="Solo números" defaultValue={sucursal ?? ''} placeholder="0" /></label>
      <label className="erp-campo">Punto de venta (opcional)<input name="punto_venta" inputMode="numeric" pattern="[0-9]{1,4}" title="Solo números" defaultValue={punto ?? ''} placeholder="1" /></label>
      <label className="erp-campo ancho">Código de autorización (opcional)<input name="autorizacion" maxLength={100} pattern="[0-9A-Za-z\-]{6,}" title="Letras, números y guiones" defaultValue={autorizacion ?? ''} /></label>
    </>
  );
}
