//! Flow para escritorio: la misma app de finanzas personales que la web y el
//! móvil, escrita entera en Rust con egui y fastframe.

#![cfg_attr(all(not(debug_assertions), windows), windows_subsystem = "windows")]

mod ai;
mod analytics;
mod api;
mod app;
mod config;
mod demo;
mod desktop;
mod error;
mod format;
mod i18n;
mod model;
mod oauth;
mod presets;
mod secrets;
mod store;
mod symbols;
mod theme;
mod ui;
mod worker;

use config::{Paths, Settings};

fn main() -> eframe::Result {
    let paths = Paths::discover();
    let _ = fastframe_log::Logging::new("flow", env!("CARGO_PKG_VERSION"))
        .filter("info")
        .file(paths.log_file())
        .panic_log(paths.state.join("panic.log"))
        .init();
    let settings = Settings::load(&paths.settings_file());
    i18n::set_lang(settings.effective_lang());
    let demo = std::env::args().any(|arg| arg == "--demo") || std::env::var_os("FLOW_DEMO").is_some();
    // Una sola ventana: si ya hay otra copia, se le pide que se muestre y se sale.
    let _guard = match desktop::claim_instance(demo) {
        desktop::Instance::First(guard) => guard,
        desktop::Instance::AlreadyRunning => return Ok(()),
    };

    let mut viewport = egui::ViewportBuilder::default()
        .with_title("Flow")
        .with_inner_size([1280.0, 820.0])
        .with_min_inner_size([760.0, 520.0]);
    if let Some(icon) = theme::window_icon() {
        viewport = viewport.with_icon(icon);
    }
    let options = eframe::NativeOptions { viewport, ..Default::default() };
    eframe::run_native(
        "Flow",
        options,
        Box::new(move |cc| {
            theme::install(&cc.egui_ctx, &paths);
            theme::apply(&cc.egui_ctx, settings.theme);
            Ok(Box::new(app::FlowApp::new(&cc.egui_ctx, settings, paths, demo)))
        }),
    )
}
