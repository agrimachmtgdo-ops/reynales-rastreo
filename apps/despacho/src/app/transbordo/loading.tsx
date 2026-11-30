/** Mientras carga una pantalla del transbordo (con poca señal puede tardar). */
export default function CargandoTransbordo() {
  return (
    <div className="tarjeta" role="status" aria-live="polite">
      <p style={{ margin: 0 }}>Cargando… con poca señal puede tardar unos segundos.</p>
    </div>
  );
}
