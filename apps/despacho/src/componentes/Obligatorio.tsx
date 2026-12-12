/**
 * Asterisco de campo obligatorio (igual que en Catálogos). C3: el lector de pantalla no lee el «*»
 * sino «obligatorio». El campo además lleva `required` (o `aria-required`).
 */
export const Req = () => (
  <><span className="obligatorio" aria-hidden="true">*</span><span className="solo-lector"> (obligatorio)</span></>
);

/** Nota que explica el asterisco. */
export const NotaObligatorio = () => (
  <p className="ayuda"><span className="obligatorio" aria-hidden="true">*</span> Dato obligatorio.</p>
);
