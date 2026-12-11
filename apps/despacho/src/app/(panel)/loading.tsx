/** Mientras carga una pantalla del panel (con poca señal puede tardar). */
export default function CargandoPanel() {
  return (
    <div className="tarjeta" role="status" aria-live="polite">
      <p style={{ margin: 0 }}>Cargando…</p>
    </div>
  );
}
