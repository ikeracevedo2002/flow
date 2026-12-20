//! Pagos automáticos: conexiones (Apple Pay, Gmail, Claude), reglas de
//! importación, IA, tokens de acceso y actividad.

use serde_json::Value;

use egui::{Context, RichText, Ui};
use fastframe_ui::{Button, Combobox, Dialog, Input, Toggle, Weight};

use crate::ai::{AiSettings, Capability, DEFAULT_FALLBACK_MODEL, DEFAULT_MODEL, DOCS_URL, ModelInfo};
use crate::format::format_date_time;
use crate::i18n::{self, tr, tr_with};
use crate::model::{IngestSettings, TokenKind, claude_mcp_command, parse_date};
use crate::symbols::glyph;
use crate::theme::Palette;
use crate::ui::common::{card, empty, error_text, field, muted, right, section_title};
use crate::ui::dialogs::FormState;
use crate::ui::main::{Main, Waiting};
use crate::worker::Job;

/// Las pestañas de la pantalla.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Tab {
    /// Cómo conectar Apple Pay, Gmail y Claude.
    #[default]
    Setup,
    /// Reglas de importación.
    Rules,
    /// IA para correos.
    Ai,
    /// Tokens de acceso.
    Tokens,
    /// Pagos recibidos.
    Activity,
}

impl Tab {
    const ALL: [Tab; 5] = [Tab::Setup, Tab::Rules, Tab::Ai, Tab::Tokens, Tab::Activity];

    fn label(self) -> String {
        match self {
            Tab::Setup => tr("automation.tab.setup"),
            Tab::Rules => tr("automation.tab.rules"),
            Tab::Ai => tr("automation.tab.ai"),
            Tab::Tokens => tr("tokens"),
            Tab::Activity => tr("activity"),
        }
    }
}

/// Lo que recuerda la parte de IA.
#[derive(Default)]
pub struct AiState {
    /// Lo guardado en el servidor.
    pub settings: Option<AiSettings>,
    /// La key que se está escribiendo.
    pub key_input: String,
    /// El catálogo de modelos, si se cargó.
    pub models: Vec<ModelInfo>,
    /// Por qué falló el catálogo.
    pub models_error: Option<String>,
    /// Se está descargando el catálogo.
    pub models_loading: bool,
    /// Modelo principal elegido.
    pub model: Option<String>,
    /// Modelo de respaldo elegido.
    pub fallback: Option<String>,
}

/// El estado de la pantalla de pagos automáticos.
#[derive(Default)]
pub struct AutomationPage {
    /// Pestaña.
    pub tab: Tab,
    /// Ya se pidieron los datos.
    pub requested: bool,
    /// Ya llegaron.
    pub loaded: bool,
    /// Error al cargar.
    pub error: Option<String>,
    /// Reglas de importación.
    pub settings: IngestSettings,
    /// Tokens.
    pub tokens: Vec<Value>,
    /// Actividad.
    pub events: Vec<Value>,
    /// Tarjeta que se está añadiendo.
    pub card_name: String,
    /// Cuenta de esa tarjeta.
    pub card_account: Option<String>,
    /// Comercio de la regla que se está añadiendo.
    pub rule_match: String,
    /// Categoría de esa regla.
    pub rule_category: Option<String>,
    /// IA.
    pub ai: AiState,
}

/// El formulario de «Crear token».
#[derive(Clone, Debug)]
pub struct TokenForm {
    /// Nombre.
    pub name: String,
    /// Para qué.
    pub kind: TokenKind,
    /// Estado.
    pub state: FormState,
}

impl Default for TokenForm {
    fn default() -> Self {
        Self { name: "Gmail".to_owned(), kind: TokenKind::Ingest, state: FormState::default() }
    }
}

/// Un token recién creado, que se ve una sola vez.
#[derive(Clone, Debug)]
pub struct CreatedToken {
    /// El texto `flw_…`.
    pub token: String,
    /// Su tipo.
    pub kind: TokenKind,
}

impl Main {
    /// Pide los datos de la pantalla (una vez, y otra vez al refrescar).
    pub fn load_automation(&mut self) {
        self.automation.requested = true;
        self.submit(Job::LoadIngest, Waiting::Ingest);
        self.submit(Job::LoadAi, Waiting::Ai);
    }

    /// Guarda las reglas tal como están en pantalla.
    fn save_rules(&mut self) {
        self.submit(Job::SaveIngestSettings(self.automation.settings.clone()), Waiting::Toast("saved"));
    }

    /// La página Pagos automáticos.
    pub fn automation_page(&mut self, ui: &mut Ui, pal: &Palette) {
        if !self.automation.requested {
            self.load_automation();
        }
        ui.horizontal_wrapped(|ui| {
            for tab in Tab::ALL {
                if ui.add(Button::new(tab.label()).selected(self.automation.tab == tab)).clicked() {
                    self.automation.tab = tab;
                }
            }
            right(ui, |ui| {
                let label = format!("{}  {}", glyph::REFRESH, tr("automation.refresh"));
                if ui.add(Button::ghost(label).small()).clicked() {
                    self.load_automation();
                }
            });
        });
        ui.add_space(12.0);
        if let Some(error) = self.automation.error.clone() {
            error_text(ui, pal, &tr_with("automation.loadFailed", &[("error", &error)]));
            ui.add_space(8.0);
        }
        if !self.automation.loaded && self.automation.error.is_none() {
            ui.vertical_centered(|ui| ui.spinner());
            return;
        }
        match self.automation.tab {
            Tab::Setup => self.setup_tab(ui, pal),
            Tab::Rules => self.rules_tab(ui, pal),
            Tab::Ai => self.ai_tab(ui, pal),
            Tab::Tokens => self.tokens_tab(ui, pal),
            Tab::Activity => self.activity_tab(ui, pal),
        }
    }

    fn last_event_text(&self, source: &str) -> String {
        let event =
            self.automation.events.iter().find(|e| e.get("source").and_then(Value::as_str) == Some(source));
        match event.and_then(|e| e.get("received_at")).and_then(Value::as_str).and_then(parse_date) {
            Some(date) => {
                tr_with("automation.status.last", &[("date", &format_date_time(&date, i18n::lang()))])
            }
            None => tr("automation.status.none"),
        }
    }

    fn setup_tab(&mut self, ui: &mut Ui, pal: &Palette) {
        let url = self.cloud_url.clone();
        let claude_tokens = self
            .automation
            .tokens
            .iter()
            .filter(|t| {
                t.get("revoked").and_then(Value::as_bool) != Some(true) && TokenKind::of(t).is_claude()
            })
            .count();
        let claude_status =
            if claude_tokens > 0 { tr("automation.status.claude") } else { tr("automation.claudeNone") };
        let guides = [
            (
                glyph::CONTACTLESS,
                tr("applePaySetup"),
                tr("applePaySteps"),
                self.last_event_text("apple_pay"),
                vec![("Shortcuts / API".to_owned(), format!("{url}/functions/v1/ingest"))],
            ),
            (
                glyph::MAIL,
                tr("gmailSetup"),
                tr("gmailSteps"),
                self.last_event_text("email"),
                vec![("FLOW_ENDPOINT".to_owned(), format!("{url}/functions/v1/ingest-email"))],
            ),
            (
                glyph::AUTO_AWESOME,
                tr("claudeSetup"),
                tr("claudeSteps"),
                claude_status,
                vec![("MCP".to_owned(), format!("{url}/functions/v1/mcp"))],
            ),
        ];
        for (icon, title, steps, status, endpoints) in guides {
            card(ui, pal, |ui| {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(icon.to_string()).size(22.0).color(pal.brand));
                    section_title(ui, &title);
                    right(ui, |ui| muted(ui, pal, status));
                });
                ui.add_space(6.0);
                ui.label(RichText::new(steps).color(pal.text));
                for (label, value) in endpoints {
                    ui.add_space(8.0);
                    muted(ui, pal, label);
                    self.copy_field(ui, &value);
                }
            });
            ui.add_space(12.0);
        }
    }

    /// Un campo de solo lectura con botón de copiar.
    pub fn copy_field(&self, ui: &mut Ui, value: &str) {
        ui.horizontal(|ui| {
            let mut text = value.to_owned();
            let width = (ui.available_width() - 60.0).max(120.0);
            ui.add(Input::new(&mut text).readonly(true).width(width));
            if ui.add(Button::ghost(glyph::CONTENT_COPY.to_string()).small().tooltip(tr("copy"))).clicked() {
                ui.ctx().copy_text(value.to_owned());
                self.toast(tr("copied"));
            }
        });
    }

    fn rules_tab(&mut self, ui: &mut Ui, pal: &Palette) {
        let store = self.store.clone();
        let accounts: Vec<(String, String)> =
            store.accounts().iter().map(|a| (a.uuid.clone(), a.name().to_owned())).collect();
        let categories: Vec<(String, String)> =
            store.categories().iter().map(|c| (c.uuid.clone(), c.name().to_owned())).collect();
        let name_of = |items: &[(String, String)], key: &str| -> String {
            items.iter().find(|(k, _)| k == key).map_or_else(|| key.to_owned(), |(_, n)| n.clone())
        };
        let mut changed = false;
        card(ui, pal, |ui| {
            section_title(ui, &tr("ingestSettings"));
            ui.add_space(8.0);
            let settings = &mut self.automation.settings;
            field(ui, pal, &tr("defaultAccount"), |ui| {
                let mut choice = settings.default_account_uuid.clone();
                let mut items = vec![(String::new(), tr("none"))];
                items.extend(accounts.iter().cloned());
                let mut current = Some(choice.clone().unwrap_or_default());
                let response =
                    ui.add(Combobox::new("ingest-default-account", &mut current).items(items).width(260.0));
                if response.changed() {
                    choice = current.filter(|c| !c.is_empty());
                    settings.default_account_uuid = choice;
                    changed = true;
                }
            });
            if ui.add(Toggle::new(&mut settings.mark_pending, tr("markPending"))).changed() {
                changed = true;
            }
            ui.add_space(8.0);
            ui.horizontal(|ui| {
                ui.label(tr("dedupeWindow"));
                let mut hours = Some(settings.dedupe_window_hours);
                let mut options: Vec<i64> = vec![6, 24, 48, 72];
                if !options.contains(&settings.dedupe_window_hours) {
                    options.push(settings.dedupe_window_hours);
                }
                let items = options
                    .into_iter()
                    .map(|h| (h, tr_with("automation.hours", &[("hours", &h.to_string())])));
                if ui.add(Combobox::new("ingest-dedupe", &mut hours).items(items).width(100.0)).changed()
                    && let Some(hours) = hours
                {
                    settings.dedupe_window_hours = hours;
                    changed = true;
                }
            });
        });
        ui.add_space(12.0);

        card(ui, pal, |ui| {
            section_title(ui, &tr("cardAccounts"));
            ui.add_space(6.0);
            let cards: Vec<(String, String)> =
                self.automation.settings.card_accounts.iter().map(|(k, v)| (k.clone(), v.clone())).collect();
            for (name, account) in cards {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(glyph::CREDIT_CARD.to_string()).color(pal.muted));
                    ui.label(format!("{name} → {}", name_of(&accounts, &account)));
                    right(ui, |ui| {
                        if ui
                            .add(
                                Button::ghost(glyph::DELETE_OUTLINE.to_string())
                                    .small()
                                    .tooltip(tr("automation.removeRule")),
                            )
                            .clicked()
                        {
                            self.automation.settings.card_accounts.remove(&name);
                            changed = true;
                        }
                    });
                });
            }
            ui.add_space(6.0);
            ui.horizontal_wrapped(|ui| {
                ui.add(Input::new(&mut self.automation.card_name).placeholder(tr("cardName")).width(240.0));
                ui.add(
                    Combobox::new("card-account", &mut self.automation.card_account)
                        .items(accounts.iter().cloned())
                        .placeholder(tr("account"))
                        .width(200.0),
                );
                let ready =
                    !self.automation.card_name.trim().is_empty() && self.automation.card_account.is_some();
                if ui.add(Button::new(tr("automation.addRule")).disabled(!ready)).clicked()
                    && let Some(account) = self.automation.card_account.clone()
                {
                    let name = self.automation.card_name.trim().to_owned();
                    self.automation.settings.card_accounts.insert(name, account);
                    self.automation.card_name.clear();
                    changed = true;
                }
            });
        });
        ui.add_space(12.0);

        card(ui, pal, |ui| {
            section_title(ui, &tr("merchantRules"));
            ui.add_space(6.0);
            let rules = self.automation.settings.merchant_rules.clone();
            for (index, rule) in rules.iter().enumerate() {
                ui.horizontal(|ui| {
                    ui.label(RichText::new(glyph::STOREFRONT.to_string()).color(pal.muted));
                    let category = rule.get("category").map_or_else(String::new, |c| name_of(&categories, c));
                    ui.label(format!("“{}” → {category}", rule.get("match").map_or("", String::as_str)));
                    right(ui, |ui| {
                        if ui
                            .add(
                                Button::ghost(glyph::DELETE_OUTLINE.to_string())
                                    .small()
                                    .tooltip(tr("automation.removeRule")),
                            )
                            .clicked()
                        {
                            self.automation.settings.merchant_rules.remove(index);
                            changed = true;
                        }
                    });
                });
            }
            ui.add_space(6.0);
            ui.horizontal_wrapped(|ui| {
                ui.add(
                    Input::new(&mut self.automation.rule_match)
                        .placeholder(tr("merchantContains"))
                        .width(240.0),
                );
                ui.add(
                    Combobox::new("rule-category", &mut self.automation.rule_category)
                        .items(categories.iter().cloned())
                        .placeholder(tr("category"))
                        .width(200.0),
                );
                let ready =
                    !self.automation.rule_match.trim().is_empty() && self.automation.rule_category.is_some();
                if ui.add(Button::new(tr("automation.addRule")).disabled(!ready)).clicked()
                    && let Some(category) = self.automation.rule_category.clone()
                {
                    let mut rule = std::collections::BTreeMap::new();
                    rule.insert("match".to_owned(), self.automation.rule_match.trim().to_owned());
                    rule.insert("category".to_owned(), category);
                    self.automation.settings.merchant_rules.push(rule);
                    self.automation.rule_match.clear();
                    changed = true;
                }
            });
        });
        if changed {
            self.save_rules();
        }
    }

    fn ai_tab(&mut self, ui: &mut Ui, pal: &Palette) {
        let Some(current) = self.automation.ai.settings.clone() else {
            ui.vertical_centered(|ui| ui.spinner());
            return;
        };
        card(ui, pal, |ui| {
            section_title(ui, &tr("ai.title"));
            ui.add_space(4.0);
            ui.label(tr("ai.description"));
            ui.add_space(10.0);
            field(ui, pal, &tr("ai.apiKey"), |ui| {
                if let Some(hint) = &current.key_hint {
                    ui.horizontal(|ui| {
                        ui.label(tr_with("ai.keyHint", &[("hint", hint)]));
                        if ui.add(Button::destructive(tr("ai.removeKey")).small()).clicked() {
                            self.submit(Job::SaveAiKey(String::new()), Waiting::AiSave("ai.keyRemoved"));
                        }
                    });
                    muted(ui, pal, tr("ai.keyStored"));
                } else {
                    ui.horizontal(|ui| {
                        ui.add(
                            Input::new(&mut self.automation.ai.key_input)
                                .password()
                                .mask_toggle()
                                .placeholder(tr("ai.apiKeyPlaceholder"))
                                .width(320.0),
                        );
                        let ready = !self.automation.ai.key_input.trim().is_empty();
                        if ui.add(Button::primary(tr("ai.saveKey")).disabled(!ready)).clicked() {
                            let key = std::mem::take(&mut self.automation.ai.key_input);
                            self.submit(Job::SaveAiKey(key), Waiting::AiSave("ai.keySaved"));
                        }
                    });
                    ui.hyperlink_to(tr("ai.getKey"), DOCS_URL);
                    muted(ui, pal, tr("ai.noKey"));
                }
            });
        });
        ui.add_space(12.0);
        card(ui, pal, |ui| {
            ui.horizontal(|ui| {
                section_title(ui, &tr("ai.models"));
                right(ui, |ui| {
                    let label = tr("ai.loadModels");
                    let busy = self.automation.ai.models_loading;
                    if ui.add(Button::ghost(label).small().disabled(busy)).clicked() {
                        self.automation.ai.models_loading = true;
                        self.automation.ai.models_error = None;
                        self.submit(Job::FetchModels, Waiting::Models);
                    }
                });
            });
            if let Some(error) = self.automation.ai.models_error.clone() {
                error_text(ui, pal, &tr_with("ai.modelsFailed", &[("error", &error)]));
            }
            ui.add_space(6.0);
            let items = model_items(&self.automation.ai);
            let before = (self.automation.ai.model.clone(), self.automation.ai.fallback.clone());
            field(ui, pal, &tr("ai.primaryModel"), |ui| {
                ui.add(
                    Combobox::new("ai-model", &mut self.automation.ai.model)
                        .items(items.clone())
                        .width(320.0),
                );
            });
            field(ui, pal, &tr("ai.fallbackModel"), |ui| {
                ui.add(
                    Combobox::new("ai-fallback", &mut self.automation.ai.fallback).items(items).width(320.0),
                );
            });
            if before != (self.automation.ai.model.clone(), self.automation.ai.fallback.clone()) {
                self.submit(
                    Job::SaveAiModels {
                        model: self.automation.ai.model.clone(),
                        fallback: self.automation.ai.fallback.clone(),
                    },
                    Waiting::AiSave("ai.saved"),
                );
            }
        });
        ui.add_space(12.0);
        card(ui, pal, |ui| {
            section_title(ui, &tr("ai.capabilities"));
            ui.add_space(6.0);
            for capability in Capability::ALL {
                let needed = capability.requires().filter(|needed| !current.is_enabled(*needed));
                let mut on = current.chosen(capability);
                let toggle = Toggle::new(&mut on, tr(capability.label_key()));
                if ui.add(toggle).changed() {
                    self.submit(
                        Job::SaveAiCapability { current: current.clone(), capability, enabled: on },
                        Waiting::AiSave("ai.saved"),
                    );
                }
                muted(ui, pal, tr(&format!("{}.hint", capability.label_key())));
                if let Some(needed) = needed {
                    muted(ui, pal, tr_with("ai.cap.requires", &[("name", &tr(needed.label_key()))]));
                }
                ui.add_space(6.0);
            }
        });
    }

    fn tokens_tab(&mut self, ui: &mut Ui, pal: &Palette) {
        card(ui, pal, |ui| {
            ui.horizontal(|ui| {
                section_title(ui, &tr("tokens"));
                right(ui, |ui| {
                    let label = format!("{}  {}", glyph::KEY, tr("createToken"));
                    if ui.add(Button::primary(label).small()).clicked() {
                        self.modal = Some(crate::ui::dialogs::Modal::CreateToken(Box::default()));
                    }
                });
            });
            ui.add_space(6.0);
            if self.automation.tokens.is_empty() {
                empty(ui, pal, "automation.status.none");
            }
            let tokens = self.automation.tokens.clone();
            for token in tokens {
                let revoked = token.get("revoked").and_then(Value::as_bool) == Some(true);
                let kind = TokenKind::of(&token);
                ui.horizontal(|ui| {
                    let icon = if kind.is_claude() { glyph::AUTO_AWESOME } else { glyph::KEY };
                    ui.label(RichText::new(icon.to_string()).size(20.0).color(pal.muted));
                    ui.vertical(|ui| {
                        let name = token.get("name").and_then(Value::as_str).unwrap_or("");
                        let hint = token.get("token_hint").and_then(Value::as_str).unwrap_or("");
                        ui.label(
                            RichText::new(format!("{name}  ·  flw_…{hint}"))
                                .font(Weight::Medium.font_id(14.0)),
                        );
                        if revoked {
                            muted(ui, pal, tr("revoked"));
                        } else {
                            let last = token
                                .get("last_used_at")
                                .and_then(Value::as_str)
                                .and_then(parse_date)
                                .map_or_else(|| tr("never"), |d| format_date_time(&d, i18n::lang()));
                            muted(ui, pal, format!("{} · {}: {last}", tr(kind.label_key()), tr("lastUsed")));
                        }
                    });
                    if !revoked {
                        right(ui, |ui| {
                            if ui.add(Button::destructive(tr("revoke")).small()).clicked()
                                && let Some(id) = token.get("id").and_then(Value::as_str)
                            {
                                self.submit(Job::RevokeToken(id.to_owned()), Waiting::Reload);
                            }
                        });
                    }
                });
                ui.add_space(6.0);
            }
        });
    }

    fn activity_tab(&mut self, ui: &mut Ui, pal: &Palette) {
        card(ui, pal, |ui| {
            section_title(ui, &tr("activity"));
            ui.add_space(6.0);
            if self.automation.events.is_empty() {
                empty(ui, pal, "noActivity");
            }
            let events = self.automation.events.clone();
            for event in events {
                let status = event.get("status").and_then(Value::as_str).unwrap_or("");
                let source = event.get("source").and_then(Value::as_str).unwrap_or("");
                let (icon, color) = match status {
                    "imported" => (glyph::CHECK_CIRCLE, pal.income),
                    "duplicate" => (glyph::MERGE, pal.muted),
                    "ignored" => (glyph::DO_NOT_DISTURB_ON, pal.muted),
                    _ => (glyph::ERROR, pal.expense),
                };
                ui.horizontal(|ui| {
                    ui.label(RichText::new(icon.to_string()).size(22.0).color(color));
                    ui.vertical(|ui| {
                        let summary = summary_of(event.get("summary").and_then(Value::as_str).unwrap_or(""));
                        ui.label(RichText::new(summary).font(Weight::Medium.font_id(14.0)));
                        let date = event
                            .get("received_at")
                            .and_then(Value::as_str)
                            .and_then(parse_date)
                            .map_or_else(String::new, |d| format_date_time(&d, i18n::lang()));
                        muted(
                            ui,
                            pal,
                            [
                                tr(&format!("eventStatus.{status}")),
                                tr(&format!("eventSource.{source}")),
                                date,
                            ]
                            .join(" · "),
                        );
                    });
                    let tx = event.get("transaction_uuid").and_then(Value::as_str).map(str::to_owned);
                    if let Some(uuid) = tx.filter(|uuid| self.store.live("transaction", Some(uuid)).is_some())
                    {
                        right(ui, |ui| {
                            if ui.add(Button::ghost(tr("automation.open")).small()).clicked() {
                                self.open_edit_transaction(&uuid);
                            }
                        });
                    }
                });
                ui.add_space(6.0);
            }
        });
    }

    /// El diálogo «Crear token».
    pub fn token_dialog(&mut self, ctx: &Context, pal: &Palette, form: &mut TokenForm) -> bool {
        let mut open = true;
        let (mut cancel, mut create) = (false, false);
        let busy = form.state.busy;
        Dialog::new("token-dialog")
            .title(tr("automation.tokenCreateTitle"))
            .width(460.0)
            .footer(|ui| {
                create = ui.add(Button::primary(tr("createToken")).disabled(busy)).clicked();
                cancel = ui.add(Button::new(tr("cancel"))).clicked();
            })
            .show(ctx, &mut open, |ui| {
                field(ui, pal, &tr("tokenName"), |ui| {
                    ui.add(Input::new(&mut form.name).width(ui.available_width()));
                });
                ui.label(RichText::new(tr("tokenKind")).color(pal.muted).size(12.5));
                for kind in [TokenKind::Ingest, TokenKind::ClaudeRead, TokenKind::ClaudeWrite] {
                    ui.horizontal(|ui| {
                        if ui.add(Button::ghost(tr(kind.label_key())).selected(form.kind == kind)).clicked() {
                            // Cambia el nombre sugerido, pero no uno escrito a mano.
                            if form.name == "Gmail" || form.name == "Claude Code" {
                                form.name = if kind.is_claude() { "Claude Code" } else { "Gmail" }.to_owned();
                            }
                            form.kind = kind;
                        }
                    });
                }
                if form.kind == TokenKind::ClaudeWrite {
                    muted(ui, pal, tr("tokenKind.claudeWriteHint"));
                }
                if let Some(error) = &form.state.error {
                    ui.add_space(6.0);
                    error_text(ui, pal, error);
                }
            });
        create |= ctx.input(|i| i.modifiers.command && i.key_pressed(egui::Key::Enter));
        if create && !form.state.busy && !form.name.trim().is_empty() {
            form.state = FormState { busy: true, error: None };
            self.submit(
                Job::CreateToken { name: form.name.trim().to_owned(), kind: form.kind },
                Waiting::Token,
            );
        }
        open && !cancel
    }

    /// El diálogo que enseña el token una sola vez.
    pub fn token_created_dialog(&mut self, ctx: &Context, _pal: &Palette, created: &CreatedToken) -> bool {
        let mut open = true;
        let mut done = false;
        let command = created.kind.is_claude().then(|| claude_mcp_command(&self.cloud_url, &created.token));
        Dialog::new("token-created-dialog")
            .title(tr("automation.tokenReady"))
            .width(620.0)
            .footer(|ui| done = ui.add(Button::primary(tr("close"))).clicked())
            .show(ctx, &mut open, |ui| {
                ui.label(tr("tokenCreated"));
                self.copy_field(ui, &created.token);
                if let Some(command) = &command {
                    ui.add_space(8.0);
                    ui.label(tr("claudeCommand"));
                    self.copy_field(ui, command);
                }
            });
        open && !done
    }
}

/// Los modelos que se pueden elegir: el catálogo, o los por defecto y los ya elegidos.
fn model_items(ai: &AiState) -> Vec<(String, String)> {
    let mut items: Vec<(String, String)> = ai
        .models
        .iter()
        .map(|m| {
            let label = if m.high_reasoning {
                format!("{} · {}", m.name, tr("ai.highReasoning"))
            } else {
                m.name.clone()
            };
            (m.id.clone(), label)
        })
        .collect();
    let mut ensure = |id: Option<&String>, default: bool| {
        if let Some(id) = id
            && !items.iter().any(|(k, _)| k == id)
        {
            let label = if default { format!("{id} ({})", tr("ai.default")) } else { id.clone() };
            items.push((id.clone(), label));
        }
    };
    ensure(Some(&DEFAULT_MODEL.to_owned()), true);
    ensure(Some(&DEFAULT_FALLBACK_MODEL.to_owned()), true);
    ensure(ai.model.as_ref(), false);
    ensure(ai.fallback.as_ref(), false);
    items
}

/// Traduce los resúmenes fijos de la importación.
pub fn summary_of(summary: &str) -> String {
    const NOT_PAYMENT: &str = "Not a payment";
    if summary == "Already processed" {
        tr("event.alreadyProcessed")
    } else if let Some(rest) = summary.strip_prefix(NOT_PAYMENT) {
        format!("{}{rest}", tr("event.notPayment"))
    } else {
        summary.to_owned()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn summaries_are_translated() {
        crate::i18n::set_lang(crate::i18n::Lang::En);
        assert_eq!(summary_of("Already processed"), "Already recorded");
        assert_eq!(summary_of("Not a payment: newsletter"), "Not a payment: newsletter");
        assert_eq!(summary_of("Mercadona · -42,10 EUR"), "Mercadona · -42,10 EUR");
    }

    #[test]
    fn model_choices_always_include_the_defaults() {
        let ai = AiState { model: Some("custom".into()), ..AiState::default() };
        let ids: Vec<_> = model_items(&ai).into_iter().map(|(id, _)| id).collect();
        assert!(ids.contains(&DEFAULT_MODEL.to_owned()));
        assert!(ids.contains(&DEFAULT_FALLBACK_MODEL.to_owned()));
        assert!(ids.contains(&"custom".to_owned()));
    }
}
