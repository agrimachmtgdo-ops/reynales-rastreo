import FormularioCatalogo from '@/componentes/FormularioCatalogo';
import { Req } from '@/componentes/Obligatorio';
import { guardarPasoLimpieza, guardarSacosRetenidos } from './acciones';

export interface PasoLimpieza { id: string; orden: number; texto: string; activo: boolean }

/**
 * T2b · Catálogos → Planta → Líneas: pasos de la limpieza de alérgenos y sacos que van al lote retenido
 * (diseño «Turnos T2b - limpieza de alérgenos»). Solo producción o el administrador editan.
 */
export default function LimpiezaAlergenos({ pasos, lineas, edita }: {
  pasos: PasoLimpieza[]; lineas: { id: string; nombre: string; sacos_retenidos_alergeno?: number | null }[]; edita: boolean;
}) {
  return (
    <div className="bloque-linea-planta pl-limpieza-catalogo">
      <div className="cabecera-seccion"><h2>Limpieza de alérgenos</h2></div>
      <p className="ayuda">Al pasar de un producto con maní o sésamo a uno sin ese alérgeno, envasar se bloquea hasta registrar la limpieza con estos pasos.
        Cada limpieza guarda los pasos que tenía ese día.</p>
      <ol className="pl-pasos-limpieza">
        {pasos.map((p) => (
          <li key={p.id} className={p.activo ? undefined : 'inactivo'}>
            <span>{p.texto}{!p.activo && <small> · inactivo</small>}</span>
            {edita && (
              <details className="agregar">
                <summary>Editar</summary>
                <FormularioCatalogo accion={guardarPasoLimpieza.bind(null, p.id)} boton="Guardar paso">
                  <label>Paso <Req /><input name="texto" required maxLength={120} defaultValue={p.texto} /></label>
                  <label>Orden<input name="orden" inputMode="numeric" defaultValue={String(p.orden)} /></label>
                  <label className="casilla"><input type="checkbox" name="activo" defaultChecked={p.activo} /> Activo (se pide en la limpieza)</label>
                </FormularioCatalogo>
              </details>
            )}
          </li>
        ))}
        {pasos.length === 0 && <li className="ayuda">Sin pasos: agregue al menos uno.</li>}
      </ol>
      {edita && (
        <details className="agregar">
          <summary>+ Agregar paso</summary>
          <FormularioCatalogo accion={guardarPasoLimpieza.bind(null, null)} boton="Agregar paso">
            <label>Paso <Req /><input name="texto" required maxLength={120} placeholder="Ej. Revisar el detector de metales" /></label>
          </FormularioCatalogo>
        </details>
      )}
      <h3 className="pl-sacos-titulo">Sacos al lote retenido después de la limpieza</h3>
      <ul className="pl-sacos-lineas">
        {lineas.map((l) => (
          <li key={l.id}>
            <strong>{l.nombre}</strong><span>{l.sacos_retenidos_alergeno ?? 10} sacos</span>
            {edita && (
              <details className="agregar">
                <summary>Cambiar</summary>
                <FormularioCatalogo accion={guardarSacosRetenidos.bind(null, l.id)} boton="Guardar">
                  <label>Sacos retenidos <Req /><input name="sacos" inputMode="numeric" required defaultValue={String(l.sacos_retenidos_alergeno ?? 10)} />
                    <small className="ayuda-campo">De 0 a 200. Los primeros sacos (o el registro que los completa) van a un lote retenido hasta que Calidad lo libere en Lotes. 0 = sin lote retenido.</small></label>
                </FormularioCatalogo>
              </details>
            )}
          </li>
        ))}
      </ul>
    </div>
  );
}
