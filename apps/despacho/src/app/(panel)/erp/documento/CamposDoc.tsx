import { hoyLaPaz, num } from '@/lib/erp';
import { SIN_CODIGO, TIPOS_DOC, type DocProveedor } from '@/lib/recorridoCompras';
import type { Moneda } from '@/lib/erp';
import { Segmentado } from '../Formulario';
import CampoFecha from '../CampoFecha';

const MONEDAS = [['BOB', 'Bolivianos'], ['USD', 'Dólares']] as const;

/** F4 · Datos de un documento del proveedor: al registrarlo y al corregirlo. */
export default function CamposDoc({ d, moneda, children }: { d?: DocProveedor; moneda: Moneda; children?: React.ReactNode }) {
  return (
    <div className="erp-rejilla">
      <label className="erp-campo">Tipo<select name="tipo" defaultValue={d?.tipo ?? 'factura'}>{Object.entries(TIPOS_DOC).map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
      <label className="erp-campo">Número<input name="numero" required maxLength={40} defaultValue={d?.numero} /></label>
      <CampoFecha nombre="fecha" etiqueta="Fecha" max={hoyLaPaz()} valor={d?.fecha ?? null} />
      <Segmentado nombre="moneda" etiqueta="Moneda" opciones={MONEDAS} valor={d?.moneda ?? moneda} />
      <label className="erp-campo">Importe total del documento<input name="monto" required inputMode="decimal" defaultValue={d ? num(d.monto).toLocaleString('es-BO', { minimumFractionDigits: 2 }) : undefined} /></label>
      {children}
      <label className="erp-campo ancho">CUF de la factura<input name="cuf" maxLength={110} autoComplete="off" defaultValue={d?.cuf ?? undefined} /></label>
      <label className="erp-campo">Autorización, si no tiene CUF<input name="autorizacion" maxLength={100} pattern="[0-9A-Za-z\-]{6,}" title="Letras, números y guiones" defaultValue={d?.autorizacion ?? undefined} /></label>
      <label className="erp-campo">Factura sin ningún código<select name="sin_codigo" defaultValue={d?.sin_codigo ?? ''}><option value="">No corresponde</option>{Object.entries(SIN_CODIGO).map(([v, x]) => <option key={v} value={v}>{x}</option>)}</select></label>
      <label className="erp-campo doble">Nota (opcional)<input name="nota" maxLength={300} defaultValue={d?.nota ?? undefined} /></label>
    </div>
  );
}
