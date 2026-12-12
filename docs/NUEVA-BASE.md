# Crear una base nueva (por ejemplo, la Planta Monteagudo)

Esta guía explica, paso a paso, cómo poner en marcha **otra copia completa del sistema** para otra planta o
empresa: su propia base de datos en Supabase, su propio panel en Netlify, su propia app del chofer, sus usuarios y
sus datos. El programa es el mismo para todas las bases; lo que cambia es la configuración.

La primera base nueva será la **Planta Monteagudo** (maní descascarado, sésamo, poroto y mungo). La compra de maní
empieza el 1 de marzo de 2027, así que conviene armarla y probarla antes de febrero.

> **Antes de empezar, revise que estén fusionados en `main`** los PR de la Fase 0 de los que depende esta guía:
>
> | PR | Qué trae | Lo usa el paso |
> | --- | --- | --- |
> | #359 | Funciones del servidor separadas en `index.ts` y `manejador.ts` | 5 |
> | #364 | `url_proyecto()`, `guardar_url_proyecto()`, módulos, `supabase/nueva-base/preparar.sql` y perfiles de `apps/chofer/eas.json` | 3, 4, 7, 10 |
> | #365 | Tabla y pantalla **Datos de la empresa** y variables de respaldo del nombre | 6, 9 |
> | #366 | Recepción configurable: rubros de calidad y calibres por producto | 11 |
>
> y el de esta guía (que trae `scripts/aplicar-migraciones.sh` y `scripts/comparar-migraciones.mjs`).
> Si alguno sigue abierto, **no cree la base todavía**: le faltarían piezas y habría que arreglarla a mano.

**Tiempo estimado:** 2 a 3 horas la primera vez, más la espera de la app del chofer (15 a 30 minutos).

**El orden importa.** Siga los pasos en este orden. En especial: **no cree usuarios hasta el paso 8.** La migración
de la parte C decide si una base «ya está en uso» mirando si tiene usuarios, y `preparar.sql` solo corre en una base
vacía.

**Qué necesita en su computadora:** Node.js 22 LTS (<https://nodejs.org>), Git y una terminal *bash*. En Windows,
la terminal **Git Bash** viene con Git (<https://git-scm.com>). Los comandos se escriben en la carpeta del
repositorio, actualizada con `git checkout main && git pull`.

---

## Paso 1. Crear el proyecto en Supabase

1. Entre a <https://supabase.com/dashboard> con la cuenta de la empresa y elija la **organización** donde está la
   base actual (así se comparte el plan; vea «Cuánto cuesta» al final).
2. **New project**:
   - **Name:** por ejemplo `reynales-monteagudo`.
   - **Database password:** pulse *Generate a password* y **guárdela en un lugar seguro**. La necesita en el paso 2.
     No la escriba en ningún archivo del repositorio.
   - **Region:** *South America (São Paulo)*, igual que la base actual.
3. Espere 1 o 2 minutos a que termine de crearse.
4. Anote el **identificador del proyecto**: son las 20 letras que aparecen en la dirección del navegador,
   `https://supabase.com/dashboard/project/<identificador>`. La dirección de la base es
   `https://<identificador>.supabase.co`.

## Paso 2. Aplicar todas las migraciones desde cero

Las migraciones son los archivos de `supabase/migrations/`: construyen todas las tablas, funciones y reglas de
seguridad. El script `scripts/aplicar-migraciones.sh` las aplica con la CLI de Supabase, muestra antes qué va a
aplicar y pide confirmación.

1. **Token personal de Supabase:** en <https://supabase.com/dashboard/account/tokens> pulse *Generate new token*,
   póngale un nombre (por ejemplo «migraciones») y cópielo. Sirve para la CLI; trátelo como una contraseña.
2. En la terminal, en la carpeta del repositorio, cargue el token y la contraseña del paso 1 **sin que queden
   escritos en pantalla ni en archivos** (pegue cada uno cuando la terminal quede esperando y pulse Enter):

   ```bash
   read -rs SUPABASE_ACCESS_TOKEN; export SUPABASE_ACCESS_TOKEN
   read -rs SUPABASE_DB_PASSWORD; export SUPABASE_DB_PASSWORD
   ```

3. Primero **solo mirar** (no cambia nada):

   ```bash
   bash scripts/aplicar-migraciones.sh <identificador> --base-vacia --solo-mostrar
   ```

   `--base-vacia` confirma que es una base recién creada (sin esa opción el script se niega a trabajar con una base
   que no tiene ninguna migración registrada, para no confundirla con una base en uso). Debe decir que la base
   «quedó atrás» y que le faltan **todas** las migraciones del repositorio, y listar las que
   aplicaría. La primera vez, `npx` pregunta si instala la CLI de Supabase: responda que sí.
4. Ahora sí, aplicar:

   ```bash
   bash scripts/aplicar-migraciones.sh <identificador> --base-vacia
   ```

   Le pedirá **escribir el identificador** para confirmar y la CLI preguntará una vez más `[Y/n]`: responda `Y`.
   Tarda varios minutos. Al final debe decir **«al día»**.

**Si una migración falla:** no edite ninguna migración ni la vuelva a correr a mano. Copie el mensaje de error
completo y páseselo a Claude. Las migraciones que alcanzaron a aplicarse quedan; cuando el error se corrija en un PR,
vuelva a correr el comando **sin** `--base-vacia` (la base ya tiene migraciones registradas) y seguirá desde donde
quedó.

> Hay tareas programadas que en las migraciones antiguas traían escrita la dirección de la base actual. Durante los
> minutos que dura este paso pueden intentar llamar a esa base; como llevan la clave interna de esta base nueva, que
> allá no sirve, esas llamadas se rechazan y no hacen nada. Las últimas migraciones y el paso 3 las quitan.

## Paso 3. Preparar la base nueva (`preparar.sql`)

Este archivo se corre **una sola vez**. Desactiva (sin borrar) todo lo que las migraciones sembraron para la planta
de soya de Yacuiba: líneas «Harina integral» y «Soya para leche», etapas, equipos, turnos, silos HIS-01 y DES-01,
productos de soya y el tipo de proveedor «Productor de soya». También vacía los Datos de la empresa, apaga los
módulos que no son de una planta (inteligencia de mercado y WhatsApp) y quita cualquier tarea programada que tenga
escrita la dirección de otra base.

1. En Supabase abra **SQL Editor → New query**.
2. Abra en su computadora `supabase/nueva-base/preparar.sql`, copie **todo** el contenido, péguelo y pulse **Run**.
3. Debe terminar con el aviso «Base preparada: … Falta guardar la dirección de esta base».

Si dice «Esta base ya tiene datos de trabajo» o «Esta base ya se preparó», **pare**: se está en la base equivocada o
ya se hizo. No cambió nada.

## Paso 4. Guardar la dirección y los secretos

### 4.1 Dirección de la base (obligatorio)

Las tareas programadas (tipo de cambio, avisos, limpieza de fotos, etc.) leen la dirección de **esta** base de un
secreto guardado en la propia base. En **SQL Editor** ejecute, con el identificador del paso 1:

```sql
select * from public.guardar_url_proyecto('https://<identificador>.supabase.co');
select * from public.programar_tareas();
```

La segunda consulta lista las tareas. Las de los módulos encendidos deben decir **programada**; las de WhatsApp e
inteligencia de mercado, **modulo_apagado**. Si alguna dice **falta_url_proyecto**, repita la primera línea.

La clave interna con la que esas tareas llaman a las funciones del servidor (`tareas_clave`) la crea sola una
migración: no hay que hacer nada.

### 4.2 Secretos de las funciones del servidor

En Supabase: **Edge Functions → Secrets → Add new secret**. Solo cargue los del módulo que vaya a usar. Las variables
`SUPABASE_URL`, `SUPABASE_ANON_KEY` y `SUPABASE_SERVICE_ROLE_KEY` las pone Supabase solo: **no las agregue**.

| Secreto | Para qué | ¿Hace falta en una planta? |
| --- | --- | --- |
| `GOOGLE_ROUTES_API_KEY` (o `ORS_API_KEY`) | Calcular rutas en Catálogos → Rutas | Solo si se despachan camiones con ruta. Ver `docs/GUIA-CONFIGURACION.md`, «Rutas de referencia» |
| `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` | Avisos de alarmas al celular | Recomendado. Ver abajo |
| `ANTHROPIC_API_KEY` | Análisis con IA (mercado, compradores, WhatsApp) | No, mientras esos módulos sigan apagados |
| `D360_API_KEY`, `WHATSAPP_WEBHOOK_CLAVE`, `WHATSAPP_APP_SECRET`, `WHATSAPP_VERIFY_TOKEN`, `OPENAI_API_KEY` | WhatsApp comercial | No, mientras WhatsApp siga apagado. Ver `docs/WHATSAPP-COMERCIAL.md` |

**Claves de los avisos al celular (VAPID).** Use claves **nuevas** para cada base (no copie las de Yacuiba):

1. En la terminal: `npx web-push generate-vapid-keys`. Muestra una *Public Key* y una *Private Key*.
2. Guarde en Secrets: `VAPID_PUBLIC_KEY` = la pública, `VAPID_PRIVATE_KEY` = la privada y `VAPID_SUBJECT` =
   `mailto:` seguido del correo de la empresa.
3. En **SQL Editor**, guarde también la pública (el panel la necesita para suscribirse):

   ```sql
   insert into public.configuracion (clave, valor)
   values ('alarmas_vapid_publica', to_jsonb('<la clave pública>'::text))
   on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
   ```

### 4.3 Ingreso de los choferes

En Supabase: **Authentication → Sign In / Providers** y active **Allow anonymous sign-ins**. La app del chofer abre
una sesión sin correo; no ve ningún dato hasta escribir un código válido que genera despacho.

## Paso 5. Publicar las funciones del servidor

Con la misma terminal del paso 2 (el token sigue cargado):

```bash
npx supabase functions deploy --project-ref <identificador> --no-verify-jwt
```

Publica **todas** las carpetas de `supabase/functions` (las que empiezan con `_` son ayudas de prueba y no se
publican). `--no-verify-jwt` es como están publicadas en la base actual: cada función revisa por dentro quién la
llama (sesión, clave de tarea o firma). Las funciones de un módulo apagado quedan publicadas pero nadie las llama.

**Si las publica con el conector de Supabase** (pidiéndoselo a Claude) en lugar de la CLI: cada función debe subirse
con **todos** sus archivos `.ts`, no solo `index.ts`. Desde el PR #359, seis funciones (`alarmas-push`,
`calcular-ruta`, `retencion-fotos`, `whatsapp-enviar`, `whatsapp-media` y `whatsapp-webhook`) tienen la lógica en
`manejador.ts` e `index.ts` solo la llama; `whatsapp-enviar` lleva además `plantillaProforma.ts`. Los archivos
`*.test.ts` no se suben.

## Paso 6. Crear el sitio del panel en Netlify

1. En <https://app.netlify.com>, en el **mismo equipo** que el sitio actual: **Add new project → Import an existing
   project → GitHub** y elija el repositorio `agrimachmtgdo-ops/reynales-rastreo`, rama `main`.
2. Netlify detecta que es un monorepo: elija el paquete **`apps/despacho`** (allí está `netlify.toml`). Si duda,
   copie los mismos valores que tiene el sitio actual en *Project configuration → Build & deploy*.
3. **Nombre del sitio:** por ejemplo `reynales-monteagudo` (la dirección queda
   `https://reynales-monteagudo.netlify.app`).
4. Antes de la primera publicación, en *Project configuration → Environment variables*, agregue:

   | Variable | Valor | ¿Obligatoria? |
   | --- | --- | --- |
   | `NEXT_PUBLIC_SUPABASE_URL` | `https://<identificador>.supabase.co` | Sí |
   | `NEXT_PUBLIC_SUPABASE_ANON_KEY` | La *Publishable key* de **esta** base (Supabase → Project Settings → API Keys). Es pública; **nunca** ponga aquí la *secret* | Sí |
   | `NEXT_PUBLIC_EMPRESA_NOMBRE` | Nombre corto, por ejemplo `Planta Monteagudo` | Recomendada (respaldo) |
   | `NEXT_PUBLIC_EMPRESA_RAZON_SOCIAL` | Razón social | Recomendada (respaldo) |
   | `NEXT_PUBLIC_EMPRESA_LOGO` | Dirección https del logo (cuando lo suba en el paso 9) | Opcional (respaldo) |
   | `NEXT_PUBLIC_ENLACE_APP_CHOFER` | Enlace de descarga de la app del chofer de esta base (paso 7) | Cuando lo tenga |
   | `NEXT_PUBLIC_CARTO_KEY` | Clave del mapa «Carreteras» de CARTO | Opcional |
   | `NEXT_PUBLIC_GOOGLE_MAPS_KEY` | Clave del mapa de Google **limitada al dominio nuevo** | Opcional |

   Las tres variables `NEXT_PUBLIC_EMPRESA_*` (PR #365) son solo un **respaldo**: el nombre y el logo salen de la
   pantalla Datos de la empresa (paso 9). Se usan si la base no responde; sin ellas el panel dice «Panel».
   Si usa el mapa de Google, agregue `https://reynales-monteagudo.netlify.app/*` a las restricciones de la clave (o
   cree una clave aparte), como explica `docs/GUIA-CONFIGURACION.md`.
5. Pulse **Deploy**. Las variables `NEXT_PUBLIC_*` se graban al construir: si agrega o cambia una después, vuelva a
   publicar (*Deploys → Trigger deploy → Deploy project without cache*).
6. De vuelta en Supabase: **Authentication → URL Configuration**, ponga en **Site URL** la dirección del sitio nuevo
   y agréguela también en **Redirect URLs**.

> Cada fusión en `main` publica **los dos sitios** (el actual y el nuevo). Antes de fusionar un PR con una migración
> nueva, aplíquela en **todas** las bases (vea «Mantener las bases iguales»).

## Paso 7. Generar la app del chofer de esta base

La app del chofer toma la dirección y la clave pública **solo** de su perfil en `apps/chofer/eas.json` (PR #364).
Ese archivo ya trae un perfil `monteagudo` con **valores de ejemplo**.

1. Pida a Claude un PR que cambie, en el perfil `monteagudo` de `apps/chofer/eas.json`,
   `EXPO_PUBLIC_SUPABASE_URL` por `https://<identificador>.supabase.co` y `EXPO_PUBLIC_SUPABASE_ANON_KEY` por la
   *Publishable key* de esta base (es pública, puede ir en el repositorio). Fusiónelo.
2. En la carpeta `apps/chofer`, con su cuenta de Expo:

   ```bash
   npx eas-cli login
   npx eas-cli build -p android --profile monteagudo
   ```

3. Al terminar, Expo muestra un enlace y un QR para descargar el APK. Ese enlace va en la variable
   `NEXT_PUBLIC_ENLACE_APP_CHOFER` del sitio nuevo (paso 6).

**Importante:** las apps de las dos bases tienen el mismo nombre de paquete, así que **un teléfono solo puede tener
una de las dos** (instalar la de Monteagudo reemplaza a la de Yacuiba). Use teléfonos distintos para cada planta.

**Actualizaciones a distancia** de esta base: van por el canal `monteagudo`. Antes de publicar una, ponga en
`apps/chofer/.env` la dirección y la clave de Monteagudo y revise con
`node scripts/verificar-entorno.mjs monteagudo` (desde `apps/chofer`); si dice que coinciden, publique con
`npx eas-cli update --channel monteagudo --message "Qué cambió"`. La publicación automática al fusionar en `main`
solo alcanza al canal `piloto`.

## Paso 8. Crear el primer administrador

Recién ahora se crean usuarios.

1. Supabase: **Authentication → Users → Add user → Create new user**. Escriba el correo y una contraseña y marque
   **Auto Confirm User**.
2. En **SQL Editor** (cambie el correo y el nombre):

   ```sql
   update public.usuarios
      set perfiles = '{administrador}', activo = true, nombre = 'Ronald'
    where id = (select id from auth.users where email = 'su-correo@ejemplo.com');
   ```

3. Entre al sitio nuevo con ese correo. El resto del personal se crea desde el panel, en **Configuración → Usuarios**.

## Paso 9. Llenar los Datos de la empresa

En el panel: **Configuración → Datos de la empresa** (solo administrador). Complete razón social, nombre corto, NIT,
dirección, ciudad, país, teléfono, correo y sitio web; elija el tipo (**planta** o **comercial**) y suba el logo
(PNG o JPG, hasta 2 MB). Desde ese momento todas las pantallas, PDF, mensajes y la app del chofer muestran este nombre
y este logo. No copie datos de otra empresa: lo que no sepa, déjelo vacío.

## Paso 10. Revisar los módulos

Cada base enciende solo lo que usa. Para ver cómo quedaron, en **SQL Editor**:

```sql
select modulo, nombre, activo from public.configuracion_modulos order by orden;
```

Después de `preparar.sql`, una planta queda con **despacho, planta, acopio, comercial y alarmas encendidos**, e
**inteligencia de mercado y WhatsApp apagados** (así no se lee la SUNAT ni se gasta en IA dos veces). Para cambiar
uno (por ejemplo, prender WhatsApp más adelante):

```sql
select public.cambiar_modulo('whatsapp', true);    -- false para apagarlo
```

Un módulo apagado no tiene tareas programadas ni aparece en el menú. Los módulos son: `despacho`, `planta`,
`acopio`, `comercial`, `whatsapp`, `inteligencia_mercado` y `alarmas`.

## Paso 11. Configurar la recepción: productos, rubros y calibres

Con el PR #366, cada materia prima define qué se mide al recibirla.

1. **Producto:** en **Catálogos → Productos**, cree cada materia prima que se recibirá (por ejemplo «Maní en vaina»,
   «Sésamo», «Poroto», «Mungo») como materia prima.
2. **Muestra:** en **Catálogos → Planta → Materias primas**, pulse **Editar muestra** en cada una y defina:
   - los **rubros de calidad** (por ejemplo humedad, impurezas, daño, aflatoxina), con su unidad, si son
     obligatorios y el tope de alerta;
   - las **clases o calibres**, si tiene (por ejemplo los calibres del maní);
   - **«se recibe en sacos»**, si llega en entregas pequeñas que se pesan en la báscula de plataforma (número de
     sacos y una o varias pesadas).
3. **Tipo de proveedor:** en **Catálogos → Planta → Proveedores**, cree el tipo (por ejemplo «Productor de maní») con
   recepción **materia prima**. El de soya quedó desactivado en el paso 3.
4. **Planta:** en **Catálogos → Planta** cree las líneas, etapas, silos y turnos de esta planta (los de soya quedaron
   desactivados, no borrados).
5. **Ubicaciones:** en **Catálogos → Ubicaciones**, registre la planta con tipo «fábrica» y sus coordenadas reales
   (la geocerca marca cuándo sale un camión). No corra los datos de demostración de `supabase/seed.sql`.

## Paso 12. Comprobación final

- [ ] `bash scripts/aplicar-migraciones.sh <identificador> --solo-mostrar` dice **«al día»**.
- [ ] `select * from public.programar_tareas();` no muestra **falta_url_proyecto**.
- [ ] El sitio nuevo muestra el nombre y el logo de esta empresa, no los de otra.
- [ ] Una recepción de prueba con la nueva materia prima pide los rubros configurados.
- [ ] Con un teléfono de prueba: invitación de un chofer, «Iniciar viaje» y el camión aparece en el tablero del sitio
      nuevo (no en el de Yacuiba).
- [ ] En Supabase → **Database → Backups** aparecen respaldos diarios (solo en el plan Pro; ver abajo).

---

## Mantener las bases iguales

Todas las bases deben tener **las mismas migraciones**. Si una queda atrás, el panel (que es el mismo para todas)
puede fallar en esa base.

**Cuando se fusiona un PR con una migración nueva:** aplíquela en cada base con el mismo script, una base a la vez:

```bash
bash scripts/aplicar-migraciones.sh <identificador-yacuiba>
bash scripts/aplicar-migraciones.sh <identificador-monteagudo>
```

**Para revisar en cualquier momento si una base quedó atrás**, sin aplicar nada (con el token y la contraseña de esa
base cargados como en el paso 2):

```bash
bash scripts/aplicar-migraciones.sh <identificador> --solo-mostrar
```

**Para comparar varias bases de una vez** sin conectarse desde el script, guarde en un archivo por base la lista de
migraciones aplicadas. La forma más simple: en el **SQL Editor** de cada base ejecute
`select version from supabase_migrations.schema_migrations order by 1;`, copie la columna y péguela en un archivo de
texto (una versión por línea), por ejemplo `yacuiba.txt` y `monteagudo.txt`. También sirve la salida de
`npx supabase migration list --linked` con la carpeta vinculada a esa base. Luego:

```bash
node scripts/comparar-migraciones.mjs yacuiba=yacuiba.txt monteagudo=monteagudo.txt
```

El informe dice, por base:

- **✔ al día:** tiene todas las migraciones del repositorio.
- **⚠ quedó atrás:** le faltan migraciones; aplíquelas con `aplicar-migraciones.sh`. Si alguna de las que faltan es
  **anterior** a la última que ya tiene, la CLI no la aplica sola: revise con Claude que no choque y use
  `--incluir-anteriores`.
- **✖ tiene migraciones que el repositorio no conoce:** alguien aplicó algo a mano o desde una rama sin fusionar.
  No aplique nada en esa base hasta aclararlo.

El script nunca corre solo: no está en el CI ni en tareas programadas. Usted decide cuándo aplicar.

> **Antes de usar el script por primera vez con la base de Yacuiba**, córralo con `--solo-mostrar`. Sus
> migraciones se aplicaron a lo largo del año por varios caminos (CLI, SQL Editor, conector de Supabase), y no
> todos dejan el registro con el mismo número de versión que el archivo. Si el informe dice que la base **no tiene
> ninguna migración registrada** o que tiene **muchas migraciones que el repositorio no conoce**, el script se
> detiene solo y no aplica nada: pida a Claude, en un trabajo aparte, alinear ese registro
> (`supabase migration repair`) antes de usarlo. Mientras tanto, en Yacuiba siga aplicando cada migración como hasta
> hoy.

## Cuánto cuesta al mes

Precios leídos el **12 de diciembre de 2026** en las páginas oficiales. Pueden cambiar: revíselos antes de decidir.

| Paso | Costo mensual | Detalle |
| --- | --- | --- |
| 1. Proyecto de Supabase | **Desde US$10/mes** si la organización ya está en el plan **Pro** | Pro cuesta desde US$25/mes por organización e incluye US$10 de cómputo, que cubren el primer proyecto (una instancia *Micro*). «First project included. Additional from $10/mo»: cada proyecto adicional suma desde US$10/mes. Si la organización está en el plan gratuito, pasar a Pro y tener las dos bases cuesta desde US$35/mes |
| 1. (alternativa) Plan gratuito | US$0 | Máximo 2 proyectos activos, 500 MB de base por proyecto, **se pausa tras 1 semana sin uso** y **no tiene respaldos automáticos**. Sirve para probar, no para operar |
| 2–4. Migraciones, `preparar.sql`, secretos | US$0 | — |
| 5. Funciones del servidor | Incluido | Pro: 2 millones de llamadas al mes (luego US$2 por millón). Gratuito: 500.000 |
| Uso de la base | Incluido hasta el límite | Pro, por proyecto: 8 GB de disco (luego US$0,125 por GB) y 250 GB de transferencia (luego US$0,09 por GB). El plan Pro trae un tope de gasto activado |
| 6. Sitio en Netlify | **US$0 adicional** en el mismo equipo | El equipo está en el plan Personal (US$9/mes, 1.000 créditos al mes). Los créditos son **del equipo**, no de cada sitio: el sitio nuevo gasta del mismo saldo. Cada publicación de producción cuesta 15 créditos (con dos sitios, cada fusión en `main` gasta 30); 20 créditos por GB transferido. Si el saldo se acaba, **todos** los sitios del equipo se pausan («Site not available») hasta el siguiente ciclo o hasta comprar más (500 créditos por US$5). El plan Pro de Netlify cuesta US$20/mes con 3.000 créditos |
| 7. App del chofer (Expo) | US$0 | Plan gratuito: hasta 15 compilaciones de Android al mes y 1.000 usuarios activos al mes en actualizaciones a distancia, con cola de baja prioridad. El plan Starter cuesta US$19/mes más uso |
| 8–11. Administrador, datos, módulos, rubros | US$0 | — |
| Servicios por uso (solo si se prenden) | **Por confirmar** | Rutas y mapa de Google (ver `docs/GUIA-CONFIGURACION.md`), IA de Anthropic y WhatsApp (360dialog): dependen del uso y no se revisaron para esta guía. En una planta quedan apagados |

**Resumen para Yacuiba + Monteagudo:** si la organización de Supabase ya paga Pro, la base nueva suma **desde
US$10/mes**; Netlify y Expo no suman nada fijo mientras alcancen los créditos y compilaciones gratuitas.

Fuentes (leídas el 12-dic-2026):
- Supabase, precios: <https://supabase.com/pricing> (copia de la página del 11-dic-2026).
- Supabase, respaldos: <https://supabase.com/docs/guides/platform/backups> (copia del 11-dic-2026).
- Netlify, precios: <https://netlify.com/pricing>; créditos del equipo:
  <https://docs.netlify.com/manage/billing/billing-for-credit-based-plans/how-credits-work/> (copia del 11-dic-2026).
- Expo, precios: <https://expo.dev/pricing> (copia de la página del 26-oct-2026; confírmelo antes de decidir).

## El respaldo diario

- **Plan Pro de Supabase:** cada base tiene un **respaldo automático diario** y se guardan **los últimos 7 días**.
  No hay que configurar nada. Se ven y se restauran en **Database → Backups**. Al restaurar, la base queda **fuera de
  servicio** mientras dura (depende del tamaño): hágalo fuera del horario de trabajo y avise al personal.
- **Plan gratuito:** **no hay respaldo automático.** Supabase recomienda exportar los datos a mano con la CLI
  (`supabase db dump`). Por eso la base de Monteagudo debería estar en Pro **antes del 1 de marzo de 2027**, cuando
  empiece la compra de maní.
- **Más que 7 días o volver a un minuto exacto:** existe la *Point in Time Recovery*, que cuesta US$100/mes por cada
  7 días de historial. Hoy no parece necesaria.
- **Archivos (fotos, PDF, logo):** el respaldo diario **no incluye** lo guardado en Storage; solo la base de datos.
  Las fotos de entrega e inspección y los documentos no se recuperan con una restauración.
- Cada base tiene su propio respaldo: restaurar Monteagudo no toca Yacuiba, y al revés.

## Si algo falla

| Síntoma | Qué revisar |
| --- | --- |
| `aplicar-migraciones.sh` dice «Falta la variable…» | Paso 2, punto 2: cargue el token y la contraseña en la misma terminal |
| Dice «no parece un identificador» | Use solo las 20 letras, sin `https://` ni `.supabase.co` |
| Dice «no tiene ninguna migración registrada» | En una base recién creada, agregue `--base-vacia`. En una base en uso, no siga (vea «Mantener las bases iguales») |
| Dice «quedó vinculada a otro proyecto» | Revise el identificador. No se aplicó nada |
| `preparar.sql` dice «ya tiene datos de trabajo» | Está en la base equivocada o ya se usó. No cambió nada |
| `programar_tareas()` muestra **falta_url_proyecto** | Paso 4.1 |
| El sitio nuevo muestra «Panel» como nombre | Paso 9 (Datos de la empresa) o las variables de respaldo del paso 6 |
| La app del chofer dice «No se pudo conectar» | Paso 4.3 y que el perfil `monteagudo` de `eas.json` tenga la dirección y la clave de esta base |
| No llegan avisos al celular | Paso 4.2 (VAPID) y que el módulo `alarmas` esté encendido |
