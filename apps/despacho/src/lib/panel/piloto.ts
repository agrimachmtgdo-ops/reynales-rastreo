/**
 * Piloto del Panel gerencial: una lista corta de usuarios, además del permiso de siempre. No cambia el permiso de nadie: quien no está en la
 * lista sigue viendo el Inicio y los Pendientes como hoy. Vive en el servidor (PANEL_GERENCIAL_PILOTO: los id de usuario, separados por coma).
 * Falla cerrado: sin la variable, o con un valor que no sea un id, no entra nadie.
 */
const ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export function enPiloto(usuario: string | null | undefined, lista: string | undefined): boolean {
  const u = usuario?.trim().toLowerCase();
  return !!u && ID.test(u) && (lista ?? '').toLowerCase().split(/[\s,;]+/).filter((x) => ID.test(x)).includes(u);
}
