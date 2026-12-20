//! El hilo de fondo que habla con Flow Cloud: sincroniza cada ~20 s (y cuando
//! la interfaz lo pide) y ejecuta las escrituras, sin bloquear nunca el
//! dibujado. La interfaz recibe copias baratas del almacén por un canal.

use std::sync::Arc;
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel};
use std::thread::JoinHandle;
use std::time::Duration;

use serde_json::Value;

use crate::ai::{self, AiSettings, Capability, ModelInfo};
use crate::api::Remote;
use crate::error::{ApiError, StoreError};
use crate::i18n::Lang;
use crate::model::{IngestSettings, TokenKind};
use crate::presets::{ACCOUNT_PRESETS, CATEGORY_PRESETS, glyph_icon_code};
use crate::store::{
    AccountSpec, CloudStore, TransactionSpec, create_access_token, ingest_events, ingest_tokens,
    load_ingest_settings, revoke_ingest_token, save_ingest_settings,
};

/// Cada cuánto se sincroniza sin que nadie lo pida.
pub const REFRESH_EVERY: Duration = Duration::from_secs(20);

/// Cambios de rendimiento que acompañan al guardado de una cuenta.
#[derive(Clone, Debug, PartialEq)]
pub struct YieldEdit {
    /// Genera rendimientos.
    pub enabled: bool,
    /// Tasa efectiva anual en %.
    pub annual_rate: Option<f64>,
    /// Palabras de los correos de cambio de tasa.
    pub email_keywords: Vec<String>,
}

/// Una escritura que pide la interfaz.
#[derive(Clone, Debug)]
pub enum Job {
    /// Crear o editar una transacción.
    SaveTransaction(TransactionSpec),
    /// Mandar transacciones a la papelera.
    DeleteTransactions(Vec<String>),
    /// Confirmar transacciones pendientes.
    ConfirmTransactions(Vec<String>),
    /// Cambiar la categoría de varias transacciones.
    SetCategory {
        /// Transacciones.
        uuids: Vec<String>,
        /// Nueva categoría (`None` = sin categoría).
        category: Option<String>,
    },
    /// Crear o editar una cuenta (y su rendimiento).
    SaveAccount {
        /// La cuenta.
        spec: AccountSpec,
        /// Rendimiento, si hay que tocarlo.
        yield_edit: Option<YieldEdit>,
    },
    /// Crear o editar una categoría.
    SaveCategory {
        /// uuid si se edita.
        uuid: Option<String>,
        /// Nombre.
        name: String,
        /// `iconCode`.
        icon_code: String,
    },
    /// Crear las cuentas y categorías sugeridas.
    QuickSetup {
        /// Moneda de las cuentas.
        currency: String,
        /// uuids de las cuentas sugeridas elegidas.
        accounts: Vec<String>,
        /// Añadir también las categorías.
        categories: bool,
        /// Idioma de los nombres.
        lang: Lang,
    },
    /// Añadir las categorías sugeridas que falten.
    AddSuggestedCategories(Lang),
    /// Actualizar el saldo de una cuenta.
    SetBalance {
        /// Cuenta.
        account: String,
        /// Saldo real.
        balance: f64,
        /// Si la diferencia son rendimientos (solo cuentas con rendimiento).
        as_interest: Option<bool>,
    },
    /// Cargar ajustes, tokens y actividad de la importación.
    LoadIngest,
    /// Guardar los ajustes de importación.
    SaveIngestSettings(IngestSettings),
    /// Crear un token de acceso.
    CreateToken {
        /// Nombre.
        name: String,
        /// Para qué.
        kind: TokenKind,
    },
    /// Revocar un token.
    RevokeToken(String),
    /// Cargar los ajustes de la IA.
    LoadAi,
    /// Guardar la API key (vacía = quitarla).
    SaveAiKey(String),
    /// Activar o desactivar una capacidad de la IA.
    SaveAiCapability {
        /// Ajustes actuales (para no pisar las otras capacidades).
        current: AiSettings,
        /// La capacidad.
        capability: Capability,
        /// Activada.
        enabled: bool,
    },
    /// Guardar los modelos de la IA.
    SaveAiModels {
        /// Principal.
        model: Option<String>,
        /// Respaldo.
        fallback: Option<String>,
    },
    /// Descargar el catálogo de modelos.
    FetchModels,
}

/// El resultado de un [`Job`].
#[derive(Clone, Debug)]
pub enum Done {
    /// Hecho.
    Ok,
    /// Resultado de `set_account_balance`.
    Balance(Value),
    /// Datos de la importación.
    Ingest {
        /// Ajustes.
        settings: IngestSettings,
        /// Tokens (filas de `ingest_tokens`).
        tokens: Vec<Value>,
        /// Actividad reciente.
        events: Vec<Value>,
    },
    /// Los ajustes de la IA.
    Ai(AiSettings),
    /// El catálogo de modelos.
    Models(Vec<ModelInfo>),
    /// Un token recién creado (único momento en que se ve).
    Token {
        /// El texto `flw_…`.
        token: String,
        /// Su tipo.
        kind: TokenKind,
    },
}

/// Por qué falló un [`Job`].
#[derive(Clone, Debug, PartialEq)]
pub enum Failure {
    /// Se modificó en otro dispositivo; ya se recargaron los datos.
    Conflict,
    /// Cualquier otro error, con su texto.
    Message(String),
    /// La sesión ya no es válida.
    SignedOut,
}

impl From<StoreError> for Failure {
    fn from(error: StoreError) -> Self {
        match error {
            StoreError::Conflict => Failure::Conflict,
            StoreError::Api(api) => api.into(),
        }
    }
}

impl From<ApiError> for Failure {
    fn from(error: ApiError) -> Self {
        match error {
            ApiError::NotSignedIn => Failure::SignedOut,
            other => Failure::Message(other.to_string()),
        }
    }
}

/// Lo que la interfaz recibe del hilo de fondo.
#[derive(Clone, Debug)]
pub enum Event {
    /// Una copia nueva de los datos.
    Store(Arc<CloudStore>),
    /// El resultado de un trabajo.
    Reply {
        /// Etiqueta que dio la interfaz al pedirlo.
        tag: u64,
        /// Resultado.
        result: Result<Done, Failure>,
    },
    /// Falló una sincronización (sin conexión…); se reintenta sola.
    SyncError(String),
    /// Una sincronización fue bien.
    Synced,
    /// La sesión caducó del todo: hay que volver a entrar.
    SignedOut,
}

enum Msg {
    Refresh,
    Job { tag: u64, job: Box<Job> },
    Stop,
}

/// El hilo de fondo y sus canales.
pub struct Worker {
    sender: Sender<Msg>,
    /// Lo que llega del hilo.
    pub events: Receiver<Event>,
    handle: Option<JoinHandle<()>>,
    next_tag: u64,
}

impl Worker {
    /// Arranca el hilo; `wake` se llama cada vez que hay algo que leer (para
    /// repintar la ventana).
    pub fn spawn(remote: Arc<dyn Remote>, every: Duration, wake: impl Fn() + Send + 'static) -> Self {
        let (sender, inbox) = channel();
        let (outbox, events) = channel();
        let handle = std::thread::Builder::new()
            .name("flow-sync".into())
            .spawn(move || run(remote, every, inbox, outbox, wake))
            .ok();
        Self { sender, events, handle, next_tag: 1 }
    }

    /// Pide una sincronización ya.
    pub fn refresh(&self) {
        let _ = self.sender.send(Msg::Refresh);
    }

    /// Encarga un trabajo; el resultado llega como [`Event::Reply`] con la etiqueta devuelta.
    pub fn submit(&mut self, job: Job) -> u64 {
        let tag = self.next_tag;
        self.next_tag += 1;
        let _ = self.sender.send(Msg::Job { tag, job: Box::new(job) });
        tag
    }
}

impl Drop for Worker {
    fn drop(&mut self) {
        let _ = self.sender.send(Msg::Stop);
        // No se espera al hilo: puede estar en mitad de una petición de red.
        drop(self.handle.take());
    }
}

fn run(
    remote: Arc<dyn Remote>,
    every: Duration,
    inbox: Receiver<Msg>,
    outbox: Sender<Event>,
    wake: impl Fn(),
) {
    let send = |event: Event| {
        let alive = outbox.send(event).is_ok();
        wake();
        alive
    };
    let mut store = CloudStore::new();
    let mut first = true;
    loop {
        match sync(&mut store, remote.as_ref(), first) {
            Ok(changed) => {
                if (changed || first) && !send(Event::Store(Arc::new(store.clone()))) {
                    return;
                }
                if !send(Event::Synced) {
                    return;
                }
                first = false;
            }
            Err(ApiError::NotSignedIn) => {
                send(Event::SignedOut);
                return;
            }
            Err(error) => {
                if !send(Event::SyncError(error.to_string())) {
                    return;
                }
            }
        }

        // Espera la próxima sincronización, atendiendo trabajos mientras tanto.
        let deadline = std::time::Instant::now() + every;
        loop {
            let left = deadline.saturating_duration_since(std::time::Instant::now());
            match inbox.recv_timeout(left) {
                Ok(Msg::Stop) | Err(RecvTimeoutError::Disconnected) => return,
                Err(RecvTimeoutError::Timeout) | Ok(Msg::Refresh) => break,
                Ok(Msg::Job { tag, job }) => {
                    let result = execute(&mut store, remote.as_ref(), *job);
                    let signed_out = result.as_ref().err() == Some(&Failure::SignedOut);
                    if !send(Event::Store(Arc::new(store.clone()))) || !send(Event::Reply { tag, result }) {
                        return;
                    }
                    if signed_out {
                        send(Event::SignedOut);
                        return;
                    }
                }
            }
        }
    }
}

fn sync(store: &mut CloudStore, remote: &dyn Remote, first: bool) -> Result<bool, ApiError> {
    let mut changed = store.refresh(remote)?;
    if first {
        // Suma los intereses que el trabajo diario aún no ha añadido.
        store.start_yields(remote);
        changed = true;
    }
    Ok(changed)
}

/// Ejecuta un trabajo contra el almacén y el servidor.
pub fn execute(store: &mut CloudStore, remote: &dyn Remote, job: Job) -> Result<Done, Failure> {
    match job {
        Job::SaveTransaction(spec) => {
            store.save_transaction(remote, &spec)?;
        }
        Job::DeleteTransactions(uuids) => store.delete_transactions(remote, &uuids)?,
        Job::ConfirmTransactions(uuids) => store.confirm_transactions(remote, &uuids)?,
        Job::SetCategory { uuids, category } => {
            store.update_transactions(remote, &uuids, |data| {
                data.insert("categoryUuid".into(), category.clone().map_or(Value::Null, Value::from));
            })?;
        }
        Job::SaveAccount { spec, yield_edit } => {
            let uuid = store.save_account(remote, &spec)?;
            if let Some(edit) = yield_edit {
                store.save_yield(remote, &uuid, edit.enabled, edit.annual_rate, &edit.email_keywords)?;
            }
        }
        Job::SaveCategory { uuid, name, icon_code } => {
            store.save_category(remote, uuid.as_deref(), &name, &icon_code)?;
        }
        Job::QuickSetup { currency, accounts, categories, lang } => {
            let mut order = 0;
            let mut items = Vec::new();
            for preset in ACCOUNT_PRESETS.iter().filter(|p| accounts.iter().any(|u| u == p.uuid)) {
                if store.with_name("account", preset.name(lang), None).is_some() {
                    continue;
                }
                let spec = AccountSpec {
                    uuid: preset.uuid.to_owned(),
                    name: preset.name(lang).to_owned(),
                    currency: currency.clone(),
                    kind: "debit".to_owned(),
                    icon_code: glyph_icon_code(preset.icon),
                    exclude_from_total: preset.exclude_from_total,
                    archived: false,
                    sort_order: Some(order),
                };
                order += 1;
                items.push((spec.uuid.clone(), store.account_json(&spec)));
            }
            store.save_all(remote, "account", items)?;
            if categories {
                add_suggested_categories(store, remote, lang)?;
            }
        }
        Job::AddSuggestedCategories(lang) => add_suggested_categories(store, remote, lang)?,
        Job::SetBalance { account, balance, as_interest } => {
            let result = store.set_account_balance(remote, &account, balance, as_interest)?;
            return Ok(Done::Balance(result));
        }
        Job::LoadIngest => {
            return Ok(Done::Ingest {
                settings: load_ingest_settings(remote)?,
                tokens: ingest_tokens(remote)?,
                events: ingest_events(remote)?,
            });
        }
        Job::SaveIngestSettings(settings) => save_ingest_settings(remote, &settings)?,
        Job::CreateToken { name, kind } => {
            let token = create_access_token(remote, &name, kind)?;
            return Ok(Done::Token { token, kind });
        }
        Job::RevokeToken(id) => revoke_ingest_token(remote, &id)?,
        Job::LoadAi => return Ok(Done::Ai(ai::load(remote)?)),
        Job::SaveAiKey(key) => ai::save_key(remote, &key)?,
        Job::SaveAiCapability { current, capability, enabled } => {
            ai::save_capability(remote, &current, capability, enabled)?;
        }
        Job::SaveAiModels { model, fallback } => {
            ai::save_models(remote, model.as_deref(), fallback.as_deref())?;
        }
        Job::FetchModels => return Ok(Done::Models(ai::fetch_models()?)),
    }
    Ok(Done::Ok)
}

/// Añade las categorías sugeridas que no existan ya (recrea las borradas, como la web).
fn add_suggested_categories(
    store: &mut CloudStore,
    remote: &dyn Remote,
    lang: Lang,
) -> Result<(), StoreError> {
    let items = CATEGORY_PRESETS
        .iter()
        .filter(|preset| store.row("category", Some(preset.uuid)).is_none_or(|row| row.deleted))
        .filter(|preset| store.with_name("category", preset.name(lang), None).is_none())
        .map(|preset| {
            (
                preset.uuid.to_owned(),
                store.category_json(preset.uuid, preset.name(lang), &glyph_icon_code(preset.icon)),
            )
        })
        .collect();
    store.save_all(remote, "category", items)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::demo::DemoRemote;

    fn wait_for(worker: &Worker, mut accept: impl FnMut(&Event) -> bool) -> Event {
        loop {
            let event = worker.events.recv_timeout(Duration::from_secs(5)).expect("el hilo no contestó");
            if accept(&event) {
                return event;
            }
        }
    }

    #[test]
    fn the_worker_syncs_then_serves_jobs_and_publishes_new_stores() {
        let remote = Arc::new(DemoRemote::with_demo_data());
        let mut worker = Worker::spawn(remote.clone(), Duration::from_millis(100), || {});
        let Event::Store(first) = wait_for(&worker, |e| matches!(e, Event::Store(_))) else { unreachable!() };
        assert!(!first.loading);
        assert!(first.yields_available);
        assert_eq!(first.accounts().len(), 3);

        let pending: Vec<String> =
            first.transactions().iter().filter(|t| t.is_pending()).map(|t| t.uuid.clone()).collect();
        let tag = worker.submit(Job::ConfirmTransactions(pending));
        let Event::Reply { tag: got, result } = wait_for(&worker, |e| matches!(e, Event::Reply { .. }))
        else {
            unreachable!()
        };
        assert_eq!(got, tag);
        assert!(matches!(result, Ok(Done::Ok)));
        let Event::Store(second) = wait_for(
            &worker,
            |e| matches!(e, Event::Store(s) if !s.transactions().iter().any(|t| t.is_pending())),
        ) else {
            unreachable!()
        };
        assert!(second.cursor() > first.cursor());

        // Un cambio hecho desde otro dispositivo llega con la sincronización periódica.
        remote.external_update(
            "category",
            "otra",
            serde_json::json!({"name": "Desde el móvil"}).as_object().cloned().unwrap(),
        );
        wait_for(&worker, |e| matches!(e, Event::Store(s) if s.row("category", Some("otra")).is_some()));
    }

    #[test]
    fn a_conflicting_job_reports_the_conflict() {
        let remote = DemoRemote::with_demo_data();
        let mut store = CloudStore::new();
        store.refresh(&remote).unwrap();
        let uuid = ACCOUNT_PRESETS[0].uuid;
        let mut theirs = store.row("account", Some(uuid)).unwrap().data.clone();
        theirs.insert("name".into(), "Otro".into());
        remote.external_update("account", uuid, theirs);

        let spec = AccountSpec { uuid: uuid.into(), ..AccountSpec::new("Mío", "EUR", "x") };
        let result = execute(&mut store, &remote, Job::SaveAccount { spec, yield_edit: None });
        assert_eq!(result.unwrap_err(), Failure::Conflict);
        assert_eq!(store.row("account", Some(uuid)).unwrap().name(), "Otro");
    }

    #[test]
    fn quick_setup_creates_presets_once() {
        let remote = DemoRemote::empty();
        let mut store = CloudStore::new();
        let job = || Job::QuickSetup {
            currency: "COP".into(),
            accounts: ACCOUNT_PRESETS.iter().map(|p| p.uuid.to_owned()).collect(),
            categories: true,
            lang: Lang::Es,
        };
        execute(&mut store, &remote, job()).unwrap();
        assert_eq!(store.accounts().len(), 3);
        assert_eq!(store.categories().len(), 28);
        assert_eq!(store.accounts()[0].str("currency"), Some("COP"));
        assert!(store.accounts()[2].flag("excludeFromTotalBalance"));
        // Repetirlo no duplica nada.
        execute(&mut store, &remote, job()).unwrap();
        assert_eq!((store.accounts().len(), store.categories().len()), (3, 28));
    }

    #[test]
    fn bulk_category_change_updates_every_transaction() {
        let remote = DemoRemote::with_demo_data();
        let mut store = CloudStore::new();
        store.refresh(&remote).unwrap();
        let uuids: Vec<String> = store.transactions().iter().take(3).map(|t| t.uuid.clone()).collect();
        execute(
            &mut store,
            &remote,
            Job::SetCategory { uuids: uuids.clone(), category: Some(CATEGORY_PRESETS[3].uuid.into()) },
        )
        .unwrap();
        for uuid in &uuids {
            assert_eq!(
                store.row("transaction", Some(uuid)).unwrap().category_uuid(),
                Some(CATEGORY_PRESETS[3].uuid)
            );
        }
        execute(&mut store, &remote, Job::SetCategory { uuids: uuids.clone(), category: None }).unwrap();
        assert_eq!(store.row("transaction", Some(&uuids[0])).unwrap().category_uuid(), None);
    }
}
