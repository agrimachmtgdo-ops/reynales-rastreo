import type { OpcionesCompra } from '@/lib/controlDocumental';
import Condicional from '../Condicional';

/** Categoría de la compra y lo que pide cada una. Lo usan el registro y la ficha. Sin categoría rige la de su tipo: insumos o servicios. */
export default function CamposClasificacion({ opciones: o, valor: v = {} }: { opciones: OpcionesCompra; valor?: Record<string, string | number | boolean | null> }) {
  const lista = (nombre: string, filas: { id: string; nombre: string }[], campo: string, vacio: string) => (
    <select name={nombre} defaultValue={String(v[campo] ?? '')}><option value="">{vacio}</option>{filas.map((x) => <option key={x.id} value={x.id}>{x.nombre}</option>)}</select>
  );
  const opcional = <span className="erp-obligatorio">opcional</span>;
  return (
    <div className="erp-rejilla">
      <label className="erp-campo">Categoría<select name="categoria" defaultValue={String(v.categoria ?? '')}><option value="">Según el tipo</option>{o.categorias.map((c) => <option key={c.codigo} value={c.codigo}>{c.nombre}</option>)}</select></label>
      <label className="erp-campo">Centro de costo {opcional}{lista('centro_costo', o.centros, 'centro_costo_id', 'Sin definir')}</label>
      <div className="ancho">
        <Condicional campo="categoria" valores={['repuestos', 'mantenimiento']}>
          <div className="erp-rejilla">
            <label className="erp-campo">Equipo o maquinaria {opcional}{lista('equipo', o.equipos, 'equipo_id', 'Sin definir')}</label>
            <label className="erp-campo">Orden de mantenimiento {opcional}<input name="orden_mantenimiento" maxLength={60} defaultValue={String(v.orden_mantenimiento ?? '')} /></label>
          </div>
        </Condicional>
      </div>
      <label className="erp-casilla ancho"><input type="checkbox" name="urgente" value="si" defaultChecked={!!v.urgente} /> Compra urgente</label>
      <div className="ancho">
        <Condicional campo="urgente" valores={['si']}>
          <div className="erp-rejilla">
            <label className="erp-campo">Por qué es urgente<input name="urgente_motivo" required minLength={5} maxLength={300} defaultValue={String(v.urgente_motivo ?? '')} /></label>
            <label className="erp-campo">Quién regulariza los documentos {opcional}{lista('regulariza', o.usuarios, 'regulariza_id', 'Sin asignar')}</label>
          </div>
        </Condicional>
      </div>
    </div>
  );
}
