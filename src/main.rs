const MESSAGE: &str = "flatshift is coming soon.
  https://flatshift.dev
  https://github.com/flatshift-dev/flatshift";

fn main() {
    match std::env::args().nth(1).as_deref() {
        Some("--version" | "-V") => println!("flatshift {}", env!("CARGO_PKG_VERSION")),
        _ => println!("{MESSAGE}"),
    }
}
