//! Tray icon (the panel draws the number and picks the colour) and the borderless panel anchored to it.

use std::sync::{atomic::Ordering, Arc};

use tauri::{
    image::Image,
    menu::{Menu, MenuItem, PredefinedMenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewWindow, WindowEvent,
};

use crate::{trayicon, Shared};

const TRAY_ID: &str = "main";
/// Shown until there is a battery reading.
const NO_DATA: &[u8] = include_bytes!("../icons/tray-asleep.png");

pub fn build(app: &AppHandle) -> tauri::Result<()> {
    let open = MenuItem::with_id(app, "open", "Open panel", true, None::<&str>)?;
    let reconnect = MenuItem::with_id(app, "reconnect", "Reconnect", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Quit", true, None::<&str>)?;
    let sep = PredefinedMenuItem::separator(app)?;
    let menu = Menu::with_items(app, &[&open, &reconnect, &sep, &quit])?;

    TrayIconBuilder::with_id(TRAY_ID)
        .icon(Image::from_bytes(NO_DATA)?)
        .tooltip("Tesla Status")
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id.as_ref() {
            "open" => show_panel(app, None),
            "reconnect" => {
                let _ = app.emit("reconnect", ());
            }
            "quit" => app.exit(0),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, position, .. } = event {
                toggle_panel(tray.app_handle(), Some(position));
            }
        })
        .build(app)?;
    Ok(())
}

/// `value` is drawn into the icon (None = the plain mark); the tooltip is cut to Windows' 127 characters.
pub fn set(app: &AppHandle, value: Option<u16>, color: [u8; 3], tooltip: &str) {
    let Some(tray) = app.tray_by_id(TRAY_ID) else { return };
    let icon = match value {
        Some(v) => Some(Image::new_owned(trayicon::number_rgba(v, color), trayicon::SIZE as u32, trayicon::SIZE as u32)),
        None => Image::from_bytes(NO_DATA).ok(),
    };
    if let Some(img) = icon {
        let _ = tray.set_icon(Some(img));
    }
    let _ = tray.set_tooltip(Some(tooltip.chars().take(127).collect::<String>()));
}

fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

/// Hide on focus loss (like a flyout) and never actually close the window. The panel hears `panel`
/// true/false so it can poll faster while open.
pub fn attach_panel_behavior(app: &AppHandle, shared: Arc<Shared>) {
    let Some(win) = app.get_webview_window("panel") else { return };
    let w = win.clone();
    win.on_window_event(move |event| match event {
        WindowEvent::Focused(false) => {
            shared.last_blur_ms.store(now_ms(), Ordering::SeqCst);
            let _ = w.hide();
            let _ = w.emit("panel", false);
        }
        WindowEvent::CloseRequested { api, .. } => {
            api.prevent_close();
            let _ = w.hide();
            let _ = w.emit("panel", false);
        }
        _ => {}
    });
}

pub fn toggle_panel(app: &AppHandle, at: Option<PhysicalPosition<f64>>) {
    let Some(win) = app.get_webview_window("panel") else { return };
    if win.is_visible().unwrap_or(false) {
        let _ = win.hide();
        let _ = win.emit("panel", false);
        return;
    }
    // Clicking the tray icon while the panel is open blurs (and hides) it first; treat that click as "close".
    let since_blur = now_ms().saturating_sub(app.state::<Arc<Shared>>().last_blur_ms.load(Ordering::SeqCst));
    if since_blur < 300 {
        return;
    }
    show_panel(app, at);
}

pub fn show_panel(app: &AppHandle, at: Option<PhysicalPosition<f64>>) {
    let Some(win) = app.get_webview_window("panel") else { return };
    place(&win, at);
    let _ = win.show();
    let _ = win.set_focus();
    let _ = win.emit("panel", true);
}

/// Panel size in logical pixels (as in tauri.conf.json).
const PANEL: (f64, f64) = (420.0, 680.0);

/// Put the panel just above the click (taskbar at bottom) or below it (taskbar at top), kept on its monitor.
fn place(win: &WebviewWindow, at: Option<PhysicalPosition<f64>>) {
    let monitors = win.available_monitors().unwrap_or_default();
    let monitor = at
        .and_then(|p| {
            monitors.iter().find(|m| {
                let (mp, ms) = (m.position(), m.size());
                p.x >= mp.x as f64 && p.x < (mp.x + ms.width as i32) as f64 && p.y >= mp.y as f64 && p.y < (mp.y + ms.height as i32) as f64
            })
        })
        .cloned()
        .or_else(|| win.primary_monitor().ok().flatten());
    let Some(m) = monitor else { return };
    // Size for this monitor's scaling every time: started at sign-in, the window can keep a 100% size
    // while its contents render at the display's real scale.
    let (w, h) = ((PANEL.0 * m.scale_factor()).round(), (PANEL.1 * m.scale_factor()).round());
    let (mx, my) = (m.position().x as f64, m.position().y as f64);
    let (mw, mh) = (m.size().width as f64, m.size().height as f64);
    let margin = 12.0;

    let (mut x, mut y) = match at {
        Some(p) => (p.x - w / 2.0, p.y - h - margin),
        None => (mx + mw - w - margin, my + mh - h - 60.0),
    };
    if y < my {
        y = at.map(|p| p.y + margin).unwrap_or(my + margin);
    }
    x = x.clamp(mx + margin, (mx + mw - w - margin).max(mx + margin));
    let _ = win.set_position(PhysicalPosition::new(x.round() as i32, y.round() as i32));
    let _ = win.set_size(PhysicalSize::new(w as u32, h as u32));
}
