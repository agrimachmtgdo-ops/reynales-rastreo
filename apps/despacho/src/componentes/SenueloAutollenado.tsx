/**
 * Campo oculto que «recibe» el usuario guardado del navegador.
 * Chrome ignora autoComplete="off" en los campos de PIN (type=password) y pega el correo
 * guardado en el campo de texto que está justo antes (p. ej. un campo de kg). Este
 * señuelo va justo antes del PIN: el navegador lo llena a él y no al formulario.
 */
export default function SenueloAutollenado() {
  return (
    <input type="text" name="senuelo_usuario" autoComplete="username" tabIndex={-1} aria-hidden="true"
      className="sr-only" defaultValue="" />
  );
}
