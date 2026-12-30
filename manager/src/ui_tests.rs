// SPDX-License-Identifier: MIT
//! Exercise the real libcosmic view without an event loop or a desktop session.
use super::*;
use cosmic::Application;
use cosmic::iced::{
    Color, Pixels,
    core::{
        mouse::Cursor,
        renderer::{Headless, Style},
    },
    futures::executor::block_on,
    runtime::user_interface::UserInterface,
};

#[test]
fn settings_render_and_cancel_without_a_display() {
    let mut app = Manager {
        core: Core::default(),
        prefs: Preferences::default(),
        system: System {
            title: "cosmic-comp 1:1.12.0-1.9".into(),
            detail: "Puoi salvare le preferenze ora. Per attivarle, installa la versione 0.9 e accedi di nuovo a COSMIC.".into(),
            install: true, restore: true,
        },
        writable: true, notice: String::new(), confirm: None, browser:Default::default(),
    };
    app.browser.gate = Gate::Ready;
    let mut renderer = block_on(<cosmic::Renderer as Headless>::new(
        cosmic::font::default(),
        Pixels(14.),
        Some("tiny-skia"),
    ))
    .expect("CPU renderer");
    let style = Style {
        text_color: Color::WHITE,
        icon_color: Color::WHITE,
        ..Default::default()
    };
    let theme = cosmic::Theme::dark();
    let size = Size::new(740, 740);
    let mut ui = UserInterface::build(
        app.view(),
        Size::new(740., 740.),
        Default::default(),
        &mut renderer,
    );
    ui.draw(&mut renderer, &theme, &style, Cursor::Unavailable);
    let pixels = renderer.screenshot(size, 1., Color::from_rgb8(26, 26, 26));
    assert_eq!(pixels.len(), 740 * 740 * 4);
    assert!(pixels.chunks_exact(4).any(|p| p[0] > 170));
    if let Some(path) = std::env::var_os("GESTURES_TEST_RGBA") {
        std::fs::write(path, pixels).unwrap();
    }
    // Send a real mouse click to the first switch without dispatching
    // the resulting message to the user's settings.
    use cosmic::iced::{
        Event, Point,
        core::{clipboard, mouse},
    };
    let mut messages = vec![];
    let position = Point::new(670., 150.);
    let _ = ui.update(
        &[
            Event::Mouse(mouse::Event::CursorMoved { position }),
            Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)),
            Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)),
        ],
        Cursor::Available(position),
        &mut renderer,
        &mut clipboard::Null,
        &mut messages,
    );
    assert!(matches!(
        messages.as_slice(),
        [Message::Toggle(Feature::Enabled, false)]
    ));
    drop(ui);
    for action in [Operation::Install, Operation::Restore, Operation::Defaults] {
        if matches!(action, Operation::Install) {
            app.browser.gate = Gate::Install;
        } else {
            app.browser.gate = Gate::Ready;
        }
        let _ = app.update(Message::Ask(action));
        assert!(app.dialog().is_some());
        let _ = app.update(Message::Cancel);
        assert!(app.dialog().is_none());
    }
    for gate in [
        Gate::Locked,
        Gate::Install,
        Gate::Update(0),
        Gate::Update(3),
        Gate::Relogin,
    ] {
        app.browser.gate = gate;
        assert!(!app.unlocked());
        let _ = app.update(Message::Ask(Operation::Defaults));
        assert!(app.dialog().is_none());
        let _ = app.view();
    }
}
