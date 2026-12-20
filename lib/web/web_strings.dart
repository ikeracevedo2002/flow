import "dart:ui";

/// Tiny i18n for the web companion (Spanish / English). The mobile app's
/// FlowLocalizations depends on native-only services, so it isn't reused.
class S {
  static final bool _es =
      PlatformDispatcher.instance.locale.languageCode == "es";

  static bool get isSpanish => _es;

  static String get(String key) =>
      (_es ? _strings[key]?.$1 : _strings[key]?.$2) ?? key;

  static const Map<String, (String, String)> _strings = {
    "appName": ("Flow", "Flow"),
    "signIn": ("Iniciar sesión", "Sign in"),
    "signUp": ("Crear cuenta", "Create account"),
    "signOut": ("Cerrar sesión", "Sign out"),
    "continueGoogle": ("Continuar con Google", "Continue with Google"),
    "orEmail": ("o con correo", "or with e-mail"),
    "forgotPassword": ("¿Olvidaste tu contraseña?", "Forgot your password?"),
    "resetSent": (
      "Te hemos enviado un enlace para restablecer la contraseña.",
      "We've sent you a link to reset your password.",
    ),
    "newPassword": ("Nueva contraseña", "New password"),
    "email": ("Correo electrónico", "E-mail"),
    "password": ("Contraseña", "Password"),
    "confirmEmail": (
      "Revisa tu correo para confirmar la cuenta.",
      "Check your inbox to confirm your account.",
    ),
    "signInHint": (
      "Usa la misma cuenta que en la app (Ajustes › Flow Cloud).",
      "Use the same account as in the app (Preferences › Flow Cloud).",
    ),
    "overview": ("Resumen", "Overview"),
    "transactions": ("Transacciones", "Transactions"),
    "automation": ("Pagos automáticos", "Automatic payments"),
    "accounts": ("Cuentas", "Accounts"),
    "thisMonth": ("Este mes", "This month"),
    "income": ("Ingresos", "Income"),
    "expense": ("Gastos", "Expenses"),
    "total": ("Total", "Total"),
    "pendingReview": ("Por revisar", "To review"),
    "pendingReviewHint": (
      "Pagos importados automáticamente pendientes de confirmar",
      "Automatically imported payments waiting for confirmation",
    ),
    "all": ("Todas", "All"),
    "autoImported": ("Automáticas", "Automatic"),
    "search": ("Buscar", "Search"),
    "newTransaction": ("Nueva transacción", "New transaction"),
    "editTransaction": ("Editar transacción", "Edit transaction"),
    "title": ("Título", "Title"),
    "amount": ("Importe", "Amount"),
    "account": ("Cuenta", "Account"),
    "category": ("Categoría", "Category"),
    "noCategory": ("Sin categoría", "No category"),
    "date": ("Fecha", "Date"),
    "notes": ("Notas", "Notes"),
    "pending": ("Pendiente", "Pending"),
    "save": ("Guardar", "Save"),
    "cancel": ("Cancelar", "Cancel"),
    "delete": ("Eliminar", "Delete"),
    "confirm": ("Confirmar", "Confirm"),
    "conflict": (
      "Se modificó en otro dispositivo. Se recargaron los datos, inténtalo de nuevo.",
      "Changed on another device. Data reloaded, please try again.",
    ),
    "noAccounts": (
      "Aún no hay cuentas. Créalas en Cuentas y categorías, o conecta Flow Cloud en la app del móvil.",
      "No accounts yet. Create them in Accounts & categories, or connect Flow Cloud in the phone app.",
    ),
    "noTransactions": ("No hay transacciones", "No transactions"),
    "transferReadOnly": (
      "Las transferencias se editan desde la app.",
      "Transfers can be edited in the app.",
    ),
    "ingestSettings": ("Reglas de importación", "Import rules"),
    "defaultAccount": ("Cuenta por defecto", "Default account"),
    "markPending": (
      "Marcar como pendientes para revisar",
      "Mark as pending for review",
    ),
    "dedupeWindow": (
      "Ventana anti-duplicados (horas)",
      "Duplicate window (hours)",
    ),
    "merchantRules": ("Comercio → categoría", "Merchant → category"),
    "merchantContains": ("Si el comercio contiene", "If merchant contains"),
    "cardAccounts": ("Tarjeta → cuenta", "Card → account"),
    "cardName": (
      "Nombre de tarjeta o últimos 4 dígitos",
      "Card name or last 4 digits",
    ),
    "add": ("Añadir", "Add"),
    "saved": ("Guardado", "Saved"),
    "tokens": ("Tokens de acceso", "Access tokens"),
    "createToken": ("Crear token", "Create token"),
    "tokenName": ("Nombre (p. ej. Gmail)", "Name (e.g. Gmail)"),
    "tokenCreated": (
      "Copia el token ahora, no se volverá a mostrar:",
      "Copy the token now, it won't be shown again:",
    ),
    "revoke": ("Revocar", "Revoke"),
    "revoked": ("Revocado", "Revoked"),
    "lastUsed": ("Último uso", "Last used"),
    "never": ("nunca", "never"),
    "activity": ("Actividad reciente", "Recent activity"),
    "noActivity": ("Todavía no ha llegado ningún pago", "No payments yet"),
    "setup": ("Configuración", "Setup"),
    "applePaySetup": ("Apple Pay (iPhone)", "Apple Pay (iPhone)"),
    "applePaySteps": (
      "1. En la app Flow: Ajustes › Flow Cloud › activa «Apple Pay a la nube».\n"
          "2. Atajos › Automatización › Nueva › Transacción: elige tus tarjetas, «Ejecutar inmediatamente».\n"
          "3. Acción «Log Card Payment» (Flow): Importe = Entrada › Importe, Comercio = Entrada › Comercio, Tarjeta = Entrada › Tarjeta o pase.",
      "1. In the Flow app: Preferences › Flow Cloud › enable “Apple Pay to the cloud”.\n"
          "2. Shortcuts › Automation › New › Transaction: pick your cards, “Run Immediately”.\n"
          "3. Action “Log Card Payment” (Flow): Amount = Input › Amount, Merchant = Input › Merchant, Card = Input › Card or Pass.",
    ),
    "gmailSetup": ("Gmail", "Gmail"),
    "gmailSteps": (
      "1. Crea un token arriba.\n"
          "2. Abre script.google.com › Nuevo proyecto y pega integrations/gmail/FlowGmailSync.gs del repositorio.\n"
          "3. Propiedades del script: FLOW_ENDPOINT (abajo) y FLOW_TOKEN. Ejecuta setup() una vez y autoriza.\n"
          "4. Cada 5 minutos se leerán los avisos de pago de tu banco.",
      "1. Create a token above.\n"
          "2. Open script.google.com › New project and paste integrations/gmail/FlowGmailSync.gs from the repository.\n"
          "3. Script properties: FLOW_ENDPOINT (below) and FLOW_TOKEN. Run setup() once and authorize.\n"
          "4. Bank payment notifications will be read every 5 minutes.",
    ),
    "claudeSetup": ("Claude (MCP)", "Claude (MCP)"),
    "claudeSteps": (
      "1. Crea un token de tipo «Claude» abajo (solo lectura o lectura y escritura).\n"
          "2. Copia el comando que aparece y ejecútalo en tu terminal: Claude Code tendrá acceso a Flow.\n"
          "3. Pregúntale cosas como «¿cuánto gasté en comida este mes?» o «confirma los pagos pendientes de Mercadona».",
      "1. Create a “Claude” token below (read-only or read & write).\n"
          "2. Copy the command shown and run it in your terminal: Claude Code gets access to Flow.\n"
          "3. Ask things like “how much did I spend on food this month?” or “confirm the pending Mercadona payments”.",
    ),
    "tokenKind": ("Para qué es", "What it's for"),
    "tokenKind.ingest": (
      "Pagos (Apple Pay, Gmail, API)",
      "Payments (Apple Pay, Gmail, API)",
    ),
    "tokenKind.claudeRead": ("Claude · solo lectura", "Claude · read-only"),
    "tokenKind.claudeWrite": (
      "Claude · lectura y escritura",
      "Claude · read & write",
    ),
    "tokenKind.claudeWriteHint": (
      "Claude podrá crear, editar y borrar transacciones y crear categorías.",
      "Claude will be able to create, edit and delete transactions and create categories.",
    ),
    "claudeCommand": (
      "Ejecuta esto en tu terminal para conectar Claude Code:",
      "Run this in your terminal to connect Claude Code:",
    ),
    "yield.earns": ("Genera rendimientos", "Earns interest"),
    "yield.earnsHint": (
      "Flow suma cada día los intereses en un movimiento «Rendimientos» por mes.",
      "Flow adds the interest every day, in one “Rendimientos” transaction per month.",
    ),
    "yield.rate": ("Tasa efectiva anual", "Effective annual rate"),
    "yield.invalidRate": (
      "Escribe la tasa, p. ej. 9,25",
      "Enter the rate, e.g. 9.25",
    ),
    "yield.since": ("Desde el {date} · {source}", "Since {date} · {source}"),
    "yield.source.manual": ("puesta a mano", "set by hand"),
    "yield.source.email": ("leída de un correo", "read from an e-mail"),
    "yield.source.mcp": ("puesta por Claude", "set by Claude"),
    "yield.source.null": ("", ""),
    "yield.keywords": ("Correos de cambio de tasa", "Rate-change e-mails"),
    "yield.keywordsHint": (
      "Palabras que deben aparecer todas, separadas por comas: el dominio del banco y el nombre del producto. El script de Gmail actualizará la tasa sola.",
      "Words that must all appear, comma-separated: the bank's domain and the product name. The Gmail script will update the rate by itself.",
    ),
    "balance.update": ("Actualizar saldo", "Update balance"),
    "balance.current": (
      "Saldo de {account} en Flow: {amount}",
      "{account}'s balance in Flow: {amount}",
    ),
    "balance.real": (
      "Saldo real (el que muestra tu banco)",
      "Real balance (as your bank shows it)",
    ),
    "balance.invalid": ("Escribe un número", "Enter a number"),
    "balance.asInterest": (
      "La diferencia son rendimientos",
      "The difference is interest",
    ),
    "balance.asInterestHint": (
      "Si no, se apunta como ajuste de saldo.",
      "Otherwise it's recorded as a balance update.",
    ),
    "balance.unchanged": (
      "El saldo ya cuadraba",
      "The balance already matched",
    ),
    "balance.recorded.interest": (
      "{amount} sumados a los rendimientos del mes",
      "{amount} added to this month's interest",
    ),
    "balance.recorded.balance_update": (
      "Ajuste de saldo de {amount}",
      "Balance update of {amount}",
    ),
    "endpoints": ("Endpoints", "Endpoints"),
    "copy": ("Copiar", "Copy"),
    "copied": ("Copiado", "Copied"),
    "error": ("Error", "Error"),
    "none": ("Ninguna", "None"),
    "ai.title": (
      "IA para leer e-mails bancarios",
      "AI for reading bank e-mails",
    ),
    "ai.description": (
      "Cuando las reglas no entienden un e-mail del banco, Flow se lo pasa a un modelo de OpenCode Go con tu propia API key. Se prueba el modelo principal y, si falla, el de respaldo.",
      "When the rules can't understand a bank e-mail, Flow passes it to an OpenCode Go model using your own API key. The primary model is tried first and, if it fails, the fallback one.",
    ),
    "ai.apiKey": ("API key de OpenCode Go", "OpenCode Go API key"),
    "ai.apiKeyPlaceholder": ("Pega aquí tu API key", "Paste your API key here"),
    "ai.noKey": (
      "Sin key, solo se usan las reglas.",
      "Without a key, only the rules are used.",
    ),
    "ai.keyStored": (
      "Key guardada (termina en {hint}). Por seguridad no se puede volver a ver; pega otra para cambiarla.",
      "Key saved (ends in {hint}). For security it can't be shown again; paste another one to replace it.",
    ),
    "ai.saveKey": ("Guardar key", "Save key"),
    "ai.removeKey": ("Quitar key", "Remove key"),
    "ai.getKey": ("Conseguir una key", "Get a key"),
    "ai.keySaved": ("API key guardada", "API key saved"),
    "ai.keyRemoved": ("API key eliminada", "API key removed"),
    "ai.saved": ("Guardado", "Saved"),
    "ai.error": ("Error", "Error"),
    "ai.primaryModel": ("Modelo principal", "Primary model"),
    "ai.fallbackModel": ("Modelo de respaldo", "Fallback model"),
    "ai.default": ("predeterminado", "default"),
    "ai.highReasoning": ("razonamiento alto", "high reasoning"),
    "ai.notInCatalog": (
      "Este modelo ya no está en OpenCode Go o no analiza imágenes; elige otro.",
      "This model is no longer on OpenCode Go or can't read images; pick another one.",
    ),
    "ai.imageOnly": (
      "Solo se muestran modelos que analizan imágenes. Se usa razonamiento alto cuando el modelo lo admite.",
      "Only models that can analyze images are listed. High reasoning is used when the model supports it.",
    ),
    "ai.modelsError": (
      "No se pudo cargar la lista de modelos de OpenCode Go.",
      "Couldn't load the OpenCode Go model list.",
    ),
    "ai.retry": ("Reintentar", "Retry"),
    "ai.capabilities": ("Qué puede hacer la IA", "What the AI can do"),
    "ai.cap.createTransactions": ("Crear transacciones", "Create transactions"),
    "ai.cap.createTransactions.hint": (
      "Lee los e-mails que las reglas no entienden y los tickets en foto, y añade los pagos.",
      "Reads e-mails the rules can't understand and receipt photos, and adds the payments.",
    ),
    "ai.cap.assignCategories": ("Asignar categorías", "Assign categories"),
    "ai.cap.assignCategories.hint": (
      "Elige una de tus categorías cuando ninguna regla de comercio aplica.",
      "Picks one of your categories when no merchant rule applies.",
    ),
    "ai.cap.createCategories": ("Crear categorías", "Create categories"),
    "ai.cap.createCategories.hint": (
      "Si el pago no encaja en ninguna de tus categorías, crea una nueva.",
      "If the payment fits none of your categories, creates a new one.",
    ),
    "ai.cap.requires": (
      "Necesita «{name}» activado.",
      "Needs “{name}” turned on.",
    ),
    "receipt.scan": ("Escanear ticket", "Scan receipt"),
    "receipt.scanDescription": (
      "Haz una foto de un ticket y la IA lo añade como gasto",
      "Take a photo of a receipt and AI adds it as an expense",
    ),
    "receipt.title": ("Leer ticket con IA", "Read receipt with AI"),
    "receipt.takePhoto": ("Hacer foto", "Take photo"),
    "receipt.pickPhoto": ("Elegir de la galería", "Choose from gallery"),
    "receipt.note": ("Nota (opcional)", "Note (optional)"),
    "receipt.notePlaceholder": (
      "p. ej. cena con amigos",
      "e.g. dinner with friends",
    ),
    "receipt.read": ("Leer ticket", "Read receipt"),
    "receipt.reading": (
      "Leyendo el ticket… puede tardar unos segundos.",
      "Reading the receipt… this can take a few seconds.",
    ),
    "receipt.retry": ("Reintentar", "Retry"),
    "receipt.cancel": ("Cancelar", "Cancel"),
    "receipt.done": ("Hecho", "Done"),
    "receipt.imported": (
      "Añadido como transacción en Flow.",
      "Added to Flow as a transaction.",
    ),
    "receipt.duplicate": (
      "Ya estaba registrado (p. ej. por Apple Pay o Gmail); se ha vinculado con ese movimiento.",
      "It was already recorded (e.g. from Apple Pay or Gmail) and has been linked to it.",
    ),
    "receipt.ignored": (
      "No parece un ticket legible. Prueba con otra foto, más cerca y con buena luz.",
      "This doesn't look like a readable receipt. Try another photo, closer and with good light.",
    ),
    "receipt.noKey": (
      "Primero guarda tu API key de OpenCode Go en el apartado de Inteligencia artificial.",
      "First save your OpenCode Go API key in the Artificial intelligence section.",
    ),
    "receipt.error": ("No se pudo leer", "Couldn't read it"),
    "receipt.disabled": (
      "La IA tiene desactivado «Crear transacciones». Actívalo en el apartado de Inteligencia artificial.",
      "“Create transactions” is turned off for the AI. Turn it on in the Artificial intelligence section.",
    ),
    "receipt.createdCategory": (
      "La IA ha creado la categoría «{name}».",
      "The AI created the category “{name}”.",
    ),
    "invalidAmount": ("Importe no válido", "Invalid amount"),
    "pendingHint": (
      "No cuenta en los saldos hasta que lo confirmes",
      "Not counted in balances until you confirm it",
    ),
    "netWorth": ("Patrimonio", "Net worth"),
    "incomeThisMonth": ("Ingresos del mes", "Income this month"),
    "expenseThisMonth": ("Gastos del mes", "Spending this month"),
    "savedThisMonth": ("Ahorrado este mes", "Saved this month"),
    "savingsRate": ("{rate} de tus ingresos", "{rate} of your income"),
    "vsLastMonth": ("vs. mes pasado", "vs. last month"),
    "pendingCount": (
      "{count} transacciones pendientes de revisar",
      "{count} transactions waiting for review",
    ),
    "review": ("Revisar", "Review"),
    "cashflow": ("Flujo de caja", "Cash flow"),
    "last12Months": ("Últimos 12 meses", "Last 12 months"),
    "noData": ("Sin datos todavía", "No data yet"),
    "spendingByCategory": ("Gastos por categoría", "Spending by category"),
    "other": ("Otras", "Other"),
    "recentActivity": ("Actividad reciente", "Recent activity"),
    "seeAll": ("Ver todo", "See all"),
    "accountType.debit": ("Débito", "Debit"),
    "accountType.savings": ("Ahorro", "Savings"),
    "accountType.creditLine": ("Crédito", "Credit"),
    "accountType.loan": ("Préstamo", "Loan"),
    "accountType.asset": ("Activo", "Asset"),
    "accountType.other": ("Otra", "Other"),
    "searchHint": (
      "Buscar por título, categoría, cuenta o importe",
      "Search by title, category, account or amount",
    ),
    "period.thisMonth": ("Este mes", "This month"),
    "period.lastMonth": ("Mes pasado", "Last month"),
    "period.last30Days": ("Últimos 30 días", "Last 30 days"),
    "period.last90Days": ("Últimos 90 días", "Last 90 days"),
    "period.thisYear": ("Este año", "This year"),
    "period.all": ("Todo", "All time"),
    "period.custom": ("Personalizado…", "Custom…"),
    "allAccounts": ("Todas las cuentas", "All accounts"),
    "allCategories": ("Todas las categorías", "All categories"),
    "clearFilters": ("Quitar filtros", "Clear filters"),
    "exportCsv": ("Exportar CSV", "Export CSV"),
    "exported": ("CSV descargado", "CSV downloaded"),
    "count": ("{count} transacciones", "{count} transactions"),
    "net": ("Neto", "Net"),
    "selected": ("{count} seleccionadas", "{count} selected"),
    "confirmSelected": ("Confirmar", "Confirm"),
    "changeCategory": ("Cambiar categoría", "Change category"),
    "deleteSelected": ("Eliminar", "Delete"),
    "deleteConfirm": (
      "¿Eliminar {count} transacciones? Irán a la papelera de la app.",
      "Delete {count} transactions? They'll go to the app's trash bin.",
    ),
    "deselect": ("Deseleccionar", "Deselect"),
    "source.applePay": ("Apple Pay", "Apple Pay"),
    "source.email": ("E-mail", "E-mail"),
    "source.auto": ("Importada", "Imported"),
    "transfer": ("Transferencia", "Transfer"),
    "close": ("Cerrar", "Close"),
    "theme.system": ("Sistema", "System"),
    "theme.light": ("Claro", "Light"),
    "theme.dark": ("Oscuro", "Dark"),
    "shortcuts": ("Atajos de teclado", "Keyboard shortcuts"),
    "shortcut.new": ("Nueva transacción", "New transaction"),
    "shortcut.scan": ("Escanear ticket", "Scan receipt"),
    "shortcut.search": ("Buscar", "Search"),
    "shortcut.navigate": (
      "Ir a Resumen / Transacciones / Cuentas / Automático",
      "Go to Overview / Transactions / Accounts / Automation",
    ),
    "shortcut.save": ("Guardar formulario", "Save form"),
    "shortcut.close": ("Cerrar panel o diálogo", "Close panel or dialog"),
    "shortcut.help": ("Mostrar esta ayuda", "Show this help"),
    "greeting.morning": ("Buenos días", "Good morning"),
    "greeting.afternoon": ("Buenas tardes", "Good afternoon"),
    "greeting.evening": ("Buenas noches", "Good evening"),
    "accountsAndCategories": ("Cuentas y categorías", "Accounts & categories"),
    "accountsHint": (
      "Se sincronizan con la app de Flow",
      "Synced with the Flow app",
    ),
    "categories": ("Categorías", "Categories"),
    "categoriesHint": (
      "Para clasificar gastos e ingresos",
      "To sort spending and income",
    ),
    "newAccount": ("Nueva cuenta", "New account"),
    "editAccount": ("Editar cuenta", "Edit account"),
    "newCategory": ("Nueva categoría", "New category"),
    "editCategory": ("Editar categoría", "Edit category"),
    "noAccountsYet": ("Aún no hay cuentas", "No accounts yet"),
    "noCategoriesYet": ("Aún no hay categorías", "No categories yet"),
    "addSuggestedCategories": (
      "Añadir las {count} categorías sugeridas",
      "Add the {count} suggested categories",
    ),
    "name": ("Nombre", "Name"),
    "currency": ("Moneda", "Currency"),
    "currencyLocked": (
      "Tiene transacciones: no se puede cambiar",
      "It has transactions: can't be changed",
    ),
    "type": ("Tipo", "Type"),
    "icon": ("Icono", "Icon"),
    "emoji": ("O un emoji", "Or an emoji"),
    "excludeFromTotal": (
      "Excluir del patrimonio total",
      "Exclude from total balance",
    ),
    "excludedFromTotal": ("fuera del total", "not in total"),
    "archive": ("Archivada", "Archived"),
    "archiveHint": (
      "Se oculta al elegir cuenta, pero conserva su historial",
      "Hidden when picking an account, history is kept",
    ),
    "archived": ("archivada", "archived"),
    "nameRequired": ("Escribe un nombre", "Enter a name"),
    "nameTaken": ("Ya existe una con ese nombre", "That name is already used"),
    "invalidCurrency": (
      "Usa un código de 3 letras, p. ej. EUR",
      "Use a 3-letter code, e.g. EUR",
    ),
    "setup.title": (
      "Empieza creando tus cuentas",
      "Start by creating your accounts",
    ),
    "setup.subtitle": (
      "Las sugeridas son las mismas que ofrece la app, así no se duplican al conectarla.",
      "The suggestions match the app's, so nothing is duplicated when you connect it.",
    ),
    "setup.create": ("Crear", "Create"),
    "setup.manual": ("Crear una cuenta a mano", "Create an account manually"),
    "password.create": ("Crear contraseña", "Create a password"),
    "password.change": ("Cambiar contraseña", "Change password"),
    "password.createHint": (
      "Así también podrás entrar con {email} y esta contraseña, además de con Google. Es la misma cuenta.",
      "You'll also be able to sign in with {email} and this password, besides Google. It's the same account.",
    ),
    "password.changeHint": (
      "Para entrar con {email} y contraseña. Google sigue funcionando igual.",
      "To sign in with {email} and a password. Google keeps working too.",
    ),
    "password.methods": ("Formas de entrar", "Sign-in methods"),
    "password.methodEmail": ("Correo y contraseña", "E-mail and password"),
    "password.repeat": ("Repite la contraseña", "Repeat the password"),
    "password.tooShort": ("Al menos 8 caracteres", "At least 8 characters"),
    "password.mismatch": (
      "Las contraseñas no coinciden",
      "Passwords don't match",
    ),
    "password.same": (
      "Es igual a la actual; elige otra",
      "It's the same as the current one; pick another",
    ),
    "password.weak": (
      "Demasiado débil: usa más caracteres, números o símbolos",
      "Too weak: use more characters, numbers or symbols",
    ),
    "password.codeSent": (
      "Por seguridad, te hemos enviado un código a tu correo. Escríbelo para confirmar.",
      "For security, we've e-mailed you a code. Enter it to confirm.",
    ),
    "password.code": ("Código del correo", "Code from the e-mail"),
    "password.codeRequired": (
      "Escribe el código del correo",
      "Enter the code from the e-mail",
    ),
    "password.saved": (
      "Contraseña guardada. Ya puedes entrar con correo y contraseña.",
      "Password saved. You can now sign in with e-mail and password.",
    ),
    "login.invalid": (
      "Correo o contraseña incorrectos. Si creaste la cuenta con Google, entra con Google y crea una contraseña desde tu perfil, o usa «¿Olvidaste tu contraseña?».",
      "Wrong e-mail or password. If you signed up with Google, sign in with Google and create a password from your profile, or use “Forgot your password?”.",
    ),
    "login.exists": (
      "Ya hay una cuenta con ese correo (quizá con Google). Entra con Google o usa «¿Olvidaste tu contraseña?» para ponerle una.",
      "There's already an account with that e-mail (maybe with Google). Sign in with Google, or use “Forgot your password?” to set one.",
    ),
  };
}
