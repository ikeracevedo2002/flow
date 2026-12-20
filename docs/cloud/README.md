# Flow Cloud — web, sincronización, Apple Pay y Gmail

Flow Cloud añade a Flow:

- **App web** (`lib/web`) desplegable como sitio estático (GitHub Pages, Cloudflare Pages, Netlify…).
- **Sincronización** en tiempo real entre la app (iOS/Android/escritorio) y la web.
- **Apple Pay**: cada pago con Wallet se registra solo, mediante una automatización de Atajos.
- **Gmail**: los avisos de pago de tu banco se leen y se convierten en transacciones.
- **Sin duplicados**: si el mismo pago llega por Apple Pay y por e-mail, se fusiona.

Todo es **serverless**: Supabase (Postgres + Auth + Realtime + Edge Functions) y un sitio estático. El plan gratuito de Supabase basta para uso personal.

```
 iPhone (Wallet) ──Atajos──▶ Edge Function `ingest` ─┐
 Gmail ──Apps Script──▶ Edge Function `ingest-email` ─┤
                                                      ▼
 App Flow (ObjectBox, offline) ◀──sync──▶ Postgres `sync_entities` ◀──realtime──▶ Web
```

## Cómo funciona la sincronización

- Cada entidad (cuenta, categoría, etiqueta, transacción) se guarda en la tabla `sync_entities` con **el mismo JSON que ya usan las copias de seguridad de Flow** (`toJson()`), identificada por su `uuid`.
- Cada escritura recibe un número de revisión `rev` global. Los clientes piden "todo lo que tenga `rev` mayor que el último que vi".
- La app sigue siendo *offline-first*: trabaja con ObjectBox y detecta cambios locales comparando un hash del JSON de cada entidad con el de la última sincronización (no hace falta migrar el esquema de ObjectBox).
- Las escrituras usan concurrencia optimista (`push_changes` con `base_rev`). Si otro dispositivo cambió lo mismo antes, **gana la versión de la nube** y se vuelve a descargar.
- Row Level Security garantiza que cada usuario solo ve sus filas.
- Se sincroniza al abrir la app, al volver a primer plano, cada 5 min, unos segundos después de cada cambio local y al instante cuando llega un aviso Realtime.

La web no puede usar ObjectBox (no funciona en navegadores), así que lee y escribe directamente en la nube usando el mismo RPC.

## 1. Crear el backend (Supabase)

1. Crea un proyecto en <https://supabase.com> (región cercana, p. ej. `eu-west`).
2. Instala la CLI y despliega:

   ```bash
   supabase login
   ```

   ```bash
   supabase link --project-ref <tu-project-ref>
   ```

   ```bash
   supabase db push --remote
   ```

   ```bash
   supabase functions deploy ingest ingest-email ingest-receipt mcp
   ```

   O usa el workflow **Deploy Flow Cloud** (`.github/workflows/deploy-cloud.yaml`) con los secrets `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD` y `SUPABASE_PROJECT_REF`.
3. En *Authentication › URL Configuration* pon como **Site URL** la URL de tu web (paso 2), para que los enlaces de confirmación de e-mail lleven allí. Si prefieres no confirmar e-mails (uso personal), desactiva *Confirm email* en *Authentication › Providers › Email*.
4. (Opcional) Para que una IA interprete e-mails bancarios con formatos raros cuando las reglas no bastan, **cada usuario pone su propia API key de [OpenCode Go](https://opencode.ai/docs/go/)** en *Ajustes › Flow Cloud › Inteligencia artificial* (app) o en *Pagos automáticos* (web). Ahí mismo elige el modelo principal y el de respaldo de una lista con todos los modelos de OpenCode Go **que analizan imágenes**. Por defecto: **DeepSeek V4.1 Flash 1214** (`deepseek-v4.1-flash`) y, si falla, **Muse Ember 1.1** (`muse-ember-1.1`), con razonamiento `high` cuando el modelo lo admite.

   La key se guarda en la tabla `llm_credentials`, que los usuarios no pueden leer (solo las Edge Functions); en la app solo se ven sus 4 últimos caracteres. La respuesta se pide en JSON con un esquema fijo (importe, moneda, comercio, tarjeta, tipo) y se valida antes de usarla. Ojo: Muse Ember 1.1 no es de retención cero (OpenCode indica 30 días), y algunos modelos (p. ej. DeepSeek) pueden requerir activar *Global* en *Settings › Privacy* del workspace de OpenCode. Sin key se usan solo las reglas heurísticas (español e inglés).

5. **Tickets en foto.** Con la API key guardada, puedes leer tickets con la IA:
   - **App:** *Ajustes › Flow Cloud › Escanear ticket*.
   - **Web:** el botón pequeño con el icono de escáner, encima de *Nueva transacción*.

   Haces una foto (o eliges una de la galería), añades una nota opcional y la función `ingest-receipt` la lee con tus modelos: total, moneda, comercio, fecha/hora, últimos dígitos de la tarjeta y líneas del ticket (que van a la descripción). Se crea una transacción, o se vincula con la que ya llegó por Apple Pay o Gmail si coincide el importe. Subir la misma foto dos veces no duplica nada. Las fotos se reducen a 2000 px antes de enviarse (máx. 5 MB; JPEG, PNG, WebP o GIF) y no se guardan: solo se mandan al modelo.

   **Qué puede hacer la IA** (mismo apartado, interruptores uno a uno; se aplican en el servidor):
   - *Crear transacciones* (activado por defecto): lee los e-mails que las reglas no entienden y los tickets en foto. Si lo desactivas, los e-mails solo se leen con las reglas y el escaneo de tickets queda desactivado.
   - *Asignar categorías* (activado): si ninguna regla *Comercio → categoría* aplica, la IA elige una de tus categorías. También categoriza los pagos de Apple Pay y los e-mails que las reglas leen solas. Tus reglas siempre tienen prioridad.
   - *Crear categorías* (desactivado; necesita la anterior): si el pago no encaja en ninguna categoría, la IA crea una nueva con un nombre corto y un emoji, y se sincroniza con la app.

   El script de Gmail también envía las imágenes adjuntas de los e-mails (hasta 3, entre 15 KB y 4 MB, para saltarse logos), y la IA las mira cuando el texto no basta. Si actualizas desde una versión anterior, vuelve a copiar `FlowGmailSync.gs`.

Necesitarás la **Project URL** y la **publishable (anon) key** (*Project Settings › API*). La anon key es pública por diseño; los datos los protege RLS.

## 2. Desplegar la web

### GitHub Pages (incluido)

1. *Settings › Pages › Source*: **GitHub Actions**.
2. *Settings › Secrets and variables › Actions › Variables*: `FLOW_CLOUD_URL` y `FLOW_CLOUD_ANON_KEY`.
3. Ejecuta el workflow **Deploy web app**. Quedará en `https://<usuario>.github.io/flow/`.

### Cualquier otro hosting estático

```bash
flutter build web -t lib/web/main_web.dart --dart-define=FLOW_CLOUD_URL=https://xxxx.supabase.co --dart-define=FLOW_CLOUD_ANON_KEY=sb_publishable_xxx
```

y sube `build/web` (Cloudflare Pages, Netlify, Vercel, S3…). Para servirla en una subruta añade `--base-href /ruta/`.

## 3. Conectar la app

*Ajustes › Flow Cloud*: introduce la URL y la clave del proyecto (o compílalas en la app con los mismos `--dart-define`) e inicia sesión con Google o con correo (ver 3b).

- Si la nube ya tiene datos (p. ej. segundo dispositivo), Flow no sincroniza nada hasta que elijas **usar los de la nube** (reemplaza las cuentas, categorías y transacciones de este dispositivo) o **combinar**. Las cuentas y categorías con el mismo nombre se fusionan.
- Usa la misma cuenta en la web.

## 3b. Inicio de sesión: Google o correo

La app y la web ofrecen **Continuar con Google** y **correo + contraseña** (con "¿Olvidaste tu contraseña?" y "Cambiar contraseña"). Son la misma cuenta de Supabase: si usas el mismo correo en ambos métodos, Supabase vincula las identidades. Todo es gratuito.

Configuración (una sola vez):

1. Supabase › *Authentication › URL Configuration*:
   - **Site URL**: la URL de tu web (p. ej. `https://<usuario>.github.io/flow/`).
   - **Redirect URLs**: añade esa misma URL y `flow-mn://login-callback/` (el esquema de la app, ya registrado en iOS y Android).
2. **Google** (Supabase › *Authentication › Providers › Google*):
   - En [Google Cloud Console](https://console.cloud.google.com/apis/credentials) configura la *pantalla de consentimiento OAuth* (tipo externo; los permisos básicos de email/perfil no requieren verificación de Google) y crea un *ID de cliente OAuth* de tipo **Aplicación web**.
   - *URI de redirección autorizados*: `https://<proyecto>.supabase.co/auth/v1/callback`.
   - Copia Client ID y Client Secret en Supabase y actívalo.

| | Google | Correo |
|---|---|---|
| iPhone/iPad | Navegador integrado → vuelve a la app con `flow-mn://` | ✓ |
| Android | Navegador integrado (Custom Tab) | ✓ |
| Web | Redirección a Google | ✓ |
| macOS/Windows/Linux | Abre el navegador; requiere que el sistema abra `flow-mn://` en Flow | ✓ |

El flujo OAuth usa PKCE. Si no configuras Google, su botón mostrará un error del proveedor y el login por correo sigue funcionando.

**¿Y "Iniciar sesión con Apple"?** Se descartó: Apple exige una cuenta de Apple Developer de pago (99 USD/año) para generar las claves, también si se usa a través de Auth0 o Clerk (Clerk solo ofrece claves compartidas en instancias de desarrollo, y su propia documentación pide igualmente la cuenta de Apple Developer). Si algún día tienes esa cuenta, se puede añadir como proveedor más de Supabase sin cambiar el resto.

## 4. Apple Pay (iPhone)

Apple no ofrece a apps de terceros una API para leer los pagos de Apple Pay (FinanceKit solo cubre Apple Card/Cash/Ahorros en EE. UU. y requiere un permiso especial de Apple). La vía fiable es la **automatización "Transacción" de Atajos** (iOS 17+), que se dispara cada vez que pagas con una tarjeta de Wallet.

1. En la app: *Ajustes › Flow Cloud › Apple Pay a la nube* (crea un token y lo comparte con la acción nativa).
2. Atajos › **Automatización** › **Nueva automatización** › **Transacción**. Elige tus tarjetas y marca **Ejecutar inmediatamente**.
3. Añade la acción **Log Card Payment** (de Flow) y rellena:
   - *Amount* → `Entrada del atajo › Importe`
   - *Merchant* → `Entrada del atajo › Comercio`
   - *Card* → `Entrada del atajo › Tarjeta o pase`
   - *Account* (opcional) → nombre de la cuenta de Flow; si lo dejas vacío se usa el mapeo *Tarjeta → cuenta* de la web o la cuenta por defecto.

Con Flow Cloud conectado el pago va directo a la nube (aparece en la web al instante y se deduplica). Sin conexión se guarda en el iPhone y se importa la próxima vez que abras Flow.

> Alternativa sin la app: una acción *Obtener contenido de URL* con `POST` a `https://<proyecto>.supabase.co/functions/v1/ingest`, cabecera `Authorization: Bearer flw_...` y JSON `{"source":"apple_pay","amount":…, "merchant":…, "card":…}`.

## 5. Gmail

Se usa un **Google Apps Script que corre en tu propia cuenta de Google**: nadie más accede a tu buzón, no hace falta verificación de Google y los tokens no caducan.

1. Crea un token: web › *Pagos automáticos* › **Crear token** (o en la app).
2. <https://script.google.com> › *Nuevo proyecto* › pega [`integrations/gmail/FlowGmailSync.gs`](../../integrations/gmail/FlowGmailSync.gs).
3. *Configuración del proyecto › Propiedades del script*:
   - `FLOW_ENDPOINT` = `https://<proyecto>.supabase.co/functions/v1/ingest-email`
   - `FLOW_TOKEN` = `flw_...`
   - `FLOW_QUERY` (opcional) = búsqueda de Gmail limitada a tus bancos, p. ej. `from:(bbva.com OR revolut.com)` (no pongas fechas: el script añade el rango solo)
   - `FLOW_START_DATE` (opcional) = desde qué día leer en la primera ejecución, p. ej. `2026-12-01`. Por defecto, los últimos 3 días.
4. Ejecuta `setup` una vez y autoriza. Cada 5 minutos procesará los correos nuevos y los etiquetará `Flow/importado`. `testLastPayments` muestra qué enviaría sin enviarlo.

**Lectura incremental.** Cada ejecución guarda hasta qué fecha y hora leyó (propiedad `FLOW_LAST_SYNC`, la gestiona el script) y la siguiente solo busca correos recibidos a partir de ese momento (con 15 minutos de margen por si Gmail indexa tarde; los repetidos se descartan por `messageId`). Si Flow Cloud falla, el punto de control se queda en el último correo entregado y la siguiente ejecución sigue desde ahí, así que no se pierde ninguno. También lee los mensajes nuevos que lleguen a un hilo ya importado. `showSyncStatus` muestra hasta cuándo se ha leído y `resetSync` vuelve a empezar desde `FLOW_START_DATE`. Si actualizas desde una versión anterior, vuelve a copiar `FlowGmailSync.gs` y quita `newer_than:` de tu `FLOW_QUERY`.

El servidor detecta importe, moneda, comercio, últimos 4 dígitos y si es devolución; ignora códigos de verificación, publicidad y pagos rechazados. Cada mensaje se procesa una sola vez (idempotencia por `messageId`).

## 6. Claude (servidor MCP)

La función `mcp` convierte Flow en un servidor [MCP](https://modelcontextprotocol.io) (Streamable HTTP, sin estado), así que Claude puede consultar y editar tus finanzas sincronizadas.

1. En la web: *Pagos automáticos › Tokens de acceso › Crear token* y elige **Claude · solo lectura** o **Claude · lectura y escritura**.
2. Copia el comando que aparece y ejecútalo en tu terminal:

   ```bash
   claude mcp add --transport http flow https://<tu-project-ref>.supabase.co/functions/v1/mcp --header "Authorization: Bearer flw_..."
   ```

3. En Claude Code, `/mcp` muestra `flow` conectado. Pregunta cosas como «¿cuánto gasté en comida este mes?».

Herramientas:

| Herramienta | Permiso | Qué hace |
| --- | --- | --- |
| `list_accounts` | lectura | Cuentas con su saldo (sin pendientes) |
| `list_categories` | lectura | Categorías |
| `search_transactions` | lectura | Busca por texto, fechas, cuenta, categoría, tipo o pendientes |
| `spending_summary` | lectura | Ingresos/gastos por moneda, agrupados por categoría, cuenta o mes (sin transferencias) |
| `create_transaction` | escritura | Nuevo gasto o ingreso (moneda de la cuenta) |
| `create_transactions` | escritura | Hasta 100 gastos/ingresos de una vez (p. ej. de un extracto); los inválidos se saltan y se informan |
| `create_transfer` | escritura | Transferencia entre dos cuentas tuyas, igual que en la app; entre divisas, con el importe recibido |
| `create_account` | escritura | Nueva cuenta (tipo, divisa, emoji) con saldo inicial opcional |
| `update_transaction` | escritura | Cambia título, importe, cuenta, categoría, fecha, notas o pendiente |
| `confirm_transactions` | escritura | Marca pendientes como revisadas |
| `delete_transaction` | escritura | Manda a la papelera (se puede recuperar en la app); en una transferencia, ambos lados |
| `create_category` | escritura | Nueva categoría con emoji |
| `set_account_yield` | escritura | Tasa E.A. de una cuenta con rendimiento y palabras de sus correos de tasa |
| `set_account_balance` | escritura | Cuadra una cuenta con su saldo real (la diferencia como rendimiento o ajuste) |

Los cambios se escriben en `sync_entities` con el mismo formato que la app (`updated_by = 'mcp'`), así que llegan a la web y a los móviles. Las transferencias se pueden crear y borrar, pero se editan en la app. Cada token tiene sus permisos (`ingest_tokens.scopes`): un token de pagos no sirve para MCP ni al revés, y nadie puede ampliar los permisos de un token ya creado. Revócalo en la misma lista cuando quieras.

## Cuentas con rendimiento

Para cuentas que generan intereses (Cajitas de Nu, cuentas de ahorro, Lulo Pro…), edita la cuenta en la web (*Cuentas y categorías*) y activa **Genera rendimientos**:

- **Tasa efectiva anual** (E.A./APY), p. ej. `9,25`. Se guarda con su historial (`yield_rates`).
- **Correos de cambio de tasa**: palabras que deben aparecer todas, normalmente el dominio del banco y el producto (`nu.com.co, Cajitas`). Cuando el script de Gmail reenvía un correo así («la tasa de tus Cajitas se mantiene en 9,25 % E.A.»), la tasa se actualiza en todas las cuentas con esas palabras (p. ej. varias Cajitas) desde la fecha del correo y aparece en *Actividad reciente*. Si el correo menciona varios productos, gana la tasa más cercana al nombre del producto, y las de «hasta X %» se descartan.

Cada día (06:07 UTC, con `pg_cron`) la función `accrue_yields()` calcula el interés del saldo confirmado con capitalización diaria, `saldo × ((1 + tasa)^(1/365) − 1)`, y lo acumula en **un movimiento «Rendimientos» por cuenta y mes** (categoría *Rendimientos*, que se crea sola). Si `pg_cron` no se pudo activar en la migración, actívalo en *Database › Extensions* y vuelve a ejecutar el bloque final de `20261220020000_account_yields.sql`; mientras tanto, la web pone al día los intereses cada vez que la abres.

Como es una estimación, puedes **cuadrar con el saldo real**: *Actualizar saldo* en el diálogo de la cuenta, o pídeselo a Claude («mi Nu tiene 5.230.400»). Si la diferencia es positiva y la cuenta tiene rendimiento, se suma a los rendimientos del mes; si no, se apunta como ajuste de saldo.

Si actualizas desde una versión anterior, vuelve a copiar `FlowGmailSync.gs` (su búsqueda ahora incluye *tasa*, *rendimiento*, *intereses*), o añade esas palabras a tu `FLOW_QUERY`.

## Reglas de importación (web › Pagos automáticos)

- **Cuenta por defecto** para pagos sin cuenta.
- **Tarjeta → cuenta**: `"BBVA Visa"` o `"1234"` (últimos dígitos) → cuenta de Flow. También acepta el remitente del correo (`"paycash.com.co"` → People Pass) para bancos que no muestran la tarjeta. La IA recibe estas pistas y tus cuentas para elegir la cuenta, y no importa como gasto lo que solo mueve tu propia plata (transferencias entre tus cuentas, pagos de tus tarjetas).
- Un `$` sin más no es dólar: en Colombia, México, Argentina, Chile… es la moneda local, así que se usa la de la cuenta. Solo `US$`/`USD` cuentan como dólares.
- **Comercio → categoría**: `"mercadona"` → *Supermercado*.
- **Marcar como pendientes**: las transacciones importadas llegan como *pendientes* para que las confirmes (en la app: *Transacciones pendientes*; en la web: *Por revisar*). Las pendientes no cuentan en el saldo.
- **Ventana anti-duplicados**: un pago con el mismo importe dentro de esa ventana que aún no venga de la misma fuente se considera el mismo (Apple Pay + e-mail del banco, o uno que hayas apuntado a mano).
- **Actividad reciente**: registro de todo lo recibido (importado, duplicado, ignorado o error).

## Limitaciones conocidas

- Se sincronizan cuentas, categorías, etiquetas y transacciones. Presupuestos, recurrentes, filtros guardados, adjuntos (archivos) y preferencias siguen siendo locales a cada dispositivo.
- En la web se pueden crear/editar/borrar gastos e ingresos; las transferencias se ven pero se editan desde la app.
- Si el pago es en otra divisa que la de la cuenta, se guarda el importe original marcado como pendiente con una nota para que lo revises.
- Resolución de conflictos: gana la última versión subida a la nube.
