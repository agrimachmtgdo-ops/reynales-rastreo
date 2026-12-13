'use client';
import { useActionState, useRef } from 'react';
import { useErrorCampo, type ResultadoFormulario as Resultado } from './errorCampo';

type Opcion = { id: string; nombre: string };

/** Fase 1 · A · Configuración del acopio (solo el administrador). Nada viene con valores inventados. */
export default function ConfiguracionAcopio({ accion, tipos, productos, valores, minimo }: {
  accion: (previo: Resultado | null, datos: FormData) => Promise<Resultado>;
  tipos: Opcion[]; productos: Opcion[];
  valores: { tipo_proveedor_id: string | null; producto_id: string | null; tara_saco_kg: number | null; siguiente_numero: number };
  minimo: number;
}) {
  const [estado, enviar, pendiente] = useActionState(accion, null);
  const formulario = useRef<HTMLFormElement>(null);
  useErrorCampo(formulario, estado);
  return (
    <form ref={formulario} action={enviar} className="rp-tarjeta rp-seccion">
      {estado && <div role={estado.ok ? 'status' : 'alert'} className={estado.ok ? 'mensaje-ok' : 'mensaje-error'}>{estado.mensaje}</div>}
      <label className="rp-campo rp-crece"><span>Tipo de proveedor de los productores</span>
        <select name="tipo_proveedor_id" defaultValue={valores.tipo_proveedor_id ?? ''}>
          <option value="">Sin elegir</option>
          {tipos.map((t) => <option key={t.id} value={t.id}>{t.nombre}</option>)}
        </select>
        <small className="rp-ayuda">Por ejemplo «Productor de maní». Créelo en Catálogos → Planta → Proveedores, en sus tipos (recepción de materia prima). Los productores cargados con la planilla reciben este tipo.</small></label>
      <label className="rp-campo rp-crece"><span>Producto que se acopia</span>
        <select name="producto_id" defaultValue={valores.producto_id ?? ''}>
          <option value="">Sin elegir</option>
          {productos.map((p) => <option key={p.id} value={p.id}>{p.nombre}</option>)}
        </select>
        <small className="rp-ayuda">Por ejemplo «Maní descascarado». Debe ser una materia prima activa en Catálogos → Productos.</small></label>
      <div className="rp-fila">
        <label className="rp-campo rp-corto"><span>Peso de un saco vacío (kg)</span>
          <input name="tara_saco_kg" inputMode="decimal" defaultValue={valores.tara_saco_kg == null ? '' : String(valores.tara_saco_kg).replace('.', ',')} placeholder="Ej. 0,15" />
          <small className="rp-ayuda">Se descuenta por cada saco (0 a 5 kg). En la boleta se puede cambiar.</small></label>
        <label className="rp-campo rp-corto"><span>Siguiente número de boleta</span>
          <input name="siguiente_numero" inputMode="numeric" defaultValue={String(valores.siguiente_numero)} />
          <small className="rp-ayuda">Para seguir el talonario de papel. No puede ser menor que {minimo.toLocaleString('es-BO')}.</small></label>
      </div>
      <button className="boton" disabled={pendiente}>{pendiente ? 'Guardando…' : 'Guardar configuración'}</button>
    </form>
  );
}
