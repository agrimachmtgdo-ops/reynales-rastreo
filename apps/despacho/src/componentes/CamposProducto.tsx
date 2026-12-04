import { Req } from './Obligatorio';

/** Clase de material (control de producción): solo los terminados se ofrecen en pedidos. */
export const TIPOS_MATERIAL: [string, string][] = [
  ['terminado', 'Producto terminado (se vende)'], ['materia_prima', 'Materia prima (soya que entra)'],
  ['aditivo', 'Aditivo o insumo'], ['en_proceso', 'En proceso'], ['subproducto', 'Subproducto'], ['merma', 'Merma'],
];
export const ALERGENOS: [string, string][] = [['ninguno', 'Ninguno'], ['mani', 'Maní'], ['sesamo', 'Sésamo']];

/** Presentaciones habituales de Reynales; «Otra» permite escribir una distinta. */
export const PRESENTACIONES = ['Sacos de 50 kg', 'Sacos de 40 kg', 'Big bag de 1.200 kg', 'Granel'];
/** Valor del botón «Otra»: la acción toma entonces el texto de presentacion_otra. */
export const OTRA = '__otra';

type Fila = Record<string, unknown> & { id: string };
const v = (f: Fila | undefined, k: string) => (f?.[k] == null ? undefined : String(f[k]));
/** kg guardados → toneladas para el campo («145000» → «145»). */
const tDeKg = (kg: unknown) => (kg == null || kg === '' ? undefined : String(Number(kg) / 1000));

/** Campos del producto en dos secciones (Identificación; Presentación y aduana). Sirve para agregar y editar. */
export default function CamposProducto({ f, bases = [] }: { f?: Fila; bases?: { id: string; nombre: string }[] }) {
  const pres = v(f, 'presentacion');
  const otra = pres && !PRESENTACIONES.includes(pres) ? pres : undefined;
  const sufijo = f ? `-${f.id}` : '';
  return (
    <>
      <fieldset className="seccion-form" aria-labelledby={`sec-ident${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-ident${sufijo}`}>Identificación</legend>
          <p>Cómo aparece el producto en pedidos, misiones y reportes.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-2">
          <label><span className="etiqueta-campo">Nombre <Req /></span>
            <input name="nombre" required maxLength={120} placeholder="Ej. Harina Integral 50 kg" defaultValue={v(f, 'nombre')} aria-describedby={`ayuda-nombre${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-nombre${sufijo}`}>Si el producto se vende en varias presentaciones, registre una por cada una con su propio nombre.</span>
          </label>
          <label><span className="etiqueta-campo">Código interno</span>
            <input name="codigo" maxLength={30} placeholder="Ej. HI-50" autoComplete="off" defaultValue={v(f, 'codigo')} aria-describedby={`ayuda-codigo${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-codigo${sufijo}`}>Opcional: el código de la planta o de ventas. También sirve para importar pedidos desde Excel.</span>
          </label>
          <label className="campo-ancho"><span className="etiqueta-campo">Es variante de</span>
            <select name="producto_base_id" defaultValue={v(f, 'producto_base_id') ?? ''} aria-describedby={`ayuda-base${sufijo}`}>
              <option value="">— Ninguno: es un producto principal —</option>
              {bases.map((b) => <option key={b.id} value={b.id}>{b.nombre}</option>)}
            </select>
            <span className="ayuda-campo" id={`ayuda-base${sufijo}`}>Ej. «Soya en grano C-1» es variante de «Soya en grano»: sus lotes cuentan para los pedidos de Soya en grano en Lotes, en el plan de producción y al cargar en Almacén.</span>
          </label>
          <label><span className="etiqueta-campo">Tipo de material</span>
            <select name="tipo_material" defaultValue={v(f, 'tipo_material') ?? 'terminado'} aria-describedby={`ayuda-tipo${sufijo}`}>
              {TIPOS_MATERIAL.map(([c, n]) => <option key={c} value={c}>{n}</option>)}
            </select>
            <span className="ayuda-campo" id={`ayuda-tipo${sufijo}`}>Para el control de producción. Lo que se vende es «Producto terminado».</span>
          </label>
          <label><span className="etiqueta-campo">Contiene alérgeno</span>
            <select name="alergeno" defaultValue={v(f, 'alergeno') ?? 'ninguno'} aria-describedby={`ayuda-alergeno${sufijo}`}>
              {ALERGENOS.map(([c, n]) => <option key={c} value={c}>{n}</option>)}
            </select>
            <span className="ayuda-campo" id={`ayuda-alergeno${sufijo}`}>Un producto con maní o sésamo solo va a silos marcados para alérgenos.</span>
          </label>
        </div>
      </fieldset>
      <fieldset className="seccion-form" aria-labelledby={`sec-pres${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-pres${sufijo}`}>Presentación y aduana</legend>
          <p>Cómo se despacha y con qué partida se declara al exportar.</p>
        </div>
        <div className="seccion-campos">
          <div className="grupo-pastillas" role="radiogroup" aria-labelledby={`et-pres${sufijo}`}>
            <span className="etiqueta-campo" id={`et-pres${sufijo}`}>Presentación</span>
            <div className="pastillas">
              {PRESENTACIONES.map((p) => (
                <label key={p} className="pastilla">
                  <input type="radio" name="presentacion" value={p} defaultChecked={pres === p} /><span>{p}</span>
                </label>
              ))}
              <label className="pastilla">
                <input type="radio" name="presentacion" value={OTRA} defaultChecked={!!otra} /><span>Otra</span>
              </label>
            </div>
            <input name="presentacion_otra" className="campo-otra" maxLength={60} aria-label="Otra presentación"
              placeholder="Otra presentación (ej. Sacos de 25 kg)" defaultValue={otra} />
          </div>
          <label><span className="etiqueta-campo">Nombre en documentos</span>
            <input name="nombre_documentos" maxLength={120} placeholder="Ej. Harina integral de soya (Glycine max)" defaultValue={v(f, 'nombre_documentos')} aria-describedby={`ayuda-nombre-doc${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-nombre-doc${sufijo}`}>Opcional: nombre completo en la proforma y el contrato. Vacío: sale el nombre corto.</span>
          </label>
          <label className="campo-partida"><span className="etiqueta-campo">Partida arancelaria (NANDINA)</span>
            <input name="partida_arancelaria" inputMode="decimal" maxLength={14} placeholder="Ej. 1101.00.00" pattern="[0-9.]{4,14}" defaultValue={v(f, 'partida_arancelaria')} aria-describedby={`ayuda-partida${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-partida${sufijo}`}>Opcional: solo números y puntos. Se usa en el DEX y en la factura de exportación.</span>
          </label>
        </div>
      </fieldset>
      <fieldset className="seccion-form" aria-labelledby={`sec-lotes${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-lotes${sufijo}`}>Lotes e inventario</legend>
          <p>Para el vencimiento de cada lote y el número de lote sugerido.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-2">
          <label><span className="etiqueta-campo">Vida útil (días)</span>
            <input name="vida_util_dias" type="number" inputMode="numeric" min={1} max={3650} step={1} placeholder="Ej. 90" defaultValue={v(f, 'vida_util_dias')} aria-describedby={`ayuda-vida${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-vida${sufijo}`}>Días desde la producción hasta el vencimiento. Vacío: el lote no vence.</span>
          </label>
          <label><span className="etiqueta-campo">Prefijo del lote</span>
            <input name="prefijo_lote" maxLength={6} pattern="[A-Za-z]{1,6}" placeholder="Ej. HI" autoComplete="off" defaultValue={v(f, 'prefijo_lote')} aria-describedby={`ayuda-prefijo${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-prefijo${sufijo}`}>Letras con que empieza el número sugerido (HI-0112-01). Vacío: las iniciales del nombre.</span>
          </label>
        </div>
      </fieldset>
      <fieldset className="seccion-form" aria-labelledby={`sec-plan${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-plan${sufijo}`}>Planificación de producción</legend>
          <p>Con estos datos se calcula el Plan de producción. Las variantes usan los de su producto principal.</p>
        </div>
        {f?.producto_base_id ? (
          <p className="ayuda-campo">Este producto es una variante: sus lotes se planifican con su producto principal.</p>
        ) : (
          <div className="seccion-campos rejilla rejilla-3">
            <input type="hidden" name="plan_campos" value="1" />
            <label className="casilla casilla-secundaria campo-ancho">
              <input type="checkbox" name="se_planifica" defaultChecked={f?.se_planifica === true} />
              <span>Se planifica
                <span className="ayuda-campo">Aparece en Planta → Plan de producción.</span>
              </span>
            </label>
            <label><span className="etiqueta-campo">Capacidad de planta (t por día)</span>
              <input name="capacidad_t_dia" type="number" inputMode="decimal" min={0.1} step={0.1} placeholder="Ej. 145" defaultValue={tDeKg(f?.capacidad_kg_dia)} aria-describedby={`ayuda-cap${sufijo}`} />
              <span className="ayuda-campo" id={`ayuda-cap${sufijo}`}>Lo máximo que se produce en un día. Vacío: sin límite.</span>
            </label>
            <label><span className="etiqueta-campo">Días hasta liberar</span>
              <input name="dias_liberacion" type="number" inputMode="numeric" min={0} max={30} step={1} placeholder="Ej. 3" defaultValue={v(f, 'dias_liberacion')} aria-describedby={`ayuda-lib${sufijo}`} />
              <span className="ayuda-campo" id={`ayuda-lib${sufijo}`}>Desde que se produce hasta que se puede cargar (análisis y liberación).</span>
            </label>
            <label><span className="etiqueta-campo">Stock de seguridad (t)</span>
              <input name="stock_seguridad_t" type="number" inputMode="decimal" min={0} step={0.1} placeholder="Ej. 29" defaultValue={tDeKg(f?.stock_seguridad_kg)} aria-describedby={`ayuda-seg${sufijo}`} />
              <span className="ayuda-campo" id={`ayuda-seg${sufijo}`}>Lo mínimo que debe quedar liberado. 29 t es un camión.</span>
            </label>
            <p className="ayuda-campo campo-ancho">La planta trabaja todos los días, salvo las paradas que se marcan en Plan de producción → Paradas de planta (por ejemplo, los domingos que para).</p>
          </div>
        )}
      </fieldset>
      <fieldset className="seccion-form" aria-labelledby={`sec-calidad${sufijo}`}>
        <div className="seccion-titulo">
          <legend id={`sec-calidad${sufijo}`}>Controles de calidad</legend>
          <p>Qué se controla en planta antes de liberar un lote. Los valores del laboratorio se fijan en Lotes → Plantillas de análisis.</p>
        </div>
        <div className="seccion-campos rejilla rejilla-2">
          <label className="casilla casilla-secundaria">
            <input type="checkbox" name="control_rojo_fenol" defaultChecked={f?.control_rojo_fenol === true} />
            <span>Prueba de rojo fenol (ureasa)
              <span className="ayuda-campo">Para Harina Integral: foto de la placa y resultado Adecuado, Revisar o Crudo.</span>
            </span>
          </label>
          <label><span className="etiqueta-campo">Cada cuántos minutos</span>
            <input name="intervalo_rojo_fenol_min" type="number" inputMode="numeric" min={15} max={1440} step={5} placeholder="120" defaultValue={v(f, 'intervalo_rojo_fenol_min')} aria-describedby={`ayuda-intervalo${sufijo}`} />
            <span className="ayuda-campo" id={`ayuda-intervalo${sufijo}`}>Pasado este tiempo sin prueba, el lote muestra un aviso.</span>
          </label>
          <label className="casilla casilla-secundaria">
            <input type="checkbox" name="control_fisico" defaultChecked={f?.control_fisico === true} />
            <span>Control físico en planta, con foto
              <span className="ayuda-campo">Para Soya en grano: humedad, materias extrañas, dañados, insectos. Obligatorio para liberar.</span>
            </span>
          </label>
        </div>
      </fieldset>
    </>
  );
}
