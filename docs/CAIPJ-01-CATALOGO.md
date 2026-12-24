# CAIPJ-01 · Catálogo de productos y precios de referencia

Solo desarrollo y pruebas, con datos ficticios.

- **Tres productos y ninguno más.** `caipj_productos` lleva `CAIPJ-HIS`, `CAIPJ-ACS` y `CAIPJ-EXP`, con la sigla y el anexo del formulario. La lista está cerrada en la base. No son productos nuevos del ERP: se enlazan con los que ya existen.
- **Cómo se reconoce un producto.** `caipj_correspondencias` enlaza un producto del ERP o un nombre de factura con uno de los tres, o dice que queda fuera. Los nombres que autorizó Gerencia vienen cargados. Se comparan sin acentos, puntuación, nombre científico ni presentación, y «soja» vale como «soya».
- **Lo dudoso no se decide solo.** «Harina de soya», «aceite refinado de soya» o «expeller» a secas quedan por validar. Si el producto del ERP y el nombre de la factura señalan productos distintos, también.
- **Precio de referencia.** `caipj_precios`: producto, gestión, desde, hasta, moneda, unidad, tipo de operación, valor, respaldo, quién lo propuso y quién lo aprobó. El programa no trae ninguno. Dos no rigen el mismo día. Uno retirado sigue explicando los días en que rigió. Sus estados se amplían en [CAIPJ-03](CAIPJ-03-FORMULARIOS.md).
- **Quién.** Propone Comercial, Contabilidad o Gerencia. Aprueba el gerente general. Un registro aprobado no se reescribe ni se borra, y todo queda en el historial.

En el panel: `/expedientes/caipj/catalogo`. En la base: `20280705000100_caipj_catalogo.sql`, prueba `607`, reversión del mismo nombre, que se detiene si ya hay precios o enlaces cargados.

**Por decidir.** `HIS-EXT` se acepta como nombre de factura, como pidió Gerencia. En el ERP ese mismo texto nombra un insumo que entra a la extrusora, no la harina terminada: por eso el enlace con el ERP debe hacerse solo con el producto terminado.
