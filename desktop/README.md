# Flow para escritorio

La misma app de finanzas personales que la web y el móvil, escrita **entera en
Rust** con [egui/eframe](https://github.com/emilk/egui) 0.38 y
[fastframe](https://fastframe.dev/) (v0.20.0). Habla con el mismo proyecto de
Supabase que las otras versiones, así que cuentas, categorías y transacciones
se sincronizan entre todas.

La interfaz está en **español** por defecto y pasa a **inglés** cuando el
idioma del sistema no es español.

## Qué incluye

- **Acceso**: correo y contraseña, recuperar contraseña, cambiar contraseña
  (con el código de reautenticación cuando el servidor lo pide). El token de
  sesión se guarda en el llavero del sistema (`keyring`) y, si no hay llavero,
  en un archivo con permisos 0600.
- **Sincronización** con `sync_entities` / `push_changes`: cada ~20 s y al
  volver a enfocar la ventana. Fusión por `rev` y gestión de conflictos igual
  que en la web; el JSON escrito tiene la misma forma que el de web y móvil.
- **Resumen**: ingresos, gastos, ahorro y tendencias por moneda (nunca se suman
  monedas distintas). Las transferencias, los intereses de rendimiento
  (`flow:yield`) y los ajustes de saldo no cuentan como ingreso ni gasto.
- **Transacciones**: lista con búsqueda, filtros y ordenación; crear, editar,
  borrar, confirmar pendientes.
- **Cuentas y categorías**: cuentas agrupadas en Disponible / Ahorro e
  inversión / Crédito y préstamos con subtotales (las deudas se muestran en
  positivo), rendimientos (tasas y devengo), «Actualizar saldo» (RPC
  `set_account_balance`), categorías sugeridas.
- **Pagos automáticos**: ajustes de ingesta, reglas por tarjeta y comercio,
  tokens (incluido el comando para el MCP de Claude), registro de actividad y
  ajustes de IA (clave, modelos, capacidades).
- **Bandeja del sistema** y **notificaciones** de pagos nuevos pendientes;
  cerrar la ventana la oculta en la bandeja. **Una sola instancia**: abrir la
  app otra vez muestra la ventana existente.
- Tema claro / oscuro / sistema.
- **Atajos**: `N` nueva transacción, `/` buscar, `1`–`4` páginas, `?` ayuda,
  `Esc` cerrar.
- **Modo demo** sin servidor: `flow --demo` (o `FLOW_DEMO=1`).

## Compilar y ejecutar

Hace falta **Rust 1.98 o superior** (lo exige fastframe):

```sh
rustup update stable
cd desktop
cargo run --release
```

### Windows (PowerShell)

```powershell
rustup update stable
cd desktop
$env:FLOW_CLOUD_ANON_KEY = "<clave pública anon>"   # opcional, ver abajo
cargo run --release
```

El binario queda en `desktop\target\release\flow.exe`. Necesita las
herramientas de compilación de Visual Studio (C++) que pide `rustup`.

### macOS

```sh
rustup update stable
cd desktop && cargo run --release
```

### Linux / WSL

```sh
sudo apt install build-essential libxkbcommon-dev libwayland-dev libxcb1-dev libx11-dev
rustup update stable
cd desktop && cargo run --release
```

En WSL2 hace falta WSLg (Windows 11 o Windows 10 reciente) para abrir la
ventana. Sin bandeja ni D-Bus la app funciona igual, solo sin icono de bandeja.

## Configurar la URL y la clave

La URL del proyecto va por defecto al de Flow. La clave pública (anon) **no está
en el repositorio**. Hay dos formas de darla:

1. **En tiempo de compilación**: variables `FLOW_CLOUD_URL` y
   `FLOW_CLOUD_ANON_KEY` al ejecutar `cargo build`.
2. **Al abrir la app**: si no está compilada, la pantalla de ajustes del primer
   arranque pide URL y clave y las guarda en la carpeta de configuración del
   sistema (`flow/settings.json`). Ahí mismo se pueden cambiar después.

## Binarios con GitHub Actions

`.github/workflows/desktop.yaml` compila Linux, macOS y Windows en ejecutores de
GitHub y sube cada binario como artefacto. Solo se lanza a mano (*Run
workflow*). Para incluir la clave en el binario, define el secreto
`FLOW_CLOUD_ANON_KEY` (y, si quieres, la variable `FLOW_CLOUD_URL`).

## Iconos

Los iconos de la interfaz salen de una versión reducida de Material Symbols
(`assets/`). Los iconos de cuentas y categorías que no estén en ella se ven como
iniciales; para verlos todos, copia la fuente completa
`MaterialSymbolsRounded.ttf` en la carpeta de configuración de la app.

## Pruebas y calidad

```sh
cargo test
cargo clippy --all-targets -- -D warnings
cargo fmt --check
```

## Entrar con Google

El botón «Continuar con Google» abre el navegador; al terminar, Supabase lo
devuelve a `http://127.0.0.1:53682/callback`, donde la app recoge el código y
lo canjea con PKCE (el secreto nunca sale del equipo).

Hace falta añadir una vez esta dirección en Supabase › Authentication › URL
Configuration › Redirect URLs:

```
http://127.0.0.1:53682/**
```

Si falta, Supabase manda el navegador a la web de Flow y la app avisa a los
cinco minutos (o al pulsar «Cancelar»).

## Limitaciones

- Sin Realtime por websocket: se sondea cada ~20 s y al enfocar la ventana.
- Sin escanear recibos (atajo `R`) ni panel lateral de edición: se edita en
  un diálogo.
- Fechas y horas se escriben como texto (`AAAA-MM-DD`, `HH:MM`).
- El formato de moneda es una aproximación sencilla a CLDR (COP sin decimales,
  como en la web).
- La bandeja y las notificaciones dependen del sistema (en Linux, de D-Bus y de
  un entorno con bandeja) y no se han podido probar en una sesión sin pantalla.
